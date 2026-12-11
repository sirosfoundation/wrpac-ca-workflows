#!/usr/bin/env bash
set -euo pipefail

WORKFLOWS_DIR="${WORKFLOWS_DIR:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)}"
WORKFLOWS_DIR="$(cd -- "$WORKFLOWS_DIR" && pwd -P)"

TEST_ROOT="$WORKFLOWS_DIR/.test-local-${BASHPID}"
if [[ -e "$TEST_ROOT" ]]; then
  echo "test directory already exists: $TEST_ROOT" >&2
  exit 1
fi
mkdir -p "$TEST_ROOT/tmp"
cleanup() {
  local status=$?
  case "$TEST_ROOT" in
    "$WORKFLOWS_DIR"/.test-local-*) rm -rf -- "$TEST_ROOT" ;;
    *) echo "refusing to remove unexpected test directory: $TEST_ROOT" >&2 ;;
  esac
  exit "$status"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

export TMPDIR="$TEST_ROOT/tmp"
export PATH="${DEST_DIR:-$HOME/.local/bin}:$PATH"

for cmd in make softhsm2-util pkcs11-tool siros-wrpac-tool tsl-tool openssl jq python3; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "required command '$cmd' is missing; install SoftHSM/OpenSC and run 'make install-tools' first" >&2
    exit 1
  fi
done

PKCS11_MODULE="${PKCS11_MODULE:-}"
if [[ -z "$PKCS11_MODULE" ]]; then
  for module in \
    /usr/lib/softhsm/libsofthsm2.so \
    /usr/lib/x86_64-linux-gnu/softhsm/libsofthsm2.so \
    /usr/lib64/softhsm/libsofthsm2.so; do
    if [[ -r "$module" ]]; then
      PKCS11_MODULE="$module"
      break
    fi
  done
fi
if [[ -z "$PKCS11_MODULE" || ! -r "$PKCS11_MODULE" ]]; then
  echo "SoftHSM PKCS#11 module not found; install softhsm2 or set PKCS11_MODULE to its library" >&2
  exit 1
fi

STATE_DIR="$TEST_ROOT/state"
REGISTRY_DIR="$TEST_ROOT/registry"
LISTS_DIR="$REGISTRY_DIR/trust-lists"
TOKEN_DIR="$TEST_ROOT/tokens"
TOKEN_LABEL="wrpac-local-test"
TEST_PIN="12345678"
PKCS11_CONF="$TEST_ROOT/no-yubihsm.conf"
export SOFTHSM2_CONF="$TEST_ROOT/softhsm2.conf"
export SIROS_WRPAC_PKCS11_PIN="$TEST_PIN"
export YUBIHSM_PIN="$TEST_PIN"
export YUBIHSM_PKCS11_CONF="$PKCS11_CONF"
mkdir -p "$TOKEN_DIR" "$STATE_DIR" "$REGISTRY_DIR/clients" "$LISTS_DIR"
cat > "$SOFTHSM2_CONF" <<EOF
directories.tokendir = $TOKEN_DIR
objectstore.backend = file
log.level = INFO
slots.removable = false
EOF

echo "== Initialize isolated SoftHSM2 token"
softhsm2-util --init-token --free --label "$TOKEN_LABEL" \
  --so-pin "$TEST_PIN" --pin "$TEST_PIN"
for object in \
  "0101:wrpac-ca" \
  "0102:wrpac-registrar" \
  "0103:wrpac-lists"; do
  id="${object%%:*}"
  label="${object#*:}"
  pkcs11-tool --module "$PKCS11_MODULE" --token-label "$TOKEN_LABEL" \
    --login --pin "$TEST_PIN" --keypairgen --key-type EC:prime256v1 \
    --id "$id" --label "$label"
done

