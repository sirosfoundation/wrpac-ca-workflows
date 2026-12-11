#!/usr/bin/env bash
set -euo pipefail

WORKFLOWS_DIR="${WORKFLOWS_DIR:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)}"
STATE_DIR="${STATE_DIR:-state}"
COUNTRY="${COUNTRY:-SE}"
CRL_VALIDITY="${CRL_VALIDITY:-168h}"
STATUS_LIST_VALIDITY="${STATUS_LIST_VALIDITY:-168h}"
PKCS11_MODULE="${PKCS11_MODULE:-/usr/lib/x86_64-linux-gnu/pkcs11/yubihsm_pkcs11.so}"
PKCS11_TOKEN="${PKCS11_TOKEN:-YubiHSM}"
CA_KEY_LABEL="${CA_KEY_LABEL:-wrpac-ca}"
REGISTRAR_KEY_LABEL="${REGISTRAR_KEY_LABEL:-wrpac-registrar}"
source "$WORKFLOWS_DIR/scripts/lib/common.sh"
[[ "$STATE_DIR" == /* ]] || STATE_DIR="$PWD/$STATE_DIR"
if [[ -f "$STATE_DIR/deployment/register.json" ]]; then
  log_error "${STATE_REPO:-state repository} is already initialised; refusing to replace its CA"
  exit 1
fi

"$WORKFLOWS_DIR/scripts/hsm-audit-drain.sh" init
siros-wrpac-tool init -d "$STATE_DIR/deployment" \
  --base-url "$BASE_URL" \
  --ca-name "$CA_NAME" --registrar-name "$REGISTRAR_NAME" \
  --organization "$ORGANIZATION" --country "$COUNTRY" \
  --crl-validity "$CRL_VALIDITY" --status-list-validity "$STATUS_LIST_VALIDITY" \
  --pkcs11-module "$PKCS11_MODULE" --pkcs11-token "$PKCS11_TOKEN" \
  --ca-key-label "$CA_KEY_LABEL" --registrar-key-label "$REGISTRAR_KEY_LABEL"

if ls "$STATE_DIR"/deployment/*.key >/dev/null 2>&1; then
  log_error "a private key file was written to the deployment; aborting before commit"
  exit 1
fi
"$WORKFLOWS_DIR/scripts/hsm-audit-drain.sh" end
