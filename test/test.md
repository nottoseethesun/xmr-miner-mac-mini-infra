# Watchdog test suite

Automated tests for `/Users/USERNAME/bin/xmr-stak-watchdog.sh` — the health-check that
reads the miner's local hashrate and pings Cronitor. The suite runs the **real
installed script** against mocked `curl`/`pgrep`/`sleep`, so every branch and every
recent fix is exercised without a real miner, real network, or any risk to live mining.

## Running

```bash
./test/run_tests.sh
```

- Exit **0** = all pass · **1** = at least one failure · **2** = setup error (script not found, etc.).
- Point it at a different copy: `WATCHDOG=/path/to/xmr-stak-watchdog.sh ./test/run_tests.sh`.
- Runs in well under a second (the real `sleep` is mocked out).

## What it validates

The watchdog was recently hardened; these tests lock in that behavior:

| Fix | Covered by |
|---|---|
| Ping **retries once** and **self-heals** a lost green | `ping retry self-heals`, `ping outage` |
| Ping never crashes the job (`http=000`, `rc=0`) | `ping outage` |
| Clean `http=000` on failure (no `000000` bug) | `ping outage` |
| `api_unreachable` split from `low_hashrate` | `api_unreachable`, `null hashrate`, `genuine zero` |
| API read **retries once** before judging | `api retry recovers` |
| Every run logs one line (state/hashrate/http/tries) | all cases (asserted on stdout) |
| Threshold is inclusive at `MIN_HASHRATE` | `threshold inclusive`, `threshold just below` |
| Hashrate rounded to a whole number | `rounding` |

## Design

**Runs the real script.** No copy, no `sed` patching — the actual installed file is
executed, so the tests reflect production.

**Config is injected via the environment.** The script reads each setting as
`VAR="${VAR:-default}"`, so production uses the built-in defaults and the tests
override them. This is the only change made for testability; production behavior is
unchanged.

| Env var | Test value | Purpose |
|---|---|---|
| `WATCHDOG_PATH` | `<mock-bin>:$PATH` | puts mock `curl`/`pgrep`/`sleep` ahead of the real ones |
| `CRONITOR_URL` | `https://mock.invalid/...` | **never** hit the real monitor; no credential in test artifacts |
| `API_URL` | `http://mock.invalid/api.json` | routed to the mock |
| `FLAG` | a temp file | **never** touch the real `~/.xmrstak_enabled` mining flag |
| `PROC` | `mock-proc` | pgrep target (mock decides up/down) |
| `MIN_HASHRATE` | `200` (default) | threshold under test |

**Mocks** (generated into a temp dir at runtime, removed on exit):

- `curl` — tells a **ping** from an **API read** by the presence of `-w`.
  A ping records its URL and returns the next code from `MOCK_PING_CODES` (e.g.
  `"000 200"` = fail then succeed). An API read returns `MOCK_API_BODY` (real JSON,
  parsed by the real `jq`) or fails per `MOCK_API_FAIL` / `MOCK_API_FIRST_FAIL`.
- `pgrep` — up/down via `MOCK_PROC_UP`.
- `sleep` — returns instantly, so the script's API/ping retry delays don't slow tests.

Real `jq`, `awk`, and `date` are used unchanged, so the actual jq filter
(`.hashrate.total[0] // empty`) and awk rounding are genuinely tested.

**Safety.** Even if a mock failed to load, `CRONITOR_URL`/`API_URL` point at
`mock.invalid` (unresolvable) and `FLAG` is a temp path — the real monitor and the
real mining flag can't be affected.

## Test matrix

| # | Case | Scenario | Expected |
|---|---|---|---|
| 1 | paused | flag absent | `state=complete msg=paused hashrate=0 http=200` |
| 2 | process_down | flag present, `pgrep` fails | `state=fail msg=process_down` |
| 3 | healthy mining | API `total[0]=412` | `state=complete hashrate=412`, no `msg=`, ping `metric=hashrate:412` |
| 4 | low_hashrate | API `total[0]=150` | `state=fail msg=low_hashrate hashrate=150` |
| 5 | threshold inclusive | API `total[0]=200` | `state=complete` (>= is inclusive) |
| 6 | threshold below | API `total[0]=199` | `state=fail msg=low_hashrate` |
| 7 | rounding | API `total[0]=411.6` | `hashrate=412 state=complete` |
| 8 | api_unreachable | both API reads fail | `state=fail msg=api_unreachable hashrate=0` |
| 9 | api retry recovers | first API read fails, retry ok (`430`) | `state=complete hashrate=430` |
| 10 | null hashrate | API `total[0]=null` | `state=fail msg=api_unreachable` |
| 11 | genuine zero | API `total[0]=0` | `state=fail msg=low_hashrate hashrate=0` |
| 12 | ping retry self-heals | ping `000` then `200` | `state=complete http=200 tries=2` |
| 13 | ping outage | ping `000` both tries | `http=000 tries=2 rc=0` |
| 14 | malformed JSON | `error_log` with a raw control char | parses anyway: `state=complete hashrate=412` |

## Notable edge cases

- **`null` vs `0` (cases 10 & 11).** `jq '... // empty'` maps a *missing* reading
  (`null`, i.e. API up but no sample yet, or unreachable after retry) to
  `api_unreachable`, while a *real* `0` stays `low_hashrate`. This is the
  distinction that kept a dead API from masquerading as a stalled miner.
- **Ping self-heal (case 12).** A single transient failure is ridden out inside one
  run. A sustained outage (case 13) correctly still fails — and, crucially, exits
  `0` so launchd doesn't thrash, while logging `http=000` so the failure is visible.
- **What is *not* covered here:** whether Cronitor's server clears a `Missed
  Execution` on a `complete` (proven manually, not unit-testable), and real network
  timing. Those are integration concerns, not script logic.

## Adding a test

Append a block to `run_tests.sh`:

```bash
current="my new case"; echo "$current"
reset
MOCK_API_BODY='{"hashrate":{"total":[NNN,0,0]}}'   # and/or FLAG_PRESENT / MOCK_PROC_UP / MOCK_PING_CODES / MOCK_API_FAIL ...
run_case
expect_rc 0
expect_log "state=..."          # asserts on the run's stdout log line
expect_ping "metric=hashrate:N" # asserts on the URL the ping curl was called with
```

`reset` clears all scenario vars; `run_case` applies defaults for anything unset.

## Files

| Path | Role |
|---|---|
| `test/run_tests.sh` | the runner (mocks + harness + cases; self-contained) |
| `test/test.md` | this document |
