#!/usr/bin/env bash
# One-command start for VSS 3.3 on MIC-741 (AGX Thor), Lightning LLM + Cosmos3 NVFP4 VLM.
#   ~/vss-setup/vss-up.sh base     report + chat with the agent           (_builds/base-thor)
#   ~/vss-setup/vss-up.sh alerts   alerts profile, real-time mode 2d_vlm  (_builds/alerts-rt-thor)
#   ~/vss-setup/vss-up.sh insight  LVS profile + Alert Bridge + Live Insight app (_builds/lvs-insight-thor,
#                                  same composition as the 3.2.1 offline bundle; app on :8088)
#   ~/vss-setup/vss-up.sh lvs      long video summarization               (_builds/lvs-thor)
#   ~/vss-setup/vss-up.sh status   what is running + readiness
#   ~/vss-setup/vss-up.sh stop     stop the stack (containers removed, volumes/models/data kept)
# Also the command to run after a reboot (restarts kafka/phoenix, which do not auto-restart).
# Never deletes volumes or data. Not dev-profile.sh: its "up" first runs down -v + rm -rf data-dir.
set -uo pipefail
REPO=$HOME/video-search-and-summarization; S=$HOME/vss-setup
IP=$(sed -n 's/^HOST_IP=//p' "$REPO/_builds/base-thor/override.env")
case "${1:-}" in
  base) B=base-thor ;; alerts) B=alerts-rt-thor ;; insight) B=lvs-insight-thor ;; lvs) B=lvs-thor ;;
  status|stop) B= ;; *) sed -n '2,12p' "$0"; exit 2 ;;
esac
tj() { for z in /sys/class/thermal/thermal_zone*; do [ "$(cat $z/type)" = tj-thermal ] && echo $(( $(cat $z/temp) / 1000 )); done; }
code() { curl -s -o /dev/null -m 5 -w '%{http_code}' "$1"; }
current() { docker ps -a --filter label=com.docker.compose.project=vss --format '{{.Label "com.docker.compose.project.config_files"}}' | sort -u | sed -n 's|.*/_builds/\([^/]*\)/resolved.yml|\1|p' | head -1; }
probes() {
  local b=$1
  echo "UI        http://$IP:7777/        $(code http://localhost:7777/)"
  echo "agent     :8000/health            $(code http://localhost:8000/health)"
  echo "LLM       :30081/v1/health/ready  $(code http://localhost:30081/v1/health/ready)"
  echo "RT-VLM    :8018/v1/health/ready   $(code http://localhost:8018/v1/health/ready)"
  echo "VST       :30888/vst/             $(code http://localhost:30888/vst/)"
  case "$b" in alerts-rt-thor|insight-thor|lvs-insight-thor)
    echo "alert-br  :9080/health             $(code http://localhost:9080/health)" ;; esac
  case "$b" in alerts-rt-thor|insight-thor)
    echo "va-api    :8081/livez              $(code http://localhost:8081/livez)" ;; esac
  case "$b" in lvs-thor|lvs-insight-thor)
    echo "LVS       :38111/v1/ready          $(code http://localhost:38111/v1/ready)" ;; esac
  case "$b" in insight-thor|lvs-insight-thor)
    echo "translate :8090/health/ready       $(code http://localhost:8090/health/ready)"
    echo "Insight   http://$IP:8088/        $(code http://localhost:8088/health/ready)" ;; esac
}
if [ "${1}" = status ]; then
  c=$(current); echo "running build: ${c:-none}   tj=$(tj)C   $(free -g | awk '/Mem/{print "mem used "$3"/"$2" GB"}')"
  [ -n "$c" ] && probes "$c"; exit 0
fi
LI=$HOME/vss-live-insight-and-alert
LI_DC=(docker compose --project-directory "$LI" -f "$LI/compose.yml" --env-file "$LI/.env")
if [ "${1}" = stop ]; then "${LI_DC[@]}" down 2>/dev/null; docker compose -p vss down --remove-orphans; echo "- $(date -Is) vss-up stop" >> "$S/CHANGELOG.md"; exit 0; fi

R="$REPO/_builds/$B/resolved.yml"; [ -f "$R" ] || { echo "missing $R (run ~/vss-setup/resolve-build.sh $B)"; exit 1; }
t=$(tj); [ "$t" -ge 85 ] && { echo "tj=${t}C is too hot to start (fan on full? airflow?). Aborting."; exit 1; }
c=$(current)
case "$B" in insight-thor|lvs-insight-thor) WANT_LI=1 ;; *) WANT_LI=0 ;; esac
if [ $WANT_LI = 0 ] && docker ps -q --filter name=^vss-live-insight$ | grep -q .; then
  echo "== stopping Live Insight (only runs with: vss-up.sh insight)"; "${LI_DC[@]}" down
fi
if [ -n "$c" ] && [ "$c" != "$B" ]; then
  echo "== switching $c -> $B: docker compose -p vss down (volumes, models and data are kept)"
  docker compose -p vss down --remove-orphans
fi
echo "- $(date -Is) vss-up $1 (build $B, from ${c:-none}, tj ${t}C)" >> "$S/CHANGELOG.md"
pkill -f vss-guard.sh 2>/dev/null; setsid nohup bash "$S/vss-guard.sh" 40 >/dev/null 2>&1 < /dev/null &
echo "== starting $B (guard: stop LLM if MemAvailable < 8 GB or tj >= 100 C, log $S/vss-guard.log)"
docker compose -f "$R" up -d --pull missing --build < /dev/null 2>&1 | grep -vE "level=warning" | grep -E "Error|error|Started|Created|Healthy|Built" | tail -40
echo "== waiting for readiness (first start of the LLM can take ~15 min)"
for i in $(seq 1 180); do
  ok=1; for u in http://localhost:7777/ http://localhost:8000/health http://localhost:30081/v1/health/ready http://localhost:8018/v1/health/ready; do [ "$(code $u)" = 200 ] || ok=0; done
  [ $ok = 1 ] && break
  grep -q TRIPPED "$S/vss-guard.log" 2>/dev/null && tail -1 "$S/vss-guard.log" | grep -q TRIPPED && { echo "!! guard tripped: $(tail -1 $S/vss-guard.log)"; exit 1; }
  sleep 10
done
[ $ok = 1 ] || { probes "$B"; echo "!! not ready after 30 min"; exit 1; }
if [ $WANT_LI = 1 ]; then
  echo "== starting Live Insight + translation (project vss-live-insight), after Kafka"
  mkdir -p "$LI/data/videos" "$LI/data/clips" "$LI/data/rtsp"
  "${LI_DC[@]}" up -d < /dev/null 2>&1 | grep -E "Error|error|Started|Healthy|Built" | tail -10
  # At boot Docker restarts the app before Kafka is up and its Kafka consumer stalls; restart it now.
  docker restart vss-live-insight >/dev/null
  for i in $(seq 1 90); do [ "$(code http://localhost:8088/health/ready)" = 200 ] && break; sleep 10; done
fi
probes "$B"
echo "== READY: VSS UI http://$IP:7777/"
[ $WANT_LI = 1 ] && echo "== READY: Live Insight http://$IP:8088/"
exit 0
