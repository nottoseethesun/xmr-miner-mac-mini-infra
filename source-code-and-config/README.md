# source-code-and-config

Copies of the mining rig's **deployed source code and stand-alone configuration files**, so this
repo is a self-contained snapshot of the real system. **Built artifacts and test results are
intentionally excluded** (the `xmr-stak-rx` binary, `*.a`, `*.nohttp.bak`, CMake output, logs).

These are *copies* — editing them here does **not** change the running system. To deploy, copy a
file back to its live path (below) and, for a `.plist`, reload the daemon. See `../engineering.md` §5.

## Placeholders — fill in before deploying

Anything sensitive has been replaced with a placeholder, so this folder is safe to publish:

- `bin/xmr-stak-watchdog.sh` — `CRONITOR_URL` uses `YOUR_CRONITOR_API_KEY`/`YOUR_MONITOR_KEY`.
- `miner-config/pools.txt` — `wallet_address` is `YOUR_MONERO_WALLET_ADDRESS`, `pool_password` is `x`.
- Paths use `USERNAME` for the account name.

Substitute the real values (from the live files on the box) before deploying any copy.

## Manifest — file → live path

| Archive file | Deployed to | Kind |
|---|---|---|
| `bin/xmr-stak-watchdog.sh` | `~/bin/xmr-stak-watchdog.sh` | source (Cronitor URL → placeholder) |
| `bin/xmr-stak-start.sh` | `~/bin/xmr-stak-start.sh` | source |
| `bin/xmr-stak-stop.sh` | `~/bin/xmr-stak-stop.sh` | source |
| `swiftbar/xmrstak.10s.sh` | `~/Library/Application Support/SwiftBar/Plugins/xmrstak.10s.sh` | source |
| `launchd/net.nottotouchthesun.xmrstak.plist` | `/Library/LaunchDaemons/…` | config (miner daemon) |
| `launchd/net.nottotouchthesun.xmrstak-enable.plist` | `/Library/LaunchDaemons/…` | config (boot-enable) |
| `launchd/net.nottotouchthesun.xmrstak-watchdog.plist` | `/Library/LaunchDaemons/…` | config (watchdog daemon) |
| `launchd/net.nottotouchthesun.xmrstak-logclean.plist` | `/Library/LaunchDaemons/…` | config (log cleanup) |
| `miner-config/config.txt` | `…/xmr-stak/github-repo/xmr-stak/bin/config.txt` | config (httpd_port etc.) |
| `miner-config/cpu.txt` | `…/bin/cpu.txt` | config (threads) |
| `miner-config/pools.txt` | `…/bin/pools.txt` | config (wallet/login → placeholder) |

The watchdog **test suite** is not duplicated here — it lives in `../test/`.
