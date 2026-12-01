#!/usr/bin/env bash
# Bring-up guard for MIC-741: stop the Lightning LLM NIM if MemAvailable < 8 GB or the
# tj temperature reaches 100 C (critical trip is 114 C; the box shut down twice on 2026-11-18).
# Usage: vss-guard.sh [minutes]   (default 40). Log: ~/vss-setup/vss-guard.log (synced per line).
LLM=nemotron-3.5-lightning-30b-a3b
LOG=$HOME/vss-setup/vss-guard.log
end=$((SECONDS + ${1:-40} * 60)); maxt=0; mina=999999
tj() { for z in /sys/class/thermal/thermal_zone*; do [ "$(cat $z/type)" = tj-thermal ] && echo $(( $(cat $z/temp) / 1000 )); done; }
while [ $SECONDS -lt $end ]; do
  a=$(awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo); t=$(tj)
  [ "$a" -lt "$mina" ] && mina=$a; [ "$t" -gt "$maxt" ] && maxt=$t
  echo "$(date +%T) avail_mb=$a tj=${t}C min_avail_mb=$mina max_tj=${maxt}C" >> "$LOG"; sync "$LOG"
  if [ "$a" -lt 8192 ] || [ "$t" -ge 100 ]; then
    docker stop "$LLM" >/dev/null 2>&1
    echo "$(date +%T) TRIPPED avail_mb=$a tj=${t}C -> docker stop $LLM" >> "$LOG"; sync "$LOG"
    echo "- $(date -Is) vss-guard TRIPPED (avail ${a} MB, tj ${t} C): stopped $LLM" >> "$HOME/vss-setup/CHANGELOG.md"
    exit 1
  fi
  sleep 3
done
