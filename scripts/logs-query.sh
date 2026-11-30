#!/usr/bin/env bash
# Run a CloudWatch Logs Insights query and print a readable table.
#   logs-query.sh <since: 1h|24h|7d> "<log group> [<log group>...]" '<query>'
set -euo pipefail

since="${1:-24h}"
read -r -a groups <<<"${2:?log groups}"
query="${3:?query}"

num="${since%[hdm]}"
case "$since" in
  *h) secs=$((num * 3600)) ;;
  *d) secs=$((num * 86400)) ;;
  *m) secs=$((num * 60)) ;;
  *) echo "since must look like 30m, 24h or 7d" >&2; exit 2 ;;
esac
end=$(date +%s)
start=$((end - secs))

id=$(aws logs start-query --log-group-names "${groups[@]}" \
  --start-time "$start" --end-time "$end" --query-string "$query" --output text --query queryId)

for _ in $(seq 1 60); do
  status=$(aws logs get-query-results --query-id "$id" --output text --query status)
  [[ "$status" == "Complete" || "$status" == "Failed" || "$status" == "Cancelled" ]] && break
  sleep 1
done
if [[ "$status" != "Complete" ]]; then
  echo "query $status" >&2
  exit 1
fi

aws logs get-query-results --query-id "$id" --output json |
  python3 -c '
import json, sys
rows = json.load(sys.stdin)["results"]
if not rows:
    print("(nothing in this time range)")
    sys.exit()
rows = [{f["field"]: f["value"] for f in r if not f["field"].startswith("@ptr")} for r in rows]
cols = [c for c in rows[0].keys()]
for r in rows:
    for c in r:
        if c not in cols:
            cols.append(c)
w = {c: min(40, max(len(c), *(len(r.get(c, "")) for r in rows))) for c in cols}
print("  ".join(c.ljust(w[c]) for c in cols))
print("  ".join("-" * w[c] for c in cols))
for r in rows:
    print("  ".join(r.get(c, "")[: w[c]].ljust(w[c]) for c in cols))
'
