#!/usr/bin/env bash
# sign-trust-list.sh <list-dir> <out-dir> <published-dir> <deployment-dir>
#
# Build and sign one TS 119 602 list with tsl-tool into <out-dir>.
#
# Before signing, the generated list itself is checked: every service digital
# identity in it must be X.509 certificates only, each the deployment's ca.pem
# (WRPAC providers list) or registrar.pem (WRPRC providers list). This checks
# what tsl-tool read, whatever the input files look like.
#
# The pipeline is fixed here and generated as JSON with jq, so no directory
# name or PIN is pasted into YAML. The signing configuration is streamed
# directly to tsl-tool so the PKCS#11 URI is not written to disk or passed
# as a jq argument.
#
# The sequence number continues from the copy in <published-dir>: an
# unsigned dry run gives the output file name, the published file's
# LoTESequenceNumber goes into a copy of scheme.yaml, and the increment step
# makes the new list one higher.
set -euo pipefail

# shellcheck source=scripts/lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

LIST="${1:?usage: sign-trust-list.sh <list-dir> <out-dir> <published-dir> <deployment-dir>}"
OUT="${2:?out-dir missing}"; PUBLISHED="${3:?published-dir missing}"; DEP="${4:?deployment-dir missing}"
require_env PKCS11_URI PKCS11_KEY_LABEL PKCS11_CERT_LABEL PKCS11_KEY_ID

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
cp -r "$LIST/." "$WORK/list"
mkdir "$WORK/dry"

pipeline() { # <out>: JSON pipeline on stdout
  local out="$1"
  jq -n --arg list "$WORK/list" --arg out "$out" \
    '[{"generate-lote": [$list]}, {"increment-lote-sequence": []}, {"publish-lote": [$out]}]'
}

sign_pipeline() {
  PKCS11_URI="$PKCS11_URI" jq -n --arg list "$WORK/list" --arg out "$OUT" \
    --arg key_label "$PKCS11_KEY_LABEL" --arg cert_label "$PKCS11_CERT_LABEL" \
    --arg key_id "$PKCS11_KEY_ID" \
    '[{"generate-lote": [$list]}, {"increment-lote-sequence": []},
      {"publish-lote": ([$out, env.PKCS11_URI, $key_label, $cert_label, $key_id, "xml"])}]'
}

check_anchors() { # <list.json>
  local type want what
  type="$(jq -r '.LoTE.ListAndSchemeInformation.LoTEType' "$1")"
  case "$type" in
    http://uri.etsi.org/19602/LoTEType/EUWRPACProvidersList) what=ca.pem ;;
    http://uri.etsi.org/19602/LoTEType/EUWRPRCProvidersList) what=registrar.pem ;;
    *) log_error "$1: LoTEType '$type' is not a WRPAC or WRPRC providers list"; return 1 ;;
  esac
  want="$(openssl x509 -in "$DEP/$what" -outform DER | base64 -w0)"
  jq -e --arg want "$want" '[.. | objects | select(has("ServiceDigitalIdentity")) | .ServiceDigitalIdentity] as $ids
    | ($ids | length) > 0
      and all($ids[]; keys == ["X509Certificates"] and (.X509Certificates | length) > 0
              and all(.X509Certificates[]; .val == $want))' "$1" >/dev/null \
    || { log_error "$1: the generated list must name the deployment's $what and nothing else"; return 1; }
}

pipeline "$WORK/dry" > "$WORK/dry.json"
(cd "$WORK/dry" && tsl-tool "$WORK/dry.json") >/dev/null
shopt -s nullglob
dry=("$WORK"/dry/*.json)
[ "${#dry[@]}" = 1 ] || { log_error "$LIST: expected one list, the dry run wrote ${#dry[@]}"; exit 1; }
base="$(basename "${dry[0]}")"
# The name comes from the first distribution point. The site serves only
# names matching its LIST_RE (templates/state/scripts/build-site.py).
[[ $base =~ ^[A-Za-z0-9][A-Za-z0-9._-]*\.json$ ]] \
  || { log_error "$LIST: output name '$base' (from distributionPoints) has characters the site does not serve; use letters, digits, '.', '_' and '-'"; exit 1; }
check_anchors "${dry[0]}"
seq_of() { jq -er '.LoTE.ListAndSchemeInformation.LoTESequenceNumber | numbers' "$1"; }

want="$(seq_of "${dry[0]}")"
if [ -f "$PUBLISHED/$base" ]; then
  prev="$(seq_of "$PUBLISHED/$base")" || { log_error "$PUBLISHED/$base has no sequence number"; exit 1; }
  if [ "$prev" -ge "$want" ]; then
    sed -i '/^sequenceNumber:/d' "$WORK/list/scheme.yaml"
    printf '\nsequenceNumber: %s\n' "$prev" >> "$WORK/list/scheme.yaml"
    want=$((prev + 1))
  fi
fi

(cd "$OUT" && tsl-tool <(sign_pipeline))
check_anchors "$OUT/$base"
got="$(seq_of "$OUT/$base")"
[ "$got" = "$want" ] || { log_error "$base: signed sequence number $got, expected $want"; exit 1; }
echo "$base: sequence number $got"
