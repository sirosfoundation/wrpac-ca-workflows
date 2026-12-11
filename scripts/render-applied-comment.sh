#!/usr/bin/env bash
set -euo pipefail

STATE_DIR="${STATE_DIR:-state}"
PLAN_FILE="${PLAN_FILE:-plan.txt}"
COMMENT_FILE="${COMMENT_FILE:-comment.md}"
WORKFLOWS_DIR="${WORKFLOWS_DIR:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)}"
[[ "$STATE_DIR" == /* ]] || STATE_DIR="$PWD/$STATE_DIR"
state_url="https://github.com/$STATE_REPO"
base_url="$(jq -r '.base_url' "$STATE_DIR/deployment/register.json")"
{
  echo "### Applied"
  echo
  echo '```'; cat "$PLAN_FILE"; echo '```'
  echo
  echo "State commit: ${state_url}/commit/${STATE_COMMIT_SHA}"
  echo
  echo "Issued material, per client:"
  tail -n +2 "$PLAN_FILE" | awk '$1=="issue" || $1=="reissue" {print $2}' | while read -r id; do
    echo "- \`${id}\`: ${state_url}/tree/${STATE_COMMIT_SHA}/clients/${id}, served at ${base_url}/clients/${id}/ (\`wrpac.pem\`, \`wrprc.jwt\`, and \`verifier_info.json\` for a party that requests credentials)"
  done
  echo
  echo "_Published to the registrar's CRL, status list, register, LoTE and TSL by the state repository's Pages deploy._"
} > "$COMMENT_FILE"
