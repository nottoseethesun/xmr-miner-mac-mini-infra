#!/bin/bash
# xmr-stak-rx watchdog -> Cronitor telemetry
# - flag absent  -> intentionally paused -> report "paused" (state=complete, no alert)
# - flag present -> require process alive AND hashrate >= threshold, else "fail"
# Every run logs ONE timestamped line to stdout (StandardOutPath): state, hashrate, Cronitor HTTP code.
# The ping retries once and records its HTTP status, so a lost/failed ping is visible and gets a second chance.
set -uo pipefail
export PATH="${WATCHDOG_PATH:-/usr/local/bin:/usr/bin:/bin}"

# Config — overridable via environment (production uses these defaults). This is what makes the script testable.
CRONITOR_URL="${CRONITOR_URL:-https://cronitor.link/p/YOUR_CRONITOR_API_KEY/YOUR_MONITOR_KEY}"
API_URL="${API_URL:-http://127.0.0.1:31337/api.json}"
FLAG="${FLAG:-/Users/USERNAME/.xmrstak_enabled}"
MIN_HASHRATE="${MIN_HASHRATE:-200}"
PROC="${PROC:-xmr-stak-rx}"

log() {  # timestamped one-liner to stdout
  printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"
}

ping() {  # $1=state  $2=hashrate  $3=msg(optional).  Retries once on a non-2xx; always logs the HTTP code.
  local state="$1" hr="${2:-0}" msg="${3:-}"
  local url="${CRONITOR_URL}?state=${state}&metric=hashrate:${hr}"
  [ -n "$msg" ] && url="${url}&msg=${msg}"
  local code try
  for try in 1 2; do
    code=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 10 "$url" 2>/dev/null); code=${code:-000}
    case "$code" in 2??) break ;; esac
    [ "$try" = 1 ] && sleep 5
  done
  log "state=${state} hashrate=${hr}${msg:+ msg=${msg}} http=${code} tries=${try}"
}

# 0) intentionally paused?
if [ ! -e "$FLAG" ]; then
  ping complete 0 paused
  exit 0
fi

# 1) process alive?
if ! pgrep -f "$PROC" >/dev/null 2>&1; then
  ping fail 0 process_down
  exit 0
fi

# 2) actually hashing?  read 10s total (H/s) from the local API; retry once before judging.
read_hr() {
  # `tr` strips raw control chars the miner sometimes emits into its in-memory error_log
  # (e.g. after a network outage). Left in, they make the whole api.json unparseable by jq,
  # which would look like an unreachable API even though the miner is hashing fine.
  curl -fsS --max-time 5 "$API_URL" 2>/dev/null | tr -d '[:cntrl:]' | jq -r '.hashrate.total[0] // empty' 2>/dev/null
}
raw=$(read_hr)
[ -z "$raw" ] && { sleep 12; raw=$(read_hr); }

# API unreachable / no reading even after retry -> distinct from a genuine low hashrate
if [ -z "$raw" ]; then
  ping fail 0 api_unreachable
  exit 0
fi

hr=$(awk -v h="$raw" 'BEGIN{printf "%.0f", h+0}')
if awk -v h="$hr" -v m="$MIN_HASHRATE" 'BEGIN{exit (h+0 >= m)?0:1}'; then
  ping complete "$hr"
else
  ping fail "$hr" low_hashrate
fi
