#!/usr/bin/env python3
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
