# Local operation and testing

Use throwaway state and token keys for experiments. These commands do not
provide GitHub's approvals, serialization, or state commits.

On Ubuntu, install `make`, `git`, `curl`, `jq`, `openssl`, `gh`, `shellcheck`,
`python3`, `softhsm2` and `opensc` (for `pkcs11-tool`). The pinned `tsl-tool` release is
available for x86-64 only. Install the pinned tools with `make install-tools`;
the CA tool's installer also verifies its attestation when supported by `gh`.
Add `~/.local/bin` to `PATH`. Tool versions, digests and destination can be
overridden; see `make help`.

For a separate registry and state checkout, set absolute paths:

```bash
export WORKFLOWS_DIR=/path/to/wrpac-ca-workflows
export REGISTRY_DIR=/path/to/registry
export STATE_DIR=/path/to/state
export LISTS_DIR="$REGISTRY_DIR/trust-lists"
make -f "$WORKFLOWS_DIR/Makefile" help
```

`plan` and `check-trust-lists` need no HSM. Pass changed paths as newline-separated
`CHANGED_FILES` to enforce the re-registration guard:

```bash
export CHANGED_FILES='clients/example.yaml
clients/example.csr'
make -f "$WORKFLOWS_DIR/Makefile" plan
make -f "$WORKFLOWS_DIR/Makefile" check-trust-lists
```

For signing operations, configure a token with the CA, registrar and list
keys, and use the matching PKCS#11 module, token and key labels. Supply the
PIN through the environment, not a command-line argument:

```bash
read -rs -p 'Token PIN: ' SIROS_WRPAC_PKCS11_PIN; echo
export SIROS_WRPAC_PKCS11_PIN
export PKCS11_MODULE=/path/to/pkcs11-module.so
export PKCS11_TOKEN=your-token-label
export TOKEN_LABEL="$PKCS11_TOKEN"
export BASE_URL=https://example.invalid
export CA_NAME='Example CA' REGISTRAR_NAME='Example Registrar'
export ORGANIZATION='Example Organization'
make -f "$WORKFLOWS_DIR/Makefile" bootstrap
make -f "$WORKFLOWS_DIR/Makefile" apply
make -f "$WORKFLOWS_DIR/Makefile" publish
make -f "$WORKFLOWS_DIR/Makefile" revoke CLIENT=example REASON=1
make -f "$WORKFLOWS_DIR/Makefile" trust-lists
unset SIROS_WRPAC_PKCS11_PIN
```

Bootstrap refuses initialized state and aborts if a private key file appears.
Apply performs a dry run and guard before signing. To compare a push, set
`BEFORE_SHA` and `HEAD_SHA`; if the old commit is unavailable, the guard treats
all tracked client specs as changed. Trust-list signing also requires a
`signer.pem` matching the list key and list definitions whose anchors match the
deployment. Its PIN cannot contain `;`, `#`, `?`, `%` or control characters.
Publishing the completed lists requires Linux `renameat2` support on the state
filesystem for atomic replacement. See `docs/hsm-ceremony.md` for the
production key layout.

Run `make lint` for ShellCheck and `make test` for the disposable SoftHSM
integration test. The test creates temporary state and token files and deletes
them afterwards. It does not test the YubiHSM audit log, GitHub approvals, or
the production signer.
