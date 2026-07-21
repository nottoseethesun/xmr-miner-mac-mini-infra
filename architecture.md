# Architecture: xmr-stak mining rig, watchdog, and menu-bar control

**System:** Unattended Monero (XMR) mining on a repurposed 2014 Mac mini, with external
down-alerting and a one-click pause so the machine can double as an entertainment box.

**Status:** Deployed and healthy. Historical defects (watchdog silence; menu-bar `?`) are
fixed — see [§13](#13-incident-history). For file locations, install/build/test procedures,
and all configuration knobs, see **`engineering.md`**.

> **⚠️ The miner (`xmr-stak`) is deprecated** — archived and unmaintained. For a new setup use the
> actively-maintained **[XMRig](https://github.com/xmrig/xmrig)** instead; adopting it here would
> require changes (different config format and HTTP API, process name `xmrig`) to the miner config,
> the launchd `ProgramArguments`, and the watchdog/plugin's API URL, hashrate parse, and `pgrep`
> name. The surrounding infrastructure is reusable — see §13.

---

## 1. Purpose & scope

Three goals, in priority order:

1. **Mine continuously without a login session** — the box comes back mining after any power loss or reboot, with nobody at the keyboard.
2. **Alert when it stops** — silent failure is the enemy; a rig that quietly stops earning is worse than one that loudly dies.
3. **Yield the CPU on demand** — the machine is also a backup entertainment system; one click pauses mining, and pausing must not look like a failure.

Out of scope: pool selection, wallet management, profitability, miner tuning.

---

## 2. Host environment

| Property | Value |
|---|---|
| Model | `Macmini7,1` (late 2014) |
| CPU | Intel Core i5-4278U @ 2.60 GHz — 2 cores / 4 threads (Haswell) |
| OS | macOS Monterey 12.7.6 (build 21H1320) |
| Storage | Crucial MX500 2 TB SATA SSD, aftermarket; **TRIM force-enabled** |
| Homebrew | `/usr/local` (Intel prefix) |
| User | `USERNAME` (admin) |
| Miner | `xmr-stak-rx` 1.0.5-rx; source built Oct 2021, **rebuilt Jun 2026 with the httpd API enabled** (the no-HTTP build is kept as `xmr-stak-rx.nohttp.bak`) |
| Pool | `pool.supportxmr.com:9000` (TLS) |
| Throughput | ~375–500 H/s steady; multi-hour average ~408 H/s |

Two facts shape several decisions: Monterey is past Homebrew's bottle window (every
`brew upgrade` builds from source — 30+ min jobs that contend hard for the 2 cores, so
package ops are *events*, and mining should be paused during them), and TRIM had to be
enabled by hand (`sudo trimforce enable`) since a 24/7 miner plus a 5-minute watchdog
generates constant small writes.

---

## 3. System overview

```
                    /Users/USERNAME/.xmrstak_enabled  (FLAG — single source of truth)
                       ▲            │ PathState (start/restart only)   │ read
       start.sh touch  │  stop.sh   ▼                                  ▼
          / rm+pkill    │       ┌──────────────┐   ┌──────────────┐   ┌──────────────┐
   ┌────────────┐  ┌──────────┐ │ miner daemon │   │ watchdog     │   │ log-cleanup  │
   │ SwiftBar   │─►│ start/   │ │ (KeepAlive)  │   │ (every 5m)   │   │ (monthly)    │
   │ ⛏ menu bar │  │ stop.sh  │ └──────┬───────┘   └──────┬───────┘   └──────────────┘
   └─────┬──────┘  └──────────┘        │ spawns           │ reads
         │ reads hashrate               ▼                  │
         └──────────────────────►┌──────────────────┐◄─────┘
                                 │  xmr-stak-rx      │
                                 │  + JSON API       │
                                 │  127.0.0.1:31337  │
                                 └────────┬──────────┘
                                          │ Stratum/TLS
                                          ▼
                                 pool.supportxmr.com:9000

   watchdog ── HTTPS telemetry ──► cronitor.link ──► Telegram alerts
```

Local processes, one flag file, two external services. Nothing depends on a GUI login
except the SwiftBar plugin, which is a convenience layer only.

---

## 4. Control plane: the flag file

Everything hinges on one file: `/Users/USERNAME/.xmrstak_enabled`.

**Present → the system should be mining. Absent → mining is intentionally paused.**

The miner runs as a **system LaunchDaemon**. Its `KeepAlive → PathState` binding on the flag
means launchd **starts** the miner at boot (`RunAtLoad`) and **restarts** it if it crashes
*while the flag exists*. Important nuance: **`PathState` only governs start/restart — launchd
does *not* kill a running miner when the flag is removed.** So pausing is two steps, both done
by `xmr-stak-stop.sh`: remove the flag (so launchd won't relaunch it) **and** `pkill` the
process. Resuming (`xmr-stak-start.sh`) just re-creates the flag and launchd starts it. All of
this is user-level (`touch`/`rm`/`pkill` on user-owned things) — **no sudo**. The flag is also
what lets the watchdog tell *intentional* silence from *failure*.

---

## 5. Components

### 5.1 Miner daemon — `net.nottotouchthesun.xmrstak`

`/Library/LaunchDaemons/net.nottotouchthesun.xmrstak.plist`. Runs `xmr-stak-rx` as `USERNAME`
(keeps config/logs user-owned), `RunAtLoad` (starts at boot before login), `KeepAlive →
PathState` on the flag (starts at boot + restarts on crash **while the flag exists**;
see §4 for why it does not handle the *stop*), `WorkingDirectory` set to the binary's `bin/`
(it reads `config.txt`/`pools.txt`/`cpu.txt` relative to cwd). Being a **LaunchDaemon**, not a
LaunchAgent/login item, is the load-bearing choice — only daemons run before/without login.

### 5.2 Boot-enable job — `net.nottotouchthesun.xmrstak-enable`

A one-shot `RunAtLoad` job (as `USERNAME`) that runs `/usr/bin/touch /Users/USERNAME/.xmrstak_enabled`.
It enforces **"mining is the default"**: a pause lasts the current session only and never
survives a reboot.

### 5.3 Watchdog script — `/Users/USERNAME/bin/xmr-stak-watchdog.sh`

The health check. Runs to completion in under a second and exits 0. Logic:

```
0. flag absent?         -> ping state=complete msg=paused            (healthy: intentional)
1. pgrep xmr-stak-rx?    -> if absent: ping state=fail msg=process_down
2. read hashrate.total[0] (10s H/s) from the API (retry once if no reading)
   ├─ no reading         -> ping state=fail msg=api_unreachable
   ├─ >= 200 H/s         -> ping state=complete metric=hashrate:N
   └─ <  200 H/s         -> ping state=fail msg=low_hashrate
```

**Two-stage detection** (process **and** hashrate) catches "alive but earning nothing".
**Threshold 200 H/s** sits well below the 375–500 steady state; it reads the miner's *local*
10-second measurement, avoiding the noisy pool-side graph. `api_unreachable` is kept
**distinct** from `low_hashrate` (via `jq '… // empty'`, so a *missing* reading differs from a
genuine `0`).

Hardened after the [§13 incidents](#13-incident-history):

- **The Cronitor ping is verified and self-healing** — it captures the HTTP code, **retries
  once** on any non-2xx, and never crashes the job. A ping lost to a brief blip gets a second
  chance; a real outage still fails (correctly) but is recorded.
- **Every run logs one timestamped line** to `StandardOutPath`: `state`, `hashrate`, Cronitor
  `http=` code, `tries=`. The log is the run history.
- **The API read retries once** (~12 s) to absorb KeepAlive restart windows.
- **The hashrate read strips control chars** (`tr -d '[:cntrl:]'`) before `jq`. The miner
  sometimes emits raw control characters into its in-memory `error_log` (notably during a
  network outage), which makes the whole `api.json` unparseable and looks like an unreachable
  API even though the miner is hashing. Stripping them makes the read robust to exactly the
  corruption that appears during network trouble.
- **Config is environment-overridable** (`CRONITOR_URL`, `API_URL`, `FLAG`, `MIN_HASHRATE`,
  `PROC`, `WATCHDOG_PATH`) with production defaults — this is what lets the [tests](#12-testing)
  run the real script against mocks. Explicit `PATH` includes Homebrew's `/usr/local/bin` for `jq`.

### 5.4 Watchdog daemon — `net.nottotouchthesun.xmrstak-watchdog`

`StartInterval 300` + `RunAtLoad`, logging to `/usr/local/var/log/xmrstak-watchdog.{log,err}`.
Runs as root. Deliberately **separate** from the miner — an independent verifier can report the
miner's death; a self-reporting miner cannot. It has fired every 5 min for the machine's full
uptime; the timer has never been a problem (see §13).

### 5.5 Log-cleanup daemon — `net.nottotouchthesun.xmrstak-logclean`

A `StartCalendarInterval` job (**1st of each month, 04:17**) that `rm -f`s the watchdog
`.log`/`.err`. The watchdog writes one line per run (~7 MB/year); this keeps it bounded with no
rotation. `rm` is safe because the watchdog recreates its log on the next run.

### 5.6 Pause/resume helper scripts — `~/bin/xmr-stak-{start,stop}.sh`

The toggle mechanics the SwiftBar plugin (and the operator) call. Both are user-level, no sudo,
and log to `~/log/xmrstak-toggle.log`.

- **`xmr-stak-start.sh`** — `touch`es the flag (launchd starts the miner), then polls up to 8 s
  to confirm the process came up. (RandomX warms up ~60–90 s before the API reports a hashrate.)
- **`xmr-stak-stop.sh`** — `rm`s the flag (so launchd won't relaunch) **and** `pkill`s
  `xmr-stak-rx` (SIGTERM, escalating to SIGKILL) — because, per §4, launchd will not stop a
  running miner on its own.

### 5.7 SwiftBar plugin — `~/Library/Application Support/SwiftBar/Plugins/xmrstak.10s.sh`

The menu-bar face of the flag (10-second refresh; the `.10s.` in the filename sets the cadence).
Verified installed and working.

- **Mining:** `⛏ N H/s` (`color=lawngreen`), menu items `Monero mining: ON` / `Pause Monero
  mining` (→ `xmr-stak-stop.sh`).
- **Paused:** `⛏ paused` (`color=orange`), menu items `Monero mining: PAUSED` / `Resume Monero
  mining` (→ `xmr-stak-start.sh`).
- The blockchain name is a single `CHAIN="Monero"` variable at the top of the plugin.
- Live hashrate comes from the same `127.0.0.1:31337` API as the watchdog, and is **hardened
  the same way** (`tr -d '[:cntrl:]'` before `jq`) — otherwise the corrupted `api.json` shows
  `?` (the §13 menu-bar bug).

It is a *view* — no state, the only component needing a GUI login, and the only optional one.
If it isn't running, nothing about mining, recovery, or alerting changes. It holds **no
credential** (it toggles via the helper scripts and only reads the local API).

### 5.8 Cronitor monitor (external)

A heartbeat/telemetry monitor (key `YOUR_MONITOR_KEY`, schedule `*/5 * * * *`, ~15 min grace, tolerance
1 miss + 1 fail, Telegram alerts). Two reporting paths: an **active `state=fail`** (watchdog
found a problem — alerts fast) and **silence** (nothing pinged — covers a powered-off box,
panic, dead network, dead watchdog; grace expiry raises *Missed Execution*). A healthy run —
including an intentional pause — sends `state=complete`, which clears any red.

### 5.9 Power management

`sudo pmset -a sleep 0` — system-level, login-independent, applied at boot. Replaced Amphetamine
(a GUI app that can't hold wakefulness before login). `displaysleep` is left alone.

---

## 6. Operational states

| State | Flag | Miner | Watchdog reports | Monitor |
|---|---|---|---|---|
| Mining | present | running | `complete` + hashrate | green |
| Paused (intentional) | absent | stopped by `stop.sh` (rm flag + pkill) | `complete`, `msg=paused` | green |
| Miner crashed | present | restarting via KeepAlive | `fail`, `process_down` | red after tolerance |
| Alive but not earning | present | running, <200 H/s | `fail`, `low_hashrate` | red after tolerance |
| Local API down / payload corrupt | present | running | `fail`, `api_unreachable` | red after tolerance |
| Box down / network gone | — | — | *nothing* | Missed Execution |

**Transitions:** **Boot** → boot-enable touches flag → miner starts → warmup → steady.
**Pause** → SwiftBar runs `stop.sh` (rm flag + kill) → watchdog reports `paused`. **Resume** →
SwiftBar runs `start.sh` (touch flag) → launchd starts miner → warmup. **Reboot while paused** →
boot-enable recreates the flag → mining resumes.

---

## 7. Failure modes

| Failure | Detected by | Recovery |
|---|---|---|
| Miner process crashes | `pgrep`; also KeepAlive | Automatic — launchd relaunches |
| Miner hangs / throttles to ~0 | hashrate check | Manual (alert fires) |
| Pool unreachable / network down | hashrate → 0 → hashrate check | Miner retries pool; alert if sustained |
| Corrupted API payload (control chars) | tolerated — control chars stripped before `jq` | Automatic; no false `api_unreachable` |
| Local API genuinely down but miner fine | `api_unreachable` (distinct from low_hashrate) | Manual; API retry absorbs restart blips |
| Machine off / panics / net gone | Cronitor silence → Missed Execution | Manual |
| Watchdog stops running | Cronitor silence → Missed Execution | Manual |
| Lost/failed Cronitor ping | ping retry + logged `http=` code | Automatic on the next healthy run |
| Operator kills miner without clearing flag | `pgrep` → `fail` | False alert — **pause via the toggle instead** |

**Deliberate gap:** nothing monitors the pool-side view (rejected shares). Reject ratio has been
healthy (~0.36% lifetime); it's the sensor to add if reject rates climb.

---

## 8. Key design decisions

| Decision | Rationale | Rejected alternative |
|---|---|---|
| LaunchDaemon, not login item | Only daemons run before/without login | Terminal login item — fires only after login |
| Flag file as control plane | No-sudo toggle; launchd does the privileged start work | Menu-bar app calling `launchctl` — root on every click |
| `KeepAlive → PathState` for start/restart | Boot start + crash recovery in one binding | `KeepAlive: true` — would resurrect a paused miner |
| Explicit `pkill` in `stop.sh` | `PathState` won't stop a *running* miner, only block restart | Relying on launchd to stop it — it doesn't |
| Boot-enable job | Enforces "mining is the default" | Sticky pause — operator wants mining to resume |
| Separate watchdog daemon | An independent observer can report the miner's death | Self-reporting miner — can't report its own crash |
| Verified, self-healing ping + log | A lost ping retries and is recorded, never silent | Fire-and-forget `curl … >/dev/null || true` (the old bug) |
| Strip control chars before `jq` | Robust to the miner's corrupted `error_log` payload | Raw `curl | jq` — breaks during outages (the §13 bugs) |
| Monthly `rm` of the log | Bounded size, zero moving parts | Log rotation — unnecessary complexity |
| SwiftBar as optional view | System is fully functional headless | A toggle that owns state — becomes a dependency |

---

## 9. Security

- **The Cronitor telemetry URL is a credential** and lives in **exactly one file**: the live
  watchdog script `~/bin/xmr-stak-watchdog.sh`. The SwiftBar plugin and the start/stop helpers
  hold no secret. The repo's archived copy uses a placeholder (`YOUR_CRONITOR_API_KEY`), so it is
  safe to publish — the real URL never leaves the box.
- **`pools.txt` holds the pool login** (wallet address / worker) — placeholdered in the repo copy
  (`YOUR_MONERO_WALLET_ADDRESS`); the real value is on the box.
- **The miner's JSON API is unauthenticated** (`http_login`/`http_pass` empty in `config.txt`) —
  intended localhost-only; confirm it is not reachable from the LAN.
- **No inbound exposure** — all external connections are outbound (Stratum to the pool, HTTPS to
  Cronitor).
- **Auditable toggle path** — pause/resume are plain shell scripts (`touch`/`rm`/`pkill` on
  user-owned things); no setuid, no daemon accepting commands.

---

## 10. File inventory

See **`engineering.md`** for the authoritative, annotated inventory with every config knob. Key paths:

| Path | Role |
|---|---|
| `/Users/USERNAME/.xmrstak_enabled` | Flag — the control plane |
| `…/xmr-stak/github-repo/xmr-stak/bin/xmr-stak-rx` | Miner binary (rebuilt Jun 2026 w/ httpd; `.nohttp.bak` = old) |
| `…/bin/{config.txt,cpu.txt,pools.txt}` | Miner config (httpd_port, threads, pool creds) |
| `/Users/USERNAME/bin/xmr-stak-watchdog.sh` | Watchdog logic (`.sh.bak` = pre-hardening backup) |
| `/Users/USERNAME/bin/xmr-stak-{start,stop}.sh` | Pause/resume helpers (`*-neutralized` = retired launchers) |
| `/Library/LaunchDaemons/net.nottotouchthesun.{xmrstak,xmrstak-enable,xmrstak-watchdog,xmrstak-logclean}.plist` | The four daemons |
| `~/Library/Application Support/SwiftBar/Plugins/xmrstak.10s.sh` | Menu-bar plugin |
| `/usr/local/var/log/xmrstak{,-watchdog}.{log,err}` · `~/log/xmrstak-toggle.log` | Logs |
| `<repo>/architecture.md`, `engineering.md`, `README.md`, `test/` | Docs + tests (this directory) |

---

## 11. Operations runbook

```bash
# Health at a glance
pgrep -fl xmr-stak-rx
curl -s http://127.0.0.1:31337/api.json | tr -d '[:cntrl:]' | jq -r '.hashrate.total[0]'
sudo launchctl list | grep nottotouchthesun
tail -f /usr/local/var/log/xmrstak-watchdog.log        # live watchdog run history

# Pause / resume (same as the SwiftBar toggle)
~/bin/xmr-stak-stop.sh      # pause: rm flag + kill miner
~/bin/xmr-stak-start.sh     # resume: touch flag; launchd starts miner

# Force a watchdog run; reload a daemon after editing its plist
sudo launchctl kickstart -k system/net.nottotouchthesun.xmrstak-watchdog
sudo launchctl bootout   system/net.nottotouchthesun.xmrstak-watchdog
sudo launchctl bootstrap system /Library/LaunchDaemons/net.nottotouchthesun.xmrstak-watchdog.plist
```

**Before CPU-heavy work** (`brew upgrade`): **pause via the toggle**, not by killing the miner
directly (that raises a false `process_down`). **Avoid `log show`** — it hangs on this hardware.

---

## 12. Testing

`test/run_tests.sh` runs the **real** watchdog against mocked `curl`/`pgrep`/`sleep` with
env-injected config — no real network, no real miner, and it never touches the live flag or the
Cronitor credential. **14 cases / 49 assertions** cover every branch and every hardening fix
(paused, process_down, healthy, low/zero/null hashrate, `api_unreachable`, both retries, the
ping outage path, and a control-char-corrupted API payload). Run `./test/run_tests.sh`
(exit 0 = pass). Details in `test/test.md`.

---

## 13. Incident history

**Watchdog silence (~20 h Missed Execution) — resolved 2026-07-21.** The timer was never the
cause (`runs = 7176`, matching a 24-day uptime at one run / 5 min). Root cause was a
**fire-and-forget ping** (`curl … >/dev/null 2>&1 || true`) — no retry, result discarded — so a
lost green during a real internet outage got no second chance and left no trace. Fixed with the
verified/retrying/logged ping (§5.3).

**Post-outage `api_unreachable` / menu-bar `?` — same day.** A manual outage test then exposed a
second failure: during the outage the miner flooded its in-memory `error_log` with socket
errors, one containing a **raw control character**, making the entire `api.json` unparseable by
`jq`. Both the watchdog (→ false `api_unreachable`, Cronitor stuck red) and the SwiftBar plugin
(→ `?` for H/s) choked on it, even though the miner never stopped hashing. Both API parsers now
**strip control chars before `jq`** (§5.3, §5.7). All behavior is locked in by the [tests](#12-testing).

**Upstream note:** `xmr-stak` is archived (this binary rebuilt Jun 2026 from the Oct-2021
source, with the httpd API enabled) and will never be patched. It works because RandomX has been
stable since 2019; the day a breaking change lands, the miner is the canary and the migration
target is **XMRig**.
