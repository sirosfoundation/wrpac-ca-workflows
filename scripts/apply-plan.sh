#!/usr/bin/env bash
set -euo pipefail

WORKFLOWS_DIR="${WORKFLOWS_DIR:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)}"
STATE_DIR="${STATE_DIR:-state}"
REGISTRY_DIR="${REGISTRY_DIR:-.}"
PLAN_FILE="${PLAN_FILE:-plan.txt}"
CHANGED_FILE="${CHANGED_FILE:-changed.txt}"
[[ "$STATE_DIR" == /* ]] || STATE_DIR="$PWD/$STATE_DIR"
REGISTRY_DIR="$(cd -- "$REGISTRY_DIR" && pwd -P)"

(cd "$REGISTRY_DIR" && siros-wrpac-tool apply -d "$STATE_DIR/deployment" --from clients --dry-run) | tee "$PLAN_FILE"
if [[ ${CHANGED_FILES+x} ]]; then
  printf '%s\n' "$CHANGED_FILES" > "$CHANGED_FILE"
else
  before="${BEFORE_SHA:-${GITHUB_EVENT_BEFORE:-}}"
  head_sha="${HEAD_SHA:-${GITHUB_SHA:-$(git -C "$REGISTRY_DIR" rev-parse HEAD)}}"
  if [[ -z "$before" || "$before" =~ ^0+$ ]] || ! git -C "$REGISTRY_DIR" cat-file -e "$before" 2>/dev/null; then
    git -C "$REGISTRY_DIR" ls-files clients > "$CHANGED_FILE"
  else
    git -C "$REGISTRY_DIR" diff --name-only "$before" "$head_sha" > "$CHANGED_FILE"
  fi
fi
"$WORKFLOWS_DIR/scripts/plan-guard.sh" "$PLAN_FILE" "$CHANGED_FILE"
