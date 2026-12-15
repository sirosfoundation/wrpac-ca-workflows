#!/usr/bin/env bash
set -euo pipefail

WORKFLOWS_DIR="${WORKFLOWS_DIR:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)}"
source "$WORKFLOWS_DIR/scripts/lib/common.sh"

[[ -n "${HEARTBEAT_URL:-}" ]] || exit 0
if [[ "$HEARTBEAT_URL" =~ [[:cntrl:]] ]]; then
  log_warn "heartbeat ping failed: HEARTBEAT_URL contains control characters"
  exit 0
fi

escaped_url="${HEARTBEAT_URL//\\/\\\\}"
escaped_url="${escaped_url//\"/\\\"}"
if ! printf 'url = "%s"\n' "$escaped_url" | curl -fsS --max-time 10 --config - >/dev/null 2>&1; then
  log_warn "heartbeat ping failed"
fi
