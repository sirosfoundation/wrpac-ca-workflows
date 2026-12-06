# Key ceremony for a registrar instance

Two P-256 signing keys on the YubiHSM 2, one operational auth key that can do
nothing but sign with them, and a wrapped copy of both keys on the standby
device. Decide at generation whether the keys may ever be backed up:
`exportable-under-wrap` cannot be added later.

Domain 3 is used below; pick an unused one per instance so the operational
auth key cannot see another instance's keys on a shared device.

**Check the argument order before typing.** yubihsm-shell's positional syntax
has changed between releases (Yubico's reference lists `put authkey` as
`session, id, label, domains, capabilities, algorithm, key` in one version and
`..., capabilities, delegated_capabilities, password` in another). Run
`help put authkey`, `help generate wrapkey`, `help get wrapped`, `help put
wrapped` and `help put option` on the installed version and adapt. What must
not change: the labels, the domain, `sign-ecdsa` as the only capability on the
operational key, and `exportable-under-wrap` on the two signing keys.

## On the primary

```
yubihsm-shell
> connect
> session open 1 <admin password>

# Wrap key for backup, AES-256, ceremony-only.
> generate wrapkey 0 0x0300 wrpac-wrap 3 export-wrapped,import-wrapped sign-ecdsa,exportable-under-wrap aes256

# The two signing keys. Labels are what the register records.
> generate asymmetric 0 0x0301 wrpac-ca        3 sign-ecdsa,exportable-under-wrap ecp256
> generate asymmetric 0 0x0302 wrpac-registrar 3 sign-ecdsa,exportable-under-wrap ecp256

# Operational auth key: sign and read the audit log, domain 3, no delegated
# capabilities. Its ID in hex followed by its password is the PIN the
# workflows use.
> put authkey 0 0x0310 wrpac-ops 3 sign-ecdsa,get-log-entries none <ops password>

# Make the audit log blocking: the device refuses every operation once its
# 62-entry log is full and unread. scripts/hsm-audit-drain.sh reads it with
# the operational key before each tool command in the workflows.
> put option 0 force-audit 01

# force-audit alone logs nothing but boots: which commands are logged is the
# command-audit option, all off from the factory. Log every signature (0x56,
# sign-ecdsa): one entry per signature, so one tool command may sign at most
# 62 times before the log has to be drained.
> put option 0 command-audit 5601

> get pubkey 0 0x0301
> get pubkey 0 0x0302

# Backup: wrapped export of both keys.
# yubihsm-shell 2.7.1: include_seed (0) comes before the file name.
> get wrapped 0 0x0300 asymmetric-key 0x0301 0 wrpac-ca.wrapped
> get wrapped 0 0x0300 asymmetric-key 0x0302 0 wrpac-registrar.wrapped
> session close 0
```

Export the wrap key material for the standby by splitting it: `yubihsm-setup`
does Shamir shares, or generate the wrap key from known material with
`put wrapkey` on both devices instead of `generate wrapkey`. Either way the
material never touches the runner host in the clear after the ceremony.

## On the standby

```
> put wrapkey 0 0x0300 wrpac-wrap 3 export-wrapped,import-wrapped sign-ecdsa,exportable-under-wrap <32 bytes hex>
> put wrapped 0 0x0300 wrpac-ca.wrapped
> put wrapped 0 0x0300 wrpac-registrar.wrapped
> put authkey 0 0x0310 wrpac-ops 3 sign-ecdsa none <same ops password>
```

Object IDs and labels survive import, so `KeyByLabel` finds the same key on
either device.

## Adding the trust-list signing key

The instance's trust lists (ETSI TS 119 602 LoTEs, built by tsl-tool in the
`trust-lists` workflow) are signed with a key of their own, so that neither
the Access CA nor the registrar key signs anything a relying party anchors
in. Generate it in the instance's domain (3 above, 1 on wrpac.siros.org)
with the admin key; the operational key already holds `sign-ecdsa`, so it
needs no change.

```
yubihsm-shell
> connect
> session open 1 <admin password>
> generate asymmetric 0 0x0303 wrpac-lists 3 sign-ecdsa,exportable-under-wrap ecp256
> get pubkey 0 0x0303
> get wrapped 0 0x0300 asymmetric-key 0x0303 0 wrpac-lists.wrapped
> session close 0
```

Keep `wrpac-lists.wrapped` with the other wrapped keys; on the standby,
`put wrapped 0 0x0300 wrpac-lists.wrapped`.

The list signer's certificate is not stored on the HSM: reading an opaque
object needs `get-opaque`, which the operational key does not have. Issue it
self-signed into a file and commit it to the registry repository as
`trust-lists/signer.pem`:

```
YUBIHSM_PKCS11_CONF=/etc/signers/<instance>/yubihsm_pkcs11.conf \
tsl-tool -selfsign-cert \
  -pkcs11-uri "pkcs11:module=/usr/lib/x86_64-linux-gnu/pkcs11/yubihsm_pkcs11.so;pin=0001<admin password>;token=YubiHSM" \
  -key-label wrpac-lists -key-id 0303 \
  -subject "<domain> Trust List Signer" -days 3650 \
  -output signer.pem
```

The PIN is the admin key's ID in 4 hex digits, then its password: `0001` for
the key `session open 1` uses above. If your admin key has another ID, use
that ID in both places.

Without `-cert-label` tsl-tool writes the certificate only to `-output`
(tsl-tool v0.8.6 and later). The workflow refuses to sign when
`signer.pem` does not belong to the token key.

## Afterwards

- `YUBIHSM_PIN` Environment secret = `0310` + ops password.
- The caller passes `pkcs11-conf: /etc/signers/<instance>/yubihsm_pkcs11.conf`
  and `runner-labels` with the instance label, as `signer-host.sh add` set
  them up.
- Store the admin password, the wrap shares and the `.wrapped` files offline,
  separately. Delete them from every host.
- The tool creates no keys: `bootstrap` certifies these two.
