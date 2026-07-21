#!/bin/bash
# <xbar.title>XMR-Stak Toggle</xbar.title>
# <xbar.version>1.0</xbar.version>
# <xbar.author>USERNAME</xbar.author>
# <xbar.desc>Pause/resume xmr-stak-rx via the ~/.xmrstak_enabled flag; shows live hashrate.</xbar.desc>
# Filename's ".10s." = refresh every 10 seconds. SwiftBar runs plugins with a minimal PATH.
export PATH="/usr/local/bin:/usr/bin:/bin"

FLAG="$HOME/.xmrstak_enabled"
API="http://127.0.0.1:31337/api.json"
CHAIN="Monero"          # blockchain name shown in the menu items

if [ -e "$FLAG" ]; then
  raw=$(curl -fsS --max-time 2 "$API" | tr -d '[:cntrl:]' | jq -r '.hashrate.total[0] // 0' 2>/dev/null)
  if [ -z "$raw" ]; then hr="?"; else hr=$(awk -v h="$raw" 'BEGIN{printf "%.0f", h+0}'); fi
  echo "⛏ ${hr} H/s | color=lawngreen"
  echo "---"
  echo "${CHAIN} mining: ON"
  echo "Pause ${CHAIN} mining | shell=/Users/USERNAME/bin/xmr-stak-stop.sh terminal=false refresh=true"
else
  echo "⛏ paused | color=orange"
  echo "---"
  echo "${CHAIN} mining: PAUSED"
  echo "Resume ${CHAIN} mining | shell=/Users/USERNAME/bin/xmr-stak-start.sh terminal=false refresh=true"
fi
echo "---"
echo "Open SupportXMR | href=https://supportxmr.com"
echo "Refresh | refresh=true"