COMMON_MAKE=(
  make -C "$WORKFLOWS_DIR"
  "WORKFLOWS_DIR=$WORKFLOWS_DIR"
  "STATE_DIR=$STATE_DIR"
  "REGISTRY_DIR=$REGISTRY_DIR"
  "LISTS_DIR=$LISTS_DIR"
)
echo "== Bootstrap test CA"
"${COMMON_MAKE[@]}" bootstrap \
  "BASE_URL=https://local.test" \
  "CA_NAME=Local Access CA" \
  "REGISTRAR_NAME=Local Registrar" \
  "ORGANIZATION=Local Test" \
  "COUNTRY=SE" \
  "CRL_VALIDITY=168h" \
  "STATUS_LIST_VALIDITY=168h" \
  "PKCS11_MODULE=$PKCS11_MODULE" \
  "PKCS11_TOKEN=$TOKEN_LABEL" \
  "CA_KEY_LABEL=wrpac-ca" \
  "REGISTRAR_KEY_LABEL=wrpac-registrar"
[[ -s "$STATE_DIR/deployment/ca.pem" && -s "$STATE_DIR/deployment/registrar.pem" ]]
if compgen -G "$STATE_DIR/deployment/*.key" >/dev/null; then
  echo "bootstrap wrote a private key into deployment state" >&2
  exit 1
fi

cp "$WORKFLOWS_DIR/templates/registry/examples/example-pid-provider.yaml" \
  "$REGISTRY_DIR/clients/local-pid.yaml"
cp "$WORKFLOWS_DIR/templates/registry/examples/example-pid-provider.csr" \
  "$REGISTRY_DIR/clients/example-pid-provider.csr"

echo "== Plan registration"
"${COMMON_MAKE[@]}" plan \
  "CHANGED_FILES=clients/local-pid.yaml" \
  "PLAN_FILE=$TEST_ROOT/plan.txt" \
  "CHANGED_FILE=$TEST_ROOT/changed.txt"
grep -Eq '^issue[[:space:]]+local-pid[[:space:]]' "$TEST_ROOT/plan.txt"

echo "== Apply registration"
"${COMMON_MAKE[@]}" apply \
  "CHANGED_FILES=clients/local-pid.yaml" \
  "PLAN_FILE=$TEST_ROOT/apply-plan.txt" \
  "CHANGED_FILE=$TEST_ROOT/apply-changed.txt"
[[ -s "$STATE_DIR/clients/local-pid/wrpac.pem" ]]
[[ -s "$STATE_DIR/clients/local-pid/wrprc.jwt" ]]
openssl x509 -in "$STATE_DIR/clients/local-pid/wrpac.pem" -noout >/dev/null
openssl verify -CAfile "$STATE_DIR/deployment/ca.pem" \
  "$STATE_DIR/clients/local-pid/wrpac.pem"
ISSUED_SERIAL="$(openssl x509 -in "$STATE_DIR/clients/local-pid/wrpac.pem" -noout -serial \
  | cut -d= -f2 | tr -d ':')"

echo "== Publish CRL and status list"
"${COMMON_MAKE[@]}" publish
[[ -s "$STATE_DIR/deployment/public/crl.der" ]]
[[ -s "$STATE_DIR/deployment/public/status-list.jwt" ]]

echo "== Revoke registration"
"${COMMON_MAKE[@]}" revoke CLIENT=local-pid REASON=4
jq -e '.entries | to_entries[] | select(.value.client_id == "local-pid" and .value.revoked == true)' \
  "$STATE_DIR/deployment/register.json" >/dev/null
CRL_SERIALS="$TEST_ROOT/crl-serials.txt"
openssl crl -inform DER -in "$STATE_DIR/deployment/public/crl.der" -noout -text \
  | sed -n 's/^[[:space:]]*Serial Number: //p' | tr -d ':' > "$CRL_SERIALS"
grep -Fqi "$ISSUED_SERIAL" "$CRL_SERIALS"
python3 - "$STATE_DIR/deployment/public/status-list.jwt" <<'PY'
import base64
import json
import sys
import zlib

with open(sys.argv[1], encoding="utf-8") as source:
    parts = source.read().strip().split(".")
if len(parts) != 3:
    raise SystemExit("status-list.jwt is not a compact JWT")
