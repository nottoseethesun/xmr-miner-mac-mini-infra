#!/bin/bash
# Test suite for xmr-stak-watchdog.sh
#
# Runs the REAL installed watchdog against mocked curl / pgrep / sleep and
# env-injected config. No real network, no real miner, and it NEVER touches the
# real mining flag or the real Cronitor URL.
#
# Usage:   ./test/run_tests.sh          (exit 0 = all pass, 1 = a failure, 2 = setup error)
# Override the script under test:  WATCHDOG=/path/to/xmr-stak-watchdog.sh ./test/run_tests.sh
#
# See test.md for the design and the full test matrix.
set -uo pipefail

WATCHDOG="${WATCHDOG:-/Users/USERNAME/bin/xmr-stak-watchdog.sh}"
REALPATH="$PATH"

[ -f "$WATCHDOG" ] || { echo "ERROR: watchdog not found at $WATCHDOG (set WATCHDOG= to override)" >&2; exit 2; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/wdtest.XXXXXX")" || exit 2
MOCK_BIN="$WORK/bin"; MOCK_STATE="$WORK/state"; FLAGFILE="$WORK/flag"
mkdir -p "$MOCK_BIN" "$MOCK_STATE"
trap 'rm -rf "$WORK"' EXIT

# ---------------------------------------------------------------- mocks -----
# curl: distinguishes a Cronitor ping (has -w) from an API read (no -w).
#   ping     -> records the URL, returns the next code from $MOCK_PING_CODES.
#   api read -> returns $MOCK_API_BODY, or fails per $MOCK_API_FAIL / $MOCK_API_FIRST_FAIL.
cat > "$MOCK_BIN/curl" <<'EOF'
#!/bin/bash
url="${@: -1}"
case " $* " in *" -w "*) is_ping=1 ;; *) is_ping=0 ;; esac
if [ "$is_ping" = 1 ]; then
  printf '%s\n' "$url" >> "$MOCK_STATE/pings.log"
  n=$(cat "$MOCK_STATE/ping_n" 2>/dev/null || echo 0); n=$((n+1)); echo "$n" > "$MOCK_STATE/ping_n"
  i=0; code=""; last=""
  for c in ${MOCK_PING_CODES:-200}; do i=$((i+1)); [ "$i" = "$n" ] && code="$c"; last="$c"; done
  [ -z "$code" ] && code="$last"
  printf '%s' "$code"                       # emulate curl -w '%{http_code}' (no newline)
  case "$code" in 2??) exit 0 ;; *) exit 7 ;; esac
else
  n=$(cat "$MOCK_STATE/api_n" 2>/dev/null || echo 0); n=$((n+1)); echo "$n" > "$MOCK_STATE/api_n"
  [ "${MOCK_API_FAIL:-0}" = 1 ] && exit 7
  [ "${MOCK_API_FIRST_FAIL:-0}" = 1 ] && [ "$n" = 1 ] && exit 7
  printf '%s' "$MOCK_API_BODY"
  exit 0
fi
EOF

cat > "$MOCK_BIN/pgrep" <<'EOF'
#!/bin/bash
[ "${MOCK_PROC_UP:-1}" = 1 ] && exit 0 || exit 1
EOF

cat > "$MOCK_BIN/sleep" <<'EOF'
#!/bin/bash
exit 0
EOF
chmod +x "$MOCK_BIN/curl" "$MOCK_BIN/pgrep" "$MOCK_BIN/sleep"

# -------------------------------------------------------------- harness -----
pass=0; fail=0; current=""; OUT=""; RC=0; PINGS=""
ok() { pass=$((pass+1)); printf '    ok   %s\n' "$1"; }
no() { fail=$((fail+1)); printf '    FAIL %s\n' "$1"; }

reset() { unset FLAG_PRESENT MOCK_PROC_UP MOCK_API_FAIL MOCK_API_FIRST_FAIL MOCK_PING_CODES MOCK_API_BODY MIN_HASHRATE; }

run_case() {
  : "${FLAG_PRESENT:=1}" "${MOCK_PROC_UP:=1}" "${MOCK_API_FAIL:=0}" "${MOCK_API_FIRST_FAIL:=0}"
  : "${MOCK_PING_CODES:=200}" "${MOCK_API_BODY:=}" "${MIN_HASHRATE:=200}"
  rm -f "$MOCK_STATE/ping_n" "$MOCK_STATE/api_n" "$MOCK_STATE/pings.log"; touch "$MOCK_STATE/pings.log"
  if [ "$FLAG_PRESENT" = 1 ]; then touch "$FLAGFILE"; else rm -f "$FLAGFILE"; fi
  OUT=$(
    WATCHDOG_PATH="$MOCK_BIN:$REALPATH" \
    CRONITOR_URL="https://mock.invalid/p/test/KEY" API_URL="http://mock.invalid/api.json" \
    FLAG="$FLAGFILE" PROC="mock-proc" MIN_HASHRATE="$MIN_HASHRATE" \
    MOCK_STATE="$MOCK_STATE" MOCK_PROC_UP="$MOCK_PROC_UP" \
    MOCK_API_FAIL="$MOCK_API_FAIL" MOCK_API_FIRST_FAIL="$MOCK_API_FIRST_FAIL" \
    MOCK_API_BODY="$MOCK_API_BODY" MOCK_PING_CODES="$MOCK_PING_CODES" \
    bash "$WATCHDOG" 2>&1
  )
  RC=$?
  PINGS="$(cat "$MOCK_STATE/pings.log" 2>/dev/null)"
}

