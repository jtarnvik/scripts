#!/bin/bash
# =============================================================================
# export-dashboard.sh <draft-uid> <uid>
#
# Exports a dashboard drafted in Grafana's Drafts folder to the file Grafana
# provisions it from: grafana/dashboards/json/<uid>.json (decision 1 of
# observability-plan.md). Run on the dev machine; it only reads from Grafana.
#
#   ./export-dashboard.sh draft-health health
#
# It takes the dashboard as saved (/api/dashboards/uid/<draft-uid>), then:
#   - sets uid to <uid>, the real one; the draft keeps "draft-" so Grafana
#     never confuses it with the provisioned copy
#   - sets id to null and drops version (Grafana's own row id and save counter)
#   - writes it with sorted keys and two-space indent, so a diff shows only
#     what was changed
#
# The folder is not in the JSON: providers.yaml puts every file in
# 'Overlord & co'. Afterwards: review the diff, commit, push, git pull on the
# Mini, and delete the draft (the MCP cannot):
#   curl -X DELETE -H "Authorization: Bearer $(cat ~/.config/mcp-grafana/editor-token)" \
#     http://192.168.1.204:9300/api/dashboards/uid/<draft-uid>
# =============================================================================

set -euo pipefail

GRAFANA_URL="http://192.168.1.204:9300"
TOKEN_FILE="$HOME/.config/mcp-grafana/editor-token"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
TARGET_DIR="$SCRIPT_DIR/grafana/dashboards/json"

if [ $# -ne 2 ]; then
  echo "Usage: $0 <draft-uid> <uid>     e.g. $0 draft-health health" >&2
  exit 1
fi
DRAFT_UID="$1"
FINAL_UID="$2"

if [[ "$DRAFT_UID" != draft-* ]]; then
  echo "ERROR: the draft's uid must start with 'draft-' (decision 1): $DRAFT_UID" >&2
  exit 1
fi
if [[ "$FINAL_UID" == draft-* ]]; then
  echo "ERROR: the real uid must not start with 'draft-': $FINAL_UID" >&2
  exit 1
fi

TARGET="$TARGET_DIR/$FINAL_UID.json"
RESPONSE="$(mktemp)"
trap 'rm -f "$RESPONSE"' EXIT

HTTP_CODE="$(curl -s -o "$RESPONSE" -w "%{http_code}" \
  -H "Authorization: Bearer $(cat "$TOKEN_FILE")" \
  "$GRAFANA_URL/api/dashboards/uid/$DRAFT_UID")"
if [ "$HTTP_CODE" != "200" ]; then
  echo "ERROR: Grafana answered HTTP $HTTP_CODE for $DRAFT_UID:" >&2
  cat "$RESPONSE" >&2
  echo >&2
  exit 1
fi

/usr/bin/python3 -I - "$RESPONSE" "$TARGET" "$FINAL_UID" <<'EOF'
import json
import sys

response_file, target_file, final_uid = sys.argv[1:4]
with open(response_file, encoding="utf-8") as file:
    dashboard = json.load(file)["dashboard"]

dashboard["uid"] = final_uid
dashboard["id"] = None
dashboard.pop("version", None)

with open(target_file, "w", encoding="utf-8") as file:
    json.dump(dashboard, file, indent=2, sort_keys=True, ensure_ascii=False)
    file.write("\n")
EOF

echo "Exported $DRAFT_UID -> ${TARGET#"$SCRIPT_DIR"/}"
