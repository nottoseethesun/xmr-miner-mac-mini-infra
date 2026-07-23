# xmr-miner-mac-mini-infra

Documentation, tests, and an archived copy of the source/config for an unattended Monero (XMR)
mining rig on a 2014 Mac mini. The rig mines headless, comes back after any reboot, alerts
(Cronitor → Telegram) when it stops, and can be paused with one menu-bar click so the machine
can double as an entertainment box.

**Tested on:** Mac mini (late 2014, `Macmini7,1`) · macOS **Monterey 12.7.6** (build 21H1320) · Intel Core i5-4278U · Homebrew at `/usr/local`. Other models / macOS versions are untested.

> **⚠️ The miner — [`xmr-stak`](https://github.com/fireice-uk/xmr-stak) — is deprecated** (archived and unmaintained). For a new setup, use the actively-maintained **[XMRig](https://github.com/xmrig/xmrig)** instead. Switching would require changes here: XMRig has a different config format (`config.json`) and HTTP API and runs as `xmrig`, so the miner config, the launchd `ProgramArguments`, and the watchdog/plugin's API URL, hashrate parse, and `pgrep` process name would all need updating. The real value in this repo is the **infrastructure** around the miner (watchdog, alerting, one-click pause), which is largely miner-agnostic.

## Contents

- **[`architecture.md`](architecture.md)** — system design: the launchd daemons, the flag-file
  control plane, the watchdog, Cronitor alerting, failure modes, decisions, and incident
  history. The *why*.
- **[`engineering.md`](engineering.md)** — the operational map: every file's location and
  purpose, all configuration, and install / build / test procedures. The *how*.
- **[`test/`](test/)** — automated tests for the watchdog. Run `./test/run_tests.sh`
  (exit 0 = pass; see [`test/test.md`](test/test.md)).
- **[`source-code-and-config/`](source-code-and-config/)** — copies of the deployed scripts and
  config files (no built artifacts or test results). See its README for the file→live-path map.

## Scope & secrets

The **live system** runs on the Mac mini itself (daemons in `/Library/LaunchDaemons`, scripts in
`~/bin`, the plugin in SwiftBar's plugin dir). Editing the copies here changes nothing until you
deploy — see `engineering.md` §5.

Anything sensitive in the archived copies is a **placeholder** — the Cronitor URL
(`YOUR_CRONITOR_API_KEY`/`YOUR_MONITOR_KEY`), the pool wallet (`YOUR_MONERO_WALLET_ADDRESS`), and
`USERNAME` for the account name. Fill in the real values before deploying; the real Cronitor
credential lives only on the box, so **this repo is safe to publish**. (Local `.claude/` settings
are gitignored.)

## License

Licensed under the Apache License, Version 2.0 — see [`LICENSE`](LICENSE) for the full text, or
<http://www.apache.org/licenses/LICENSE-2.0>.

Unless required by applicable law or agreed to in writing, software distributed under the License
is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express
or implied. See the License for the specific language governing permissions and limitations under
the License.