expect_rc()     { [ "$RC" = "$1" ] && ok "$current: rc=$1" || no "$current: rc=$RC (expected $1)"; }
expect_log()    { case "$OUT"   in *"$1"*) ok "$current: log has '$1'" ;; *) no "$current: log missing '$1' | got: $OUT" ;; esac; }
expect_no_log() { case "$OUT"   in *"$1"*) no "$current: log unexpectedly has '$1' | got: $OUT" ;; *) ok "$current: log lacks '$1'" ;; esac; }
expect_ping()   { case "$PINGS" in *"$1"*) ok "$current: ping has '$1'" ;; *) no "$current: ping missing '$1' | got: $PINGS" ;; esac; }

echo "watchdog under test: $WATCHDOG"
echo

# ---------------------------------------------------------------- cases -----
current="paused (flag absent)"; echo "$current"
reset; FLAG_PRESENT=0; run_case
expect_rc 0; expect_log "state=complete"; expect_log "msg=paused"; expect_log "hashrate=0"; expect_log "http=200"
expect_ping "state=complete"; expect_ping "msg=paused"

current="process_down (flag present, miner gone)"; echo "$current"
reset; MOCK_PROC_UP=0; run_case
expect_rc 0; expect_log "state=fail"; expect_log "msg=process_down"; expect_log "hashrate=0"

current="healthy mining (412 H/s)"; echo "$current"
reset; MOCK_API_BODY='{"hashrate":{"total":[412,410,408]}}'; run_case
expect_rc 0; expect_log "state=complete"; expect_log "hashrate=412"; expect_no_log "msg="
expect_ping "state=complete"; expect_ping "metric=hashrate:412"

current="low_hashrate (150 < 200)"; echo "$current"
reset; MOCK_API_BODY='{"hashrate":{"total":[150,140,130]}}'; run_case
expect_rc 0; expect_log "state=fail"; expect_log "msg=low_hashrate"; expect_log "hashrate=150"

current="threshold inclusive (exactly 200)"; echo "$current"
reset; MOCK_API_BODY='{"hashrate":{"total":[200,0,0]}}'; run_case
expect_log "state=complete"; expect_log "hashrate=200"

current="threshold just below (199)"; echo "$current"
reset; MOCK_API_BODY='{"hashrate":{"total":[199,0,0]}}'; run_case
expect_log "state=fail"; expect_log "msg=low_hashrate"

current="rounding (411.6 -> 412)"; echo "$current"
reset; MOCK_API_BODY='{"hashrate":{"total":[411.6,0,0]}}'; run_case
expect_log "state=complete"; expect_log "hashrate=412"

current="api_unreachable (both reads fail)"; echo "$current"
reset; MOCK_API_FAIL=1; run_case
expect_rc 0; expect_log "state=fail"; expect_log "msg=api_unreachable"; expect_log "hashrate=0"

current="api retry recovers (first read fails, retry ok)"; echo "$current"
reset; MOCK_API_FIRST_FAIL=1; MOCK_API_BODY='{"hashrate":{"total":[430,420,410]}}'; run_case
expect_rc 0; expect_log "state=complete"; expect_log "hashrate=430"

current="null hashrate -> api_unreachable (not low_hashrate)"; echo "$current"
reset; MOCK_API_BODY='{"hashrate":{"total":[null,null,null]}}'; run_case
expect_log "state=fail"; expect_log "msg=api_unreachable"

current="genuine zero -> low_hashrate (not unreachable)"; echo "$current"
reset; MOCK_API_BODY='{"hashrate":{"total":[0,0,0]}}'; run_case
expect_log "state=fail"; expect_log "msg=low_hashrate"; expect_log "hashrate=0"

current="ping retry self-heals (000 then 200)"; echo "$current"
reset; MOCK_API_BODY='{"hashrate":{"total":[412,0,0]}}'; MOCK_PING_CODES="000 200"; run_case
expect_rc 0; expect_log "state=complete"; expect_log "http=200"; expect_log "tries=2"

current="ping outage (000 both tries, job still exits 0)"; echo "$current"
reset; MOCK_API_BODY='{"hashrate":{"total":[412,0,0]}}'; MOCK_PING_CODES="000"; run_case
expect_rc 0; expect_log "http=000"; expect_log "tries=2"

current="malformed JSON (control char in error_log) still parses"; echo "$current"
reset; MOCK_API_BODY=$'{"error_log":"RECEIVE error: socket\001closed","hashrate":{"total":[412,0,0]}}'; run_case
expect_rc 0; expect_log "state=complete"; expect_log "hashrate=412"

# -------------------------------------------------------------- summary -----
echo
echo "-------------------------------------------"
printf 'PASS: %d   FAIL: %d\n' "$pass" "$fail"
[ "$fail" = 0 ] && { echo "ALL TESTS PASSED"; exit 0; } || { echo "SOME TESTS FAILED"; exit 1; }
