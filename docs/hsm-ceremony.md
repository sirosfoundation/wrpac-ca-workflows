# Key ceremony for a registrar instance

Three P-384 signing keys on the YubiHSM 2 in two domains, two auth keys that
can do nothing but sign with the keys of their own domain, and a wrapped copy
of every key on the standby device. Decide at generation whether the keys may
ever be backed up: `exportable-under-wrap` cannot be added later, and neither
can a key's domains.

- **CA domain** (3 below): the Access CA key `wrpac-ca` and the registrar key
  `wrpac-registrar`, used by the operational key `0x0310`. The workflows that
  use it (`bootstrap`, `apply`, `revoke`, `publish`) run in the `ca`
  environment, which needs an approval.
- **Lists domain** (4 below): the trust-list key `wrpac-lists`, used by the
  lists key `0x0320`. The `trust-lists` workflow runs unattended in the
  `trust-lists` environment: that key cannot sign with the CA or registrar
  key, and the workflow signs only lists that name the deployment's own
  certificates.

Pick unused domains per instance so no auth key sees another instance's keys
on a shared device. wrpac.siros.org uses 1 and 2.

**Check the argument order before typing.** yubihsm-shell's positional syntax
has changed between releases (Yubico's reference lists `put authkey` as
`session, id, label, domains, capabilities, algorithm, key` in one version and
`..., capabilities, delegated_capabilities, password` in another). Run
`help put authkey`, `help generate wrapkey`, `help get wrapped`, `help put
wrapped` and `help put option` on the installed version and adapt. What must
not change: the labels, the domains, `sign-ecdsa` and `get-log-entries` as the
only capabilities of the two auth keys, and `exportable-under-wrap` on the
signing keys.

## On the primary

```
yubihsm-shell
> connect
> session open 1 <admin password>

# Wrap key for backup, AES-256, ceremony-only, in both domains.
> generate wrapkey 0 0x0400 wrpac-wrap 3,4 export-wrapped,import-wrapped sign-ecdsa,exportable-under-wrap aes256

# The signing keys. Labels are what the register and the workflows use.
> generate asymmetric 0 0x0301 wrpac-ca        3 sign-ecdsa,exportable-under-wrap ecp384
> generate asymmetric 0 0x0302 wrpac-registrar 3 sign-ecdsa,exportable-under-wrap ecp384
> generate asymmetric 0 0x0303 wrpac-lists     4 sign-ecdsa,exportable-under-wrap ecp384

# Auth keys: sign and read the audit log, one domain each, no delegated
# capabilities. An auth key's ID in hex followed by its password is the PIN
# of the environment that uses it.
> put authkey 0 0x0310 wrpac-ops   3 sign-ecdsa,get-log-entries none <ops password>
> put authkey 0 0x0320 wrpac-lists 4 sign-ecdsa,get-log-entries none <lists password>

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
> get pubkey 0 0x0303

# Backup: wrapped export of the three keys.
# yubihsm-shell 2.7.1: include_seed (0) comes before the file name.
> get wrapped 0 0x0400 asymmetric-key 0x0301 0 wrpac-ca.wrapped
> get wrapped 0 0x0400 asymmetric-key 0x0302 0 wrpac-registrar.wrapped
> get wrapped 0 0x0400 asymmetric-key 0x0303 0 wrpac-lists.wrapped
> session close 0
```

Export the wrap key material for the standby by splitting it: `yubihsm-setup`
does Shamir shares, or generate the wrap key from known material with
`put wrapkey` on both devices instead of `generate wrapkey`. Either way the
material never touches the runner host in the clear after the ceremony.

## On the standby

```
> put wrapkey 0 0x0400 wrpac-wrap 3,4 export-wrapped,import-wrapped sign-ecdsa,exportable-under-wrap <32 bytes hex>
> put wrapped 0 0x0400 wrpac-ca.wrapped
> put wrapped 0 0x0400 wrpac-registrar.wrapped
> put wrapped 0 0x0400 wrpac-lists.wrapped
> put authkey 0 0x0310 wrpac-ops   3 sign-ecdsa,get-log-entries none <same ops password>
> put authkey 0 0x0320 wrpac-lists 4 sign-ecdsa,get-log-entries none <same lists password>
```

Object IDs and labels survive import, so `KeyByLabel` finds the same key on
either device.

## Proving the separation

Before the keys are used, check that each auth key signs with its own keys
only (any file will do as input):

```
yubihsm-shell -C <connector> --authkey 0x0320 -p <lists password> -a sign-ecdsa -i 0x0301 -A ecdsa-sha384 --in f   # must fail
yubihsm-shell -C <connector> --authkey 0x0310 -p <ops password>   -a sign-ecdsa -i 0x0303 -A ecdsa-sha384 --in f   # must fail
yubihsm-shell -C <connector> --authkey 0x0320 -p <lists password> -a sign-ecdsa -i 0x0303 -A ecdsa-sha384 --in f   # signs
```

## The trust-list signer certificate

The list signer's certificate is not stored on the HSM. Issue it self-signed
with the lists key into a file and commit it to the registry repository as
`trust-lists/signer.pem`:

```
YUBIHSM_PKCS11_CONF=/etc/signers/<instance>/yubihsm_pkcs11.conf \
tsl-tool -selfsign-cert \
  -pkcs11-uri "pkcs11:module=/usr/lib/x86_64-linux-gnu/pkcs11/yubihsm_pkcs11.so;pin=0320<lists password>;token=YubiHSM" \
  -key-label wrpac-lists -key-id 0303 \
  -subject "<domain> Trust List Signer" -days 3650 \
  -output signer.pem
```

Without `-cert-label` tsl-tool writes the certificate only to `-output`. The
workflow refuses to sign when `signer.pem` does not belong to the token key.

## Afterwards

- Environment `ca` (required reviewers): `YUBIHSM_PIN` = `0310` + ops
  password, and `STATE_DEPLOY_KEY`.
- Environment `trust-lists` (no reviewers, protected branches only):
  `PKCS11_PIN` = `0320` + lists password, and a `STATE_DEPLOY_KEY` of its
  own (a separate deploy key on the state repository).
- The caller passes `pkcs11-conf: /etc/signers/<instance>/yubihsm_pkcs11.conf`
  and `runner-labels` with the instance label, as `signer-host.sh add` set
  them up.
- Store the admin password, the wrap shares and the `.wrapped` files offline,
  separately. Delete them from every host.
- The tool creates no keys: `bootstrap` certifies the CA and registrar keys.
