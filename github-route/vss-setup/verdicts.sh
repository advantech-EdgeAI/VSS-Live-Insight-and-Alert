#!/bin/bash
# Usage: verdicts.sh <sensor_name> [since_iso]  -> incidents (CV) and VLM verdicts for that sensor
NAME=$1 SINCE=${2:-now-1h}
q() { curl -s "localhost:9200/$1/_search?size=50&sort=timestamp:desc" -H 'Content-Type: application/json' \
  -d "{\"query\":{\"bool\":{\"filter\":[{\"term\":{\"sensorId.keyword\":\"$NAME\"}},{\"range\":{\"timestamp\":{\"gte\":\"$SINCE\"}}}]}}}"; }
echo "CV incidents (mdx-incidents*):"; q 'mdx-incidents*' | python3 -c 'import sys,json; h=json.load(sys.stdin).get("hits",{}); print("  total", h.get("total",{}).get("value"))'
echo "VLM verdicts (mdx-vlm-incidents*):"; q 'mdx-vlm-incidents*' | python3 -c '
import sys,json,collections
h=json.load(sys.stdin).get("hits",{}).get("hits",[]); c=collections.Counter()
for x in h:
  s=x["_source"]; i=s.get("info") or {}; c[i.get("verdict")]+=1
for x in h[:5]:
  s=x["_source"]; i=s.get("info") or {}
  print("  ", s.get("timestamp"), s.get("category"), i.get("verdict"), "|", (i.get("reasoning") or "")[:150])
print("  counts:", dict(c))'
