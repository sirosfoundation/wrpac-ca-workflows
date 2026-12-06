#!/usr/bin/env bash
# sign-trust-list.sh <list-dir> <out-dir> <published-dir>
#
# Build and sign one TS 119 602 list with tsl-tool into <out-dir>.
#
# The pipeline is fixed here and written as JSON with jq, so no directory
# name or PIN is pasted into YAML: generate the list from <list-dir>,
# increment its sequence number, publish it signed with the PKCS#11 key
# (PKCS11_URI, PKCS11_KEY_LABEL, PKCS11_CERT_LABEL, PKCS11_KEY_ID).
#
# The sequence number continues from the copy in <published-dir>: an
# unsigned dry run gives the output file name, the published file's
# LoTESequenceNumber goes into a copy of scheme.yaml, and the increment step
# makes the new list one higher.
set -euo pipefail

LIST="${1:?usage: sign-trust-list.sh <list-dir> <out-dir> <published-dir>}"
OUT="${2:?out-dir missing}"; PUBLISHED="${3:?published-dir missing}"
: "${PKCS11_URI:?}" "${PKCS11_KEY_LABEL:?}" "${PKCS11_CERT_LABEL:?}" "${PKCS11_KEY_ID:?}"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
cp -r "$LIST/." "$WORK/list"
mkdir "$WORK/dry"

pipeline() { # <out> [signing args...]: JSON pipeline on stdout
  local out="$1"; shift
  jq -n --arg list "$WORK/list" --arg out "$out" '$ARGS.positional as $sign |
    [{"generate-lote": [$list]}, {"increment-lote-sequence": []},
     {"publish-lote": ([$out] + $sign + (if ($sign | length) > 0 then ["xml"] else [] end))}]' \
    --args "$@"
}

pipeline "$WORK/dry" > "$WORK/dry.json"
(cd "$WORK/dry" && tsl-tool "$WORK/dry.json") >/dev/null
shopt -s nullglob
dry=("$WORK"/dry/*.json)
[ "${#dry[@]}" = 1 ] || { echo "::error::$LIST: expected one list, the dry run wrote ${#dry[@]}" >&2; exit 1; }
base="$(basename "${dry[0]}")"
seq_of() { jq -er '.LoTE.ListAndSchemeInformation.LoTESequenceNumber | numbers' "$1"; }

want="$(seq_of "${dry[0]}")"
if [ -f "$PUBLISHED/$base" ]; then
  prev="$(seq_of "$PUBLISHED/$base")" || { echo "::error::$PUBLISHED/$base has no sequence number" >&2; exit 1; }
  if [ "$prev" -ge "$want" ]; then
    sed -i '/^sequenceNumber:/d' "$WORK/list/scheme.yaml"
    printf '\nsequenceNumber: %s\n' "$prev" >> "$WORK/list/scheme.yaml"
    want=$((prev + 1))
  fi
fi

pipeline "$OUT" "$PKCS11_URI" "$PKCS11_KEY_LABEL" "$PKCS11_CERT_LABEL" "$PKCS11_KEY_ID" > "$WORK/sign.json"
(cd "$OUT" && tsl-tool "$WORK/sign.json")
got="$(seq_of "$OUT/$base")"
[ "$got" = "$want" ] || { echo "::error::$base: signed sequence number $got, expected $want" >&2; exit 1; }
echo "$base: sequence number $got"
