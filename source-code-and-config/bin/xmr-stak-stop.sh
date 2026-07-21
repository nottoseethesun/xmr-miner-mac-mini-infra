#!/bin/bash
# xmr-stak-stop.sh — pause/stop the miner.
#
# Removes the enable flag AND terminates the running process. Important: launchd's
# KeepAlive/PathState on the flag only prevents *restart-after-exit* — it does NOT
# kill a healthy running miner when the flag disappears — so we stop the process
# ourselves. With the flag gone, launchd won't bring it back. No sudo required.
#
# Lasts until you resume OR reboot (the boot-enable job re-creates the flag at boot).
#   Resume with:  xmr-stak-start.sh   (or:  touch /Users/USERNAME/.xmrstak_enabled )
#
export PATH="/usr/local/bin:/usr/bin:/bin"
FLAG="/Users/USERNAME/.xmrstak_enabled"
echo "$(date '+%F %T') STOP  (invoked by $(ps -o comm= -p "$PPID" 2>/dev/null | tr -d ' '))" >> /Users/USERNAME/log/xmrstak-toggle.log 2>/dev/null

rm -f "$FLAG"                      # so launchd won't restart it
pkill -x xmr-stak-rx 2>/dev/null   # stop the running miner (SIGTERM)

# confirm it's down (escalate to SIGKILL if it lingers)
for i in $(seq 1 8); do
  pgrep -x xmr-stak-rx >/dev/null 2>&1 || { echo "✓ Miner stopped (flag removed)."; exit 0; }
  sleep 1
done
echo "Miner still present after 8s — sending SIGKILL."
pkill -9 -x xmr-stak-rx 2>/dev/null
exit 0
