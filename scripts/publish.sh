#!/usr/bin/env bash
set -euo pipefail

WORKFLOWS_DIR="${WORKFLOWS_DIR:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)}"
STATE_DIR="${STATE_DIR:-state}"
[[ "$STATE_DIR" == /* ]] || STATE_DIR="$PWD/$STATE_DIR"
"$WORKFLOWS_DIR/scripts/hsm-audit-drain.sh" publish
siros-wrpac-tool publish -d "$STATE_DIR/deployment"
"$WORKFLOWS_DIR/scripts/hsm-audit-drain.sh" end
