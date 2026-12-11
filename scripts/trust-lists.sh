#!/usr/bin/env bash
# trust-lists.sh [trust-lists|check-trust-lists]
#
# Required environment:
#   WORKFLOWS_DIR  checkout containing the shared scripts/
#   STATE_DIR      checked-out state repository
#   REGISTRY_DIR   checked-out registry repository
#   LISTS_DIR      list directory, absolute or relative to the current directory
#
# Signing requires SIROS_WRPAC_PKCS11_PIN (YUBIHSM_PIN is a fallback).
# PKCS11_MODULE, TOKEN_LABEL, KEY_LABEL, KEY_ID, and YUBIHSM_PKCS11_CONF
# correspond to trust-lists.yml inputs and default to the workflow's values.
set -euo pipefail

# shellcheck source=scripts/lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

MODE="${1:-trust-lists}"
WORKFLOWS_DIR="${WORKFLOWS_DIR:?WORKFLOWS_DIR is required}"
STATE_DIR="${STATE_DIR:?STATE_DIR is required}"
REGISTRY_DIR="${REGISTRY_DIR:?REGISTRY_DIR is required}"
LISTS_DIR="${LISTS_DIR:?LISTS_DIR is required}"

WORKFLOWS_DIR="$(cd "$WORKFLOWS_DIR" && pwd -P)"
STATE_DIR="$(cd "$STATE_DIR" && pwd -P)"
REGISTRY_DIR="$(cd "$REGISTRY_DIR" && pwd -P)"
if [[ "$LISTS_DIR" = /* ]]; then
  LISTS_PATH="$LISTS_DIR"
else
  LISTS_PATH="$PWD/$LISTS_DIR"
fi
LISTS_PATH="$(cd "$LISTS_PATH" && pwd -P)"
DEPLOYMENT_DIR="${DEPLOYMENT_DIR:-$STATE_DIR/deployment}"
DEPLOYMENT_DIR="$(cd "$DEPLOYMENT_DIR" && pwd -P)"
DEST_DIR="${DEST_DIR:-$HOME/.local/bin}"
export PATH="$DEST_DIR:$PATH"

case "$MODE" in
  check-trust-lists)
    "$WORKFLOWS_DIR/scripts/check-trust-list-anchors.sh" "$LISTS_PATH" "$DEPLOYMENT_DIR"
    exit
    ;;
  trust-lists) ;;
  *)
    log_error "usage: $0 [trust-lists|check-trust-lists]"
    exit 2
    ;;
esac

if [[ -z ${SIROS_WRPAC_PKCS11_PIN:-} ]]; then
  SIROS_WRPAC_PKCS11_PIN="${YUBIHSM_PIN:-}"
fi
require_env SIROS_WRPAC_PKCS11_PIN
export SIROS_WRPAC_PKCS11_PIN
YUBIHSM_PIN="$SIROS_WRPAC_PKCS11_PIN"
export YUBIHSM_PIN
export YUBIHSM_PKCS11_CONF="${YUBIHSM_PKCS11_CONF:-/etc/yubihsm_pkcs11.conf}"
PKCS11_MODULE="${PKCS11_MODULE:-/usr/lib/x86_64-linux-gnu/pkcs11/yubihsm_pkcs11.so}"
TOKEN_LABEL="${TOKEN_LABEL:-YubiHSM}"
KEY_LABEL="${KEY_LABEL:-wrpac-lists}"
KEY_ID="${KEY_ID:-0303}"

SIGNER="$LISTS_PATH/signer.pem"
"$WORKFLOWS_DIR/scripts/check-trust-list-anchors.sh" "$LISTS_PATH" "$DEPLOYMENT_DIR"
[[ -f "$SIGNER" ]] || {
  log_error "$LISTS_PATH/signer.pem is missing (see docs/hsm-ceremony.md)"
  exit 1
}
"$WORKFLOWS_DIR/scripts/hsm-audit-drain.sh" lists-check
"$WORKFLOWS_DIR/scripts/check-list-signer.sh" \
  "$SIGNER" "$KEY_ID" "$PKCS11_MODULE" "$TOKEN_LABEL" "$KEY_LABEL"

# Build the complete replacement beside its destination so promotion stays on
# the state filesystem. renameat2 exchanges it with the published directory in
# one operation; on failure the published directory remains untouched.
TARGET="$STATE_DIR/trust-lists"
STAGE="$(mktemp -d "$STATE_DIR/.trust-lists-stage.XXXXXX")"
cleanup() {
  local status=$?
  if [[ -n "$STAGE" && ( -e "$STAGE" || -L "$STAGE" ) ]]; then
    rm -rf "$STAGE"
  fi
  return "$status"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
export OUTPUT_DIR="$STAGE"

# tsl-tool reads the PIN from a PKCS#11 URI without percent-decoding.
case "$YUBIHSM_PIN" in
  *[\;\#\?%]*|*[[:cntrl:]]*)
    log_error "SIROS_WRPAC_PKCS11_PIN holds a character tsl-tool's PKCS#11 URI cannot carry (; # ? % or a control character)"
    exit 1
    ;;
esac
export PKCS11_URI="pkcs11:module=${PKCS11_MODULE};pin=${YUBIHSM_PIN};token=${TOKEN_LABEL}"
export PKCS11_KEY_LABEL="$KEY_LABEL"
# tsl-tool reads the certificate from the file (file: prefix), not the token.
export PKCS11_CERT_LABEL="file:$SIGNER"
export PKCS11_KEY_ID="$KEY_ID"

for dir in "$LISTS_PATH"/*/; do
  [[ -f "$dir/scheme.yaml" ]] || continue
  name="$(basename "$dir")"
  out="$STAGE/.lists/$name"
  mkdir -p "$out"
  sign_list() {
    local list_dir=$1 list_name=$2 out_dir=$3 file base
    "$WORKFLOWS_DIR/scripts/hsm-audit-drain.sh" "lists-$list_name" || return $?
    "$WORKFLOWS_DIR/scripts/sign-trust-list.sh" \
      "$list_dir" "$out_dir" "$TARGET" "$DEPLOYMENT_DIR" || return $?

    # Each list publishes under its own distribution-point name; two lists
    # writing the same file would silently replace one another.
    for file in "$out_dir"/*; do
      [[ -e "$file" ]] || {
        log_error "$list_name published nothing"
        return 1
      }
      base="$(basename "$file")"
      [[ ! -e "$STAGE/$base" ]] || {
        log_error "$list_name and an earlier list both publish $base"
        return 1
      }
      mv "$file" "$STAGE/$base" || return $?
    done
  }
  group "$name" sign_list "$dir" "$name" "$out"
done

rm -rf "$STAGE/.lists"
"$WORKFLOWS_DIR/scripts/hsm-audit-drain.sh" end
cp "$SIGNER" "$STAGE/signer.pem"

require_cmd python3
python3 - "$STAGE" "$TARGET" <<'PY'
import ctypes
import errno
import os
import sys

stage, target = map(os.fsencode, sys.argv[1:])
libc = ctypes.CDLL(None, use_errno=True)
renameat2 = libc.renameat2
renameat2.argtypes = (ctypes.c_int, ctypes.c_char_p,
                      ctypes.c_int, ctypes.c_char_p, ctypes.c_uint)
renameat2.restype = ctypes.c_int
at_fdcwd = -100
rename_exchange = 2
rename_noreplace = 1
flags = rename_exchange if os.path.lexists(target) else rename_noreplace
if renameat2(at_fdcwd, stage, at_fdcwd, target, flags) != 0:
    error = ctypes.get_errno()
    print(f"atomic trust-lists replacement failed: {os.strerror(error)} "
          f"(errno {error})", file=sys.stderr)
    sys.exit(1)
PY
