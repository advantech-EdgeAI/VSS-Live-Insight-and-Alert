#!/usr/bin/env bash
# Start / stop / check the VSS 3.3 offline stack (LVS profile + Alert Bridge + Live Insight).
#   ~/vss-setup/vss-ctl.sh start    start everything in order (also the boot command)
#   ~/vss-setup/vss-ctl.sh status   readiness of every service, temperature, memory
#   ~/vss-setup/vss-ctl.sh stop     stop everything (containers removed; volumes, models, data kept)
#
# Order matters: RT-VLM must start after Kafka (its Kafka producer gives up for good
# otherwise), and Live Insight is restarted once Kafka is up (its consumer stalls if it
# started first). Docker restarts other containers itself at boot. Kafka has no restart
# policy: after a Docker restart it stays down while RT-VLM (if running) keeps failing, so
# start checks Kafka first and restarts RT-VLM / Alert Bridge if they lost it.
set -uo pipefail
VSS=$HOME/video-search-and-summarization
R=$VSS/_builds/lvs-insight-offline/resolved.yml
LI=$HOME/vss-live-insight-and-alert
LI_DC=(docker compose --project-directory "$LI" -f "$LI/compose.yml" --env-file "$LI/.env")
IP=$(sed -n 's/^HOST_IP=//p' "$VSS/_builds/lvs-insight-offline/override.env")

tj() { for z in /sys/class/thermal/thermal_zone*; do [ "$(cat "$z/type")" = tj-thermal ] && echo $(( $(cat "$z/temp") / 1000 )); done; }
code() { curl -s -o /dev/null -m 5 -w '%{http_code}' "$1"; }
kafka_ok() { [ "$(docker inspect -f '{{.State.Health.Status}}' kafka 2>/dev/null)" = healthy ]; }
vlm_lost_kafka() {  # RT-VLM logged NoBrokersAvailable since it last started
  local since; since=$(docker inspect -f '{{.State.StartedAt}}' vss-rtvi-vlm 2>/dev/null) || return 1
  # grep -c reads to the end: grep -q would SIGPIPE docker logs and fail under pipefail
  [ "$(docker logs --since "$since" vss-rtvi-vlm 2>&1 | grep -c NoBrokersAvailable)" -gt 0 ]
}
probes() {
  echo "Kafka     $(kafka_ok && echo healthy || echo DOWN)$(vlm_lost_kafka && echo '   !! RT-VLM lost Kafka: run vss-ctl.sh start')"
  echo "VSS UI    http://$IP:7777/              $(code http://localhost:7777/)"
  echo "agent     :8000/health                  $(code http://localhost:8000/health)"
  echo "LLM       :30081/v1/health/ready        $(code http://localhost:30081/v1/health/ready)"
  echo "RT-VLM    :8018/v1/health/ready         $(code http://localhost:8018/v1/health/ready)"
  echo "LVS       :38111/v1/ready               $(code http://localhost:38111/v1/ready)"
  echo "VST       :30888/vst/                   $(code http://localhost:30888/vst/)"
  echo "alert-br  :9080/health                  $(code http://localhost:9080/health)"
  echo "translate :8090/health/ready            $(code http://localhost:8090/health/ready)"
  echo "Insight   http://$IP:8088/              $(code http://localhost:8088/health/ready)"
}

case "${1:-}" in
  status)
    echo "tj=$(tj)C   $(free -g | awk '/Mem/{print "mem used "$3"/"$2" GB"}')"; probes ;;
  stop)
    "${LI_DC[@]}" down; docker compose -f "$R" down --remove-orphans ;;
  start)
    for _ in $(seq 1 60); do docker info >/dev/null 2>&1 && break; sleep 2; done
    t=$(tj); [ "${t:-0}" -ge 85 ] && { echo "tj=${t}C is too hot to start. Aborting."; exit 1; }
    echo "== starting VSS (guard: stop the LLM if MemAvailable < 8 GB or tj >= 100 C)"
    pgrep -f "vss-setup/vss-guard.sh" >/dev/null || \
      (setsid nohup bash "$HOME/vss-setup/vss-guard.sh" >/dev/null 2>&1 < /dev/null &)
    docker compose -f "$R" up -d --pull never < /dev/null 2>&1 | grep -E "Error|error" | tail -20
    # compose up starts a stopped Kafka but leaves a running RT-VLM alone, even if that
    # RT-VLM came up without Kafka. Wait for Kafka, then restart whatever lost it.
    for _ in $(seq 1 60); do kafka_ok && break; sleep 5; done
    kafka_ok || echo "!! Kafka not healthy after 5 min: docker logs kafka"
    if kafka_ok && vlm_lost_kafka; then
      echo "== RT-VLM started before Kafka: restarting RT-VLM and Alert Bridge"
      docker restart vss-rtvi-vlm vss-alert-bridge >/dev/null
    fi
    echo "== waiting for readiness (LLM first start can take ~15 min)"
    ok=0
    for _ in $(seq 1 180); do
      ok=1; for u in http://localhost:7777/ http://localhost:8000/health http://localhost:30081/v1/health/ready http://localhost:8018/v1/health/ready; do
        [ "$(code "$u")" = 200 ] || ok=0; done
      [ $ok = 1 ] && break; sleep 10
    done
    echo "== starting Live Insight + translation (after Kafka)"
    mkdir -p "$LI/data/videos" "$LI/data/clips" "$LI/data/rtsp"
    "${LI_DC[@]}" up -d --no-build < /dev/null 2>&1 | grep -E "Error|error" | tail -10
    docker restart vss-live-insight >/dev/null
    for _ in $(seq 1 90); do [ "$(code http://localhost:8088/health/ready)" = 200 ] && break; sleep 10; done
    probes
    [ $ok = 1 ] && echo "== READY: VSS UI http://$IP:7777/   Live Insight http://$IP:8088/" || { echo "!! not ready after 30 min"; exit 1; } ;;
  *) sed -n '2,5p' "$0"; exit 2 ;;
esac
