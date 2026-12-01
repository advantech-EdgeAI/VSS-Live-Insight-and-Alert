#!/bin/bash
# Ingest a video file for VSS search via the agent backend (vss-search-archive 3-step flow).
# Usage: ~/vss-setup/search-ingest.sh <file.mp4> [host]
set -euo pipefail
FILE_PATH="$1"; HOST_IP="${2:-localhost}"; FILENAME="$(basename "$FILE_PATH")"
UPLOAD_URL=$(curl -s -X POST "http://${HOST_IP}:8000/api/v1/videos" -H "Content-Type: application/json" \
  -d "{\"filename\":\"${FILENAME}\"}" | jq -r .url)
echo "upload_url=${UPLOAD_URL}"
IDENTIFIER=$(cat /proc/sys/kernel/random/uuid)
UPLOAD_RESPONSE=$(curl -s -X POST "${UPLOAD_URL}" \
  -H "nvstreamer-chunk-number: 1" -H "nvstreamer-total-chunks: 1" -H "nvstreamer-is-last-chunk: true" \
  -H "nvstreamer-identifier: ${IDENTIFIER}" -H "nvstreamer-file-name: ${FILENAME}" \
  -F "mediaFile=@${FILE_PATH};filename=${FILENAME}" -F "filename=${FILENAME}" \
  -F 'metadata={"timestamp":"2025-01-01T00:00:00"}')
echo "upload_response=${UPLOAD_RESPONSE}"
SENSOR=$(printf '%s' "${UPLOAD_RESPONSE}" | jq -r .sensorId)
[ -z "${SENSOR}" ] || [ "${SENSOR}" = "null" ] && { echo "Upload failed"; exit 1; }
time (printf '%s' "${UPLOAD_RESPONSE}" | jq --arg filename "${FILENAME}" '. + {filename: $filename}' \
  | curl -s -X POST "http://${HOST_IP}:8000/api/v1/videos/${SENSOR}/complete" -H "Content-Type: application/json" -d @- | jq .)