payload = parts[1]
payload += "=" * (-len(payload) % 4)
claims = json.loads(base64.urlsafe_b64decode(payload))
status_list = claims.get("status_list")
if not isinstance(status_list, dict) or status_list.get("bits") != 1:
    raise SystemExit("status-list JWT has no one-bit-per-entry status_list")
encoded = status_list.get("lst")
if not isinstance(encoded, str):
    raise SystemExit("status-list JWT has no encoded status-list bitstring")
encoded += "=" * (-len(encoded) % 4)
compressed = base64.urlsafe_b64decode(encoded)
try:
    bitstring = zlib.decompress(compressed)
except OSError as error:
    raise SystemExit(f"cannot decompress status-list bitstring: {error}")
if not bitstring or not bitstring[0] & 1:
    raise SystemExit("revoked client was not set at status-list index 0")
PY

echo "== Prepare signed trust-list fixture"
mkdir -p "$LISTS_DIR/access/entities/issuer"
cp "$STATE_DIR/deployment/ca.pem" "$LISTS_DIR/access/entities/issuer/ca.pem"
cat > "$LISTS_DIR/access/scheme.yaml" <<'YAML'
operatorNames:
  - language: en
    value: Local Test Operator
schemeName:
  - language: en
    value: Local Test WRPAC List
schemeType: "http://uri.etsi.org/19602/LoTEType/EUWRPACProvidersList"
territory: SE
sequenceNumber: 1
distributionPoints:
  - "https://local.test/trust-lists/local-wrpac.json"
YAML
cat > "$LISTS_DIR/access/entities/issuer/entity.yaml" <<'YAML'
names:
  - language: en
    value: Local Test Issuer
entityId: "https://local.test/"
status: "http://uri.etsi.org/TrstSvc/TrustedList/Svcstatus/granted"
address:
  postal:
    streetAddress: N/A
    locality: Test City
    countryName: SE
  electronic:
    - https://local.test/
informationURI:
  - language: en
    value: https://local.test/
services:
  - serviceNames:
      - language: en
        value: Test Service
    serviceType: "http://uri.etsi.org/TrstSvc/Svctype/CA/QC"
    status: "http://uri.etsi.org/TrstSvc/TrustedList/Svcstatus/granted"
YAML
tsl-tool -selfsign-cert \
  -pkcs11-uri "pkcs11:module=$PKCS11_MODULE;pin=$TEST_PIN;token=$TOKEN_LABEL" \
  -key-label wrpac-lists -key-id 0103 \
  -subject "Local Test Trust List Signer" -days 365 \
  -output "$LISTS_DIR/signer.pem"

echo "== Check and sign trust list"
"${COMMON_MAKE[@]}" check-trust-lists
"${COMMON_MAKE[@]}" trust-lists \
  "PKCS11_MODULE=$PKCS11_MODULE" \
  "TOKEN_LABEL=$TOKEN_LABEL" \
  "KEY_LABEL=wrpac-lists" \
  "KEY_ID=0103"
[[ -s "$STATE_DIR/trust-lists/local-wrpac.json" ]]
[[ -s "$STATE_DIR/trust-lists/local-wrpac.json.jws" ]]
[[ -s "$STATE_DIR/trust-lists/local-wrpac.xml" ]]
jq -e '.LoTE.ListAndSchemeInformation.LoTESequenceNumber == 2' \
  "$STATE_DIR/trust-lists/local-wrpac.json" >/dev/null
echo "== Re-sign trust list and verify sequence continuity"
"${COMMON_MAKE[@]}" trust-lists \
  "PKCS11_MODULE=$PKCS11_MODULE" \
  "TOKEN_LABEL=$TOKEN_LABEL" \
  "KEY_LABEL=wrpac-lists" \
  "KEY_ID=0103"
jq -e '.LoTE.ListAndSchemeInformation.LoTESequenceNumber == 3' \
  "$STATE_DIR/trust-lists/local-wrpac.json" >/dev/null

echo "SoftHSM2 end-to-end test passed."
