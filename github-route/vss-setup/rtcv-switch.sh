#!/bin/bash
# Usage: rtcv-switch.sh <new_sensor_id> <new_name>
# RT-CV has NUM_SENSORS=1: remove whatever stream it holds, then add the VIOS live stream of the given sensor.
set -euo pipefail
NEW_ID=$1 NEW_NAME=$2
api() { docker exec vss-rtvi-cv curl -s -m 20 -X POST "localhost:9010/api/v1/stream/$1" -H "Content-Type: application/json" -d "$2" | tr -d "\n\t"; echo; }
docker exec vss-rtvi-cv curl -s localhost:9010/api/v1/stream/get-stream-info \
 | python3 -c 'import sys,json; [print(s["camera_id"], s["camera_name"]) for s in json.load(sys.stdin)["stream-info"]["stream-info"]]' \
 | while read -r id name; do
     url=$(curl -s "localhost:30000/vst/api/v1/sensor/$id/streams" | python3 -c 'import sys,json; print(json.load(sys.stdin)[0]["url"])')
     echo "remove $name"; api remove "{\"key\":\"sensor\",\"value\":{\"camera_id\":\"$id\",\"camera_name\":\"$name\",\"camera_url\":\"$url\",\"change\":\"camera_remove\"}}"
   done
URL=$(curl -s "localhost:30000/vst/api/v1/sensor/$NEW_ID/streams" | python3 -c 'import sys,json; print(json.load(sys.stdin)[0]["url"])')
echo "add $NEW_NAME $URL"
api add "{\"key\":\"sensor\",\"value\":{\"camera_id\":\"$NEW_ID\",\"camera_name\":\"$NEW_NAME\",\"camera_url\":\"$URL\",\"change\":\"camera_add\",\"metadata\":{\"resolution\":\"1920 x1080\",\"codec\":\"h264\",\"framerate\":30}}}"
echo "- $(date -Is) RT-CV switched to $NEW_NAME ($NEW_ID) via rtcv-switch.sh" >> ~/vss-setup/CHANGELOG.md
