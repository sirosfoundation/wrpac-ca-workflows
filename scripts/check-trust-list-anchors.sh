#!/usr/bin/env bash
# Refuse to sign a trust list that names the wrong certificate.
#
#   check-trust-list-anchors.sh <lists-dir> <deployment-dir>
#
# Every entity certificate in a WRPAC providers list must be the deployment's
# Access CA (ca.pem), and in a WRPRC providers list its registrar
# (registrar.pem). A list naming anything else would make relying parties
# anchor in a key this CA does not hold, or in the wrong role: the Access CA
# listed as a registrar could sign registration certificates.
set -euo pipefail

# shellcheck source=scripts/lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

LISTS="$1"; DEP="$2"
der() { openssl x509 -in "$1" -outform DER | sha256sum | cut -d' ' -f1; }
CA="$(der "$DEP/ca.pem")"; REG="$(der "$DEP/registrar.pem")"
fail=0; n=0
# tsl-tool follows symbolic links, so a link could point at anything: refuse them.
while IFS= read -r -d '' l; do log_error "$l is a symbolic link"; fail=1; done \
  < <(find "$LISTS" -type l -print0)
for scheme in "$LISTS"/*/scheme.yaml; do
  [ -f "$scheme" ] || continue
  dir="$(dirname "$scheme")"
  # The value of the top-level schemeType key: plain, 'single' or "double"
  # quoted, with or without a trailing comment.
  type="$(sed -n 's/^schemeType:[[:space:]]*//p' "$scheme" | head -n1 \
    | sed -e 's/[[:space:]]\+#.*$//' -e 's/[[:space:]]*$//' \
          -e "s/^'\(.*\)'\$/\1/" -e 's/^"\(.*\)"$/\1/')"
  case "$type" in
    http://uri.etsi.org/19602/LoTEType/EUWRPACProvidersList) want="$CA"; what="ca.pem" ;;
    http://uri.etsi.org/19602/LoTEType/EUWRPRCProvidersList) want="$REG"; what="registrar.pem" ;;
    *) log_error "$dir: schemeType '$type' is not a WRPAC or WRPRC providers list"; fail=1; continue ;;
  esac
  # tsl-tool also reads .crt, .cer, .der, .jwk and .did files, and every
  # certificate in a PEM file: allow only entity.yaml and single-certificate
  # .pem files, so nothing reaches the list without this check.
  certs=()
  # tsl-tool reads entities/<entity>/entity.yaml and the files beside it; a
  # file anywhere else would be counted here but never listed.
  while IFS= read -r -d '' f; do
    rel="${f#"$dir"/entities/}"
    if [[ $rel != */* || $rel == */*/* ]]; then
      log_error "$f is outside entities/<entity>/"; fail=1; continue
    fi
    case "$(basename "$f")" in
      entity.yaml) ;;
      *.pem)
        if [ "$(head -n1 "$f")" != "-----BEGIN CERTIFICATE-----" ] || [ "$(grep -c -- '-----BEGIN ' "$f")" != 1 ]; then
          log_error "$f must be exactly one PEM certificate"; fail=1
        else
          certs+=("$f")
        fi ;;
      *) log_error "$f: only entity.yaml and .pem certificates are allowed in a list's entities"; fail=1 ;;
    esac
  done < <(find "$dir/entities" ! -type d -print0 2>/dev/null)
  if [ "${#certs[@]}" = 0 ]; then log_error "$dir lists no certificate"; fail=1; continue; fi
  for c in "${certs[@]}"; do
    n=$((n+1))
    if [ "$(der "$c")" != "$want" ]; then
      log_error "$c is not the deployment's $what"; fail=1
    fi
  done
done
[ "$n" -gt 0 ] || { log_error "no trust list certificates under $LISTS"; exit 1; }
exit "$fail"
