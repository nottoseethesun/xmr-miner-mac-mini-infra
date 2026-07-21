# Engineering: files, configuration, and procedures

The operational map for the mining rig — **where every file lives, what configures it, and how
to install, build, and test.** Companion to `architecture.md` (which explains *why*). For the
system's behavior and design rationale, read that first.

## 0. Repo vs. the box

- **This directory** (`~/code/xmr-miner-mac-mini-infra/`) holds the **docs, tests, and an archive
  copy** of the source + config (under `source-code-and-config/`). It is not the running system.
- **The live system** runs from scattered locations on the Mac mini (`~/bin`,
  `/Library/LaunchDaemons`, the SwiftBar plugin dir, the miner tree). Editing a copy here does
  **not** change the running system — you must deploy it (see §7).

---

## 1. Source code files

All are `bash`. None require a build step; a script edit takes effect on its next invocation
(no daemon reload needed — that's only for `.plist` changes).

| File | Deployed path | Purpose | Config knobs |
|---|---|---|---|
| `xmr-stak-watchdog.sh` | `~/bin/` | 5-min health check → Cronitor ping | env-overridable: `CRONITOR_URL`, `API_URL`, `FLAG`, `MIN_HASHRATE`, `PROC`, `WATCHDOG_PATH` (production defaults baked in). **The live file holds the Cronitor credential; the repo copy is a placeholder.** |
| `xmr-stak-start.sh` | `~/bin/` | Resume: `touch` flag, confirm process | `FLAG`, `PATH` (top of file) |
| `xmr-stak-stop.sh` | `~/bin/` | Pause: `rm` flag **and** `pkill` miner | `FLAG`, `PATH` |
| `xmrstak.10s.sh` | `~/Library/Application Support/SwiftBar/Plugins/` | Menu-bar view + Pause/Resume | `CHAIN` (="Monero"), `API`, `FLAG`, colors (`lawngreen`/`orange`); refresh cadence = the `.10s.` in the filename |
| `test/run_tests.sh` | `<repo>/test/` | Watchdog test suite | `WATCHDOG` env (script under test) |

Retired, on the box but inactive: `~/bin/*-neutralized` (old Terminal-launcher scripts) and
`~/bin/xmr-stak-watchdog.sh.bak` (pre-hardening backup). Not part of the archive.

---

## 2. Configuration files (stand-alone)

| File | Path | Purpose / key settings |
|---|---|---|
| Flag | `/Users/USERNAME/.xmrstak_enabled` | Control plane. Present = should mine; absent = paused. |
| `config.txt` | `…/xmr-stak/github-repo/xmr-stak/bin/` | Miner config. `"httpd_port" : 31337` (line 127) enables the local API; `http_login`/`http_pass` empty (line 139–140) = **unauthenticated** (localhost-only). |
| `cpu.txt` | `…/bin/` | RandomX thread/affinity layout (2 cores / 4 threads). |
| `pools.txt` | `…/bin/` | Pool `pool.supportxmr.com:9000`, TLS on, **wallet address + worker login.** |
| `net.nottotouchthesun.xmrstak.plist` | `/Library/LaunchDaemons/` | Miner daemon: `UserName USERNAME`, `WorkingDirectory …/bin`, `RunAtLoad`, `KeepAlive→PathState` on the flag. |
| `…xmrstak-enable.plist` | `/Library/LaunchDaemons/` | Boot-enable: `RunAtLoad` one-shot, `touch` the flag. |
| `…xmrstak-watchdog.plist` | `/Library/LaunchDaemons/` | Watchdog: `StartInterval 300`, `RunAtLoad`, log paths. |
| `…xmrstak-logclean.plist` | `/Library/LaunchDaemons/` | Log cleanup: `StartCalendarInterval` (Day 1, 04:17), `rm -f` the watchdog logs. |
| SwiftBar plugin dir | `defaults read com.ameba.SwiftBar PluginDirectory` | → `~/Library/Application Support/SwiftBar/Plugins` |

**System-level configuration** (not files): `sudo pmset -a sleep 0` (never sleep), `sudo
trimforce enable` (SSD TRIM). Inspect with `pmset -g` / `system_profiler SPSerialATADataType`.

**External configuration** (Cronitor web UI, no local file): monitor key `YOUR_MONITOR_KEY`, schedule
`*/5 * * * *`, grace ~15 min, tolerance 1 miss + 1 fail, Telegram alerting.

---

## 3. Secrets & placeholders

| Secret | Where | Sensitivity |
|---|---|---|
| Cronitor telemetry URL | `xmr-stak-watchdog.sh` **only** | **High** — holder can spoof "healthy" pings or fire false alerts. |
| Pool wallet / worker | `pools.txt` | Low — Monero receive address is public (visible on the pool page), can't spend. |

In the archived copies these are replaced with **placeholders** (`YOUR_CRONITOR_API_KEY`,
`YOUR_MONERO_WALLET_ADDRESS`, `pool_password: x`, and `USERNAME` for the account) — fill them in
on deploy. The **real** values exist only in the live files on the box, so this repo is safe to
publish; only `.claude/` (local Claude Code settings) is gitignored.

---

## 4. Logs

| Log | Written by | Notes |
|---|---|---|
| `/usr/local/var/log/xmrstak.{log,err}` | miner | miner stdout/stderr |
| `/usr/local/var/log/xmrstak-watchdog.{log,err}` | watchdog daemon | one line per run; `rm`'d monthly by the logclean daemon |
| `~/log/xmrstak-toggle.log` | start/stop scripts | pause/resume audit trail |

---

## 5. Install & deploy procedures

**Prerequisites (Homebrew):** `brew install jq` (watchdog/plugin), plus SwiftBar (menu bar).
Miner runtime libs (`libmicrohttpd`, `hwloc`, `openssl`) are only needed if rebuilding (§6).

**A LaunchDaemon** (needs sudo — this box has no passwordless sudo, so run these yourself):
```bash
sudo cp <plist> /Library/LaunchDaemons/
sudo chown root:wheel /Library/LaunchDaemons/<plist>
sudo chmod 644 /Library/LaunchDaemons/<plist>
sudo launchctl bootstrap system /Library/LaunchDaemons/<plist>     # load
# after editing an installed plist, reload it (launchd does NOT re-read on its own):
sudo launchctl bootout   system/<label>
sudo launchctl bootstrap system /Library/LaunchDaemons/<plist>
```

**A shell script** (`~/bin/*.sh`) — no sudo, no reload:
```bash
cp <script> ~/bin/ && chmod +x ~/bin/<script>     # next invocation uses it
```

**The SwiftBar plugin** — no sudo:
```bash
cp xmrstak.10s.sh "~/Library/Application Support/SwiftBar/Plugins/" && chmod +x "$_"
# it re-runs every 10s; or click the plugin → Refresh to update immediately
```

**One-time host setup:** `sudo pmset -a sleep 0` and `sudo trimforce enable` (reboots).

**Redeploying from the archive:** each file in `source-code-and-config/` maps to a live path —
see that folder's `README.md` for the file→destination table.

---

## 6. Build procedure (miner) — rare

Only needed to (re)produce `xmr-stak-rx`. **`xmr-stak` is deprecated/archived** — for a new build prefer the maintained **[XMRig](https://github.com/xmrig/xmrig)**, which would require setup changes (different config format, HTTP API, and `xmrig` process name). The current binary was built **Jun 2026** with the
HTTP API; the pre-API Oct-2021 binary is kept as `bin/xmr-stak-rx.nohttp.bak`.

- **Source:** `~/code/xmr-stak/github-repo/xmr-stak/` (out-of-source `build/`).
- **The option that matters:** **`MICROHTTPD_ENABLE`** — this is what provides the `:31337`
  HTTP API. It **defaults to ON** and links `libmicrohttpd`; a build without the library falls
  back to no-HTTP (which is what the Oct-2021 `.nohttp.bak` is). You'd only pass
  `-DMICROHTTPD_ENABLE=OFF` to *disable* it. Confirmed in `build/CMakeCache.txt`:
  `MICROHTTPD_ENABLE:BOOL=ON`, `MHTD:FILEPATH=/usr/local/lib/libmicrohttpd.dylib`.
- Other cache settings: `CMAKE_BUILD_TYPE=Release`, `OpenSSL_ENABLE=ON` (TLS pool),
  `CUDA_ENABLE=OFF`, `OpenCL_ENABLE=OFF` (CPU-only RandomX).

```bash
brew install cmake libmicrohttpd hwloc openssl
cd ~/code/xmr-stak/github-repo/xmr-stak && mkdir -p build && cd build
cmake -DMICROHTTPD_ENABLE=ON -DOpenSSL_ENABLE=ON -DCUDA_ENABLE=OFF -DOpenCL_ENABLE=OFF \
      -DCMAKE_BUILD_TYPE=Release ..
make -j4                # → bin/xmr-stak-rx
```

> ⚠️ **Risk:** this is an archived 2021 codebase against Monterey's current toolchain and
> Homebrew's recently-upgraded libraries — it may not compile cleanly, and a failed rebuild
> can cost you the known-good binary. **Back up `bin/xmr-stak-rx` first.** Don't rebuild casually.

---

## 7. Test procedure

```bash
./test/run_tests.sh              # exit 0 = all pass, 1 = a failure, 2 = setup error
WATCHDOG=/path/to/x.sh ./test/run_tests.sh   # test a different copy
```

Runs the **real** watchdog against mocked `curl`/`pgrep`/`sleep` with env-injected config — no
real network, no real miner, never touches the live flag or the Cronitor credential. 14 cases /
49 assertions cover every branch and hardening fix. No build step. Design + matrix + how to add
a case: `test/test.md`.

---

## 8. Smoke test / quick verify

```bash
pgrep -fl xmr-stak-rx                                                   # miner alive?
curl -s http://127.0.0.1:31337/api.json | tr -d '[:cntrl:]' | jq -r '.hashrate.total[0]'   # hashrate
sudo launchctl list | grep nottotouchthesun                            # daemons loaded
tail -n1 /usr/local/var/log/xmrstak-watchdog.log                       # last watchdog run
bash "$HOME/Library/Application Support/SwiftBar/Plugins/xmrstak.10s.sh" | head -1   # menu line
```

Note the `tr -d '[:cntrl:]'` in the hashrate check — the raw `api.json` can carry control chars
from the miner's `error_log` that break `jq` (see `architecture.md` §13).

---

## 9. The archive — `source-code-and-config/`

A consolidated copy of the deployed source and stand-alone config, so this repo captures the
real system in one place. Excludes built artifacts (`xmr-stak-rx`, `*.a`, `*.nohttp.bak`,
CMake output) and test results. Structure mirrors the deployment (`bin/`, `swiftbar/`,
`launchd/`, `miner-config/`); see its `README.md` for the file→live-path map and the secrets note.
Regenerate it by re-copying from the live paths listed there.
