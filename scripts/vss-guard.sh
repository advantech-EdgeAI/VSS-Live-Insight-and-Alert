#!/usr/bin/env bash
# Memory / temperature guard for the VSS 3.3 offline stack on AGX Thor.
# Stops the LLM NIM when MemAvailable < 8 GB or the tj temperature reaches 100 C, and
# RT-VLM as well if tj stays >= 100 C (RT-VLM live captioning alone heated MIC-741 to 102 C).
# Runs until killed; started by vss-ctl.sh start. Log: ~/vss-setup/vss-guard.log (synced).
LLM=nemotron-3.5-lightning-30b-a3b
VLM=vss-rtvi-vlm
LOG=$HOME/vss-setup/vss-guard.log
tj() { for z in /sys/class/thermal/thermal_zone*; do [ "$(cat "$z/type")" = tj-thermal ] && echo $(( $(cat "$z/temp") / 1000 )); done; }
n=0
while true; do
  a=$(awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo); t=$(tj)
  n=$((n + 1)); [ $((n % 20)) -eq 0 ] && { echo "$(date +%F_%T) avail_mb=$a tj=${t}C" >> "$LOG"; sync "$LOG"; }
  if [ "$a" -lt 8192 ] || [ "${t:-0}" -ge 100 ]; then
    if docker ps -q --filter "name=^$LLM$" | grep -q .; then
      docker stop "$LLM" >/dev/null 2>&1
      echo "$(date +%F_%T) TRIPPED avail_mb=$a tj=${t}C -> docker stop $LLM" >> "$LOG"; sync "$LOG"
    elif [ "${t:-0}" -ge 100 ] && docker ps -q --filter "name=^$VLM$" | grep -q .; then
      docker stop "$VLM" >/dev/null 2>&1
      echo "$(date +%F_%T) TRIPPED tj=${t}C (LLM already stopped) -> docker stop $VLM" >> "$LOG"; sync "$LOG"
    fi
  fi
  sleep 3
done
