#!/usr/bin/env bash
set -euo pipefail

PLAN_FILE="${PLAN_FILE:-plan.txt}"
COMMENT_FILE="${COMMENT_FILE:-comment.md}"
{
  echo "### Registration plan"
  echo
  if [[ -s "$PLAN_FILE" ]]; then
    echo '```'; cat "$PLAN_FILE"; echo '```'
  else
    echo "Plan failed; see the *plan* check for the error."
  fi
  echo
  echo "_siros-wrpac-tool $TOOL_VERSION · dry run against \`$STATE_REPO\` · nothing was signed._"
} > "$COMMENT_FILE"
