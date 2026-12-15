#!/usr/bin/env bash
set -euo pipefail

WORKFLOWS_DIR="${WORKFLOWS_DIR:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)}"
ISSUE_BODY_FILE="${ISSUE_BODY_FILE:-revoke-issue.md}"
cat > "$ISSUE_BODY_FILE" <<EOF
\`$CLIENT_ID\` (serial \`$CLIENT_SERIAL\`) was revoked out of band by @$GITHUB_ACTOR with reason $REVOKE_REASON. The CRL and status list are republished: https://github.com/$STATE_REPO/commit/$STATE_COMMIT_SHA

The spec still says the client is active. Open a pull request setting

\`\`\`yaml
revoked: true
revocation_reason: $REVOKE_REASON
\`\`\`

in \`clients/$CLIENT_ID.yaml\`. Until that merges, the apply workflow refuses to re-register this client unless its spec is edited deliberately.
EOF
