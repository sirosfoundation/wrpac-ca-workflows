#!/usr/bin/env bash
set -euo pipefail

WORKFLOWS_DIR="${WORKFLOWS_DIR:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)}"
STATE_DIR="${STATE_DIR:-state}"
REGISTRY_DIR="${REGISTRY_DIR:-.}"
PLAN_FILE="${PLAN_FILE:-plan.txt}"
INPUT_CHANGED_FILE="${CHANGED_FILE:-}"
CHANGED_FILE="${INPUT_CHANGED_FILE:-changed.txt}"
source "$WORKFLOWS_DIR/scripts/lib/common.sh"
[[ "$STATE_DIR" == /* ]] || STATE_DIR="$PWD/$STATE_DIR"
REGISTRY_DIR="$(cd -- "$REGISTRY_DIR" && pwd -P)"

if [[ ${CHANGED_FILES+x} ]]; then
  printf '%s\n' "$CHANGED_FILES" > "$CHANGED_FILE"
elif [[ -n "$INPUT_CHANGED_FILE" && -f "$INPUT_CHANGED_FILE" ]]; then
  :
else
  : > "$CHANGED_FILE"
fi
specs_changed=false
grep -Eq '^(clients/[^/]+\.(ya?ml|csr)|templates/[^/]+\.ya?ml)$' "$CHANGED_FILE" && specs_changed=true

if [[ ! -f "$STATE_DIR/deployment/register.json" ]]; then
  if [[ "$specs_changed" == true ]]; then
    log_error "${STATE_REPO:-state repository} has no deployment yet; run the bootstrap workflow before registering parties"
    exit 1
  fi
  echo "state not bootstrapped and no registration changes in this pull request; nothing to plan" | tee "$PLAN_FILE"
  exit 0
fi

(cd "$REGISTRY_DIR" && siros-wrpac-tool apply -d "$STATE_DIR/deployment" --from clients --dry-run) | tee "$PLAN_FILE"
"$WORKFLOWS_DIR/scripts/plan-guard.sh" "$PLAN_FILE" "$CHANGED_FILE"
