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

LISTS="$1"; DEP="$2"
der() { openssl x509 -in "$1" -outform DER | sha256sum | cut -d' ' -f1; }
CA="$(der "$DEP/ca.pem")"; REG="$(der "$DEP/registrar.pem")"
fail=0; n=0
for scheme in "$LISTS"/*/scheme.yaml; do
  [ -f "$scheme" ] || continue
  dir="$(dirname "$scheme")"
  type="$(sed -n 's/^schemeType:[[:space:]]*"\{0,1\}\([^"]*\)"\{0,1\}[[:space:]]*$/\1/p' "$scheme")"
  case "$type" in
    http://uri.etsi.org/19602/LoTEType/EUWRPACProvidersList) want="$CA"; what="ca.pem" ;;
    http://uri.etsi.org/19602/LoTEType/EUWRPRCProvidersList) want="$REG"; what="registrar.pem" ;;
    *) echo "::error::$dir: schemeType '$type' is not a WRPAC or WRPRC providers list"; fail=1; continue ;;
  esac
  certs=("$dir"/entities/*/*.pem)
  if [ ! -f "${certs[0]}" ]; then echo "::error::$dir lists no certificate"; fail=1; continue; fi
  for c in "${certs[@]}"; do
    n=$((n+1))
    if [ "$(der "$c")" != "$want" ]; then
      echo "::error::$c is not the deployment's $what"; fail=1
    fi
  done
done
[ "$n" -gt 0 ] || { echo "::error::no trust list certificates under $LISTS"; exit 1; }
exit "$fail"
