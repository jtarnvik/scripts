#!/bin/bash
# =============================================================================
# export-alert-rules.sh <draft-group> <group>
#
# Exports an alert rule group drafted in Grafana's Drafts folder to the file
# Grafana provisions it from: grafana/alerting/rules-<group>.yaml, with the
# rules in the folder 'Overlord & co' (decision 1 of observability-plan.md,
# as for dashboards). Run on the dev machine; it only reads from Grafana.
#
#   ./export-alert-rules.sh draft-heartbeats heartbeats
#
# It takes Grafana's own export of the group (provisioning YAML), then:
#   - renames the group to <group>, and every rule uid draft-<x> to <x>, so the
#     drafts and the provisioned rules never share a uid
#   - sets the folder, which Grafana's export leaves empty
#   - adds a header saying where the file comes from
#
# Afterwards: review the diff, commit, push, git pull on the Mini, then
# `docker compose restart grafana` in the base folder (alerting files are read
# only at startup), and delete the drafts, one rule at a time:
#   curl -X DELETE -H "Authorization: Bearer $(cat ~/.config/mcp-grafana/editor-token)" \
#     -H "X-Disable-Provenance: true" \
#     http://192.168.1.204:9300/api/v1/provisioning/alert-rules/<draft-uid>
# =============================================================================

set -euo pipefail

GRAFANA_URL="http://192.168.1.204:9300"
TOKEN_FILE="$HOME/.config/mcp-grafana/editor-token"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
TARGET_DIR="$SCRIPT_DIR/grafana/alerting"
FOLDER_TITLE="Overlord & co"

if [ $# -ne 2 ]; then
  echo "Usage: $0 <draft-group> <group>     e.g. $0 draft-heartbeats heartbeats" >&2
  exit 1
fi
DRAFT_GROUP="$1"
FINAL_GROUP="$2"

if [[ "$DRAFT_GROUP" != draft-* ]]; then
  echo "ERROR: the draft group's name must start with 'draft-' (decision 1): $DRAFT_GROUP" >&2
  exit 1
fi
if [[ "$FINAL_GROUP" == draft-* ]]; then
  echo "ERROR: the real group's name must not start with 'draft-': $FINAL_GROUP" >&2
  exit 1
fi

TARGET="$TARGET_DIR/rules-$FINAL_GROUP.yaml"
RESPONSE="$(mktemp)"
trap 'rm -f "$RESPONSE"' EXIT

HTTP_CODE="$(curl -s -o "$RESPONSE" -w "%{http_code}" \
  -H "Authorization: Bearer $(cat "$TOKEN_FILE")" \
  "$GRAFANA_URL/api/v1/provisioning/folder/drafts/rule-groups/$DRAFT_GROUP/export?format=yaml")"
if [ "$HTTP_CODE" != "200" ]; then
  echo "ERROR: Grafana answered HTTP $HTTP_CODE for $DRAFT_GROUP:" >&2
  cat "$RESPONSE" >&2
  echo >&2
  exit 1
fi

/usr/bin/python3 -I - "$RESPONSE" "$TARGET" "$DRAFT_GROUP" "$FINAL_GROUP" "$FOLDER_TITLE" <<'EOF'
import re
import sys

response_file, target_file, draft_group, final_group, folder_title = sys.argv[1:6]
with open(response_file, encoding="utf-8") as file:
    text = file.read()


def replace_exactly_once(pattern, replacement, text):
    new_text, count = re.subn(pattern, replacement, text, flags=re.MULTILINE)
    if count != 1:
        raise SystemExit(f"ERROR: expected one match for {pattern!r} in Grafana's export, found {count}")
    return new_text


text = replace_exactly_once(rf"^(\s*- orgId: 1\n\s*name: ){re.escape(draft_group)}$", rf"\g<1>{final_group}", text)
text = replace_exactly_once(r'^(\s*folder: )""$', rf"\g<1>'{folder_title}'", text)
text, rule_count = re.subn(r"^(\s*- uid: )draft-", r"\g<1>", text, flags=re.MULTILINE)
if rule_count == 0:
    raise SystemExit("ERROR: no rule uid starting with 'draft-' in Grafana's export")
if "draft-" in text:
    raise SystemExit("ERROR: 'draft-' is still in the export after the renames: check it by hand")

header = (
    f"# Alert rule group '{final_group}', exported from the draft group '{draft_group}' in Grafana's Drafts\n"
    "# folder by export-alert-rules.sh. Change the rules there and export again, rather than editing here.\n"
    "# Read only when Grafana starts: deploy with `docker compose restart grafana` in the base folder.\n"
)
with open(target_file, "w", encoding="utf-8") as file:
    file.write(header + text)
    if not text.endswith("\n"):
        file.write("\n")
print(f"{rule_count} rules")
EOF

echo "Exported $DRAFT_GROUP -> ${TARGET#"$SCRIPT_DIR"/}"
