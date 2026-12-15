#!/usr/bin/env bash
set -euo pipefail

WORKFLOWS_DIR="${WORKFLOWS_DIR:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)}"
STATE_DIR="${STATE_DIR:-state}"
CLIENT="${CLIENT:?CLIENT is required}"
REASON="${REASON:-0}"
source "$WORKFLOWS_DIR/scripts/lib/common.sh"
[[ "$STATE_DIR" == /* ]] || STATE_DIR="$PWD/$STATE_DIR"
serial="$(jq -r --arg id "$CLIENT" \
  '.entries | to_entries[] | select(.value.client_id == $id and (.value.superseded // false) == false and (.value.revoked // false) == false) | .key' \
  "$STATE_DIR/deployment/register.json")"
if [[ -z "$serial" ]]; then
  log_error "no active certificate for client '$CLIENT'"
  exit 1
fi
echo "serial=$serial" >> "${GITHUB_OUTPUT:-/dev/null}"
"$WORKFLOWS_DIR/scripts/hsm-audit-drain.sh" revoke
siros-wrpac-tool revoke -d "$STATE_DIR/deployment" --reason "$REASON" "$serial"
"$WORKFLOWS_DIR/scripts/hsm-audit-drain.sh" end
