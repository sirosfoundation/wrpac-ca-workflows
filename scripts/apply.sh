#!/usr/bin/env bash
set -euo pipefail

WORKFLOWS_DIR="${WORKFLOWS_DIR:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)}"
STATE_DIR="${STATE_DIR:-state}"
REGISTRY_DIR="${REGISTRY_DIR:-.}"
source "$WORKFLOWS_DIR/scripts/lib/common.sh"
[[ "$STATE_DIR" == /* ]] || STATE_DIR="$PWD/$STATE_DIR"
REGISTRY_DIR="$(cd -- "$REGISTRY_DIR" && pwd -P)"
export WORKFLOWS_DIR STATE_DIR REGISTRY_DIR PLAN_FILE CHANGED_FILE BEFORE_SHA HEAD_SHA
if [[ ${CHANGED_FILES+x} ]]; then
  export CHANGED_FILES
fi

"$WORKFLOWS_DIR/scripts/apply-plan.sh"

mkdir -p "$STATE_DIR/deployment/issued"
"$WORKFLOWS_DIR/scripts/hsm-audit-drain.sh" apply
(cd "$REGISTRY_DIR" && siros-wrpac-tool apply -d "$STATE_DIR/deployment" --from clients --out "$STATE_DIR/clients")
"$WORKFLOWS_DIR/scripts/hsm-audit-drain.sh" end
