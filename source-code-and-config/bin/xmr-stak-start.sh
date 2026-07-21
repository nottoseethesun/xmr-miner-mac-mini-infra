#!/bin/bash
# xmr-stak-start.sh — start/resume the miner by creating the enable flag.
#
# The launchd miner daemon (net.nottotouchthesun.xmrstak) keeps xmr-stak-rx
# alive while the flag /Users/USERNAME/.xmrstak_enabled exists
# (KeepAlive -> PathState). Creating it makes launchd start the miner.
# No sudo required.
#
# After start, RandomX warms up for ~60-90s before the :31337 API reports a
# hashrate.
#
#   Stop with:   xmr-stak-stop.sh   (or:  rm -f /Users/USERNAME/.xmrstak_enabled )
#
export PATH="/usr/local/bin:/usr/bin:/bin"
FLAG="/Users/USERNAME/.xmrstak_enabled"
echo "$(date '+%F %T') START (invoked by $(ps -o comm= -p "$PPID" 2>/dev/null | tr -d ' '))" >> /Users/USERNAME/log/xmrstak-toggle.log 2>/dev/null

if [ -e "$FLAG" ]; then
  echo "Enable flag already present; miner should be running (or starting)."
else
  touch "$FLAG" && echo "Created enable flag — launchd is starting the miner."
fi

# wait briefly and confirm the process comes up
for i in $(seq 1 8); do
  if pgrep -f xmr-stak-rx >/dev/null 2>&1; then
    echo "✓ Miner running (RandomX warmup ~60-90s before hashrate shows on :31337)."
    exit 0
  fi
  sleep 1
done

echo "Note: xmr-stak-rx not visible yet after 8s — launchd should start it momentarily."
exit 0
