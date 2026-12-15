# Signer host setup for a registrar instance

Same shape as the other SIROS signer (`apt.siros.org/RUNNER-SETUP.md`), scripted
in [`scripts/host-setup.sh`](../scripts/host-setup.sh). Ubuntu 22.04 or 24.04
with the YubiHSM 2 on USB.

```sh
# on your machine: a one-hour registration token for the organization
gh api -X POST orgs/sirosfoundation/actions/runners/registration-token --jq .token

# on the host
sudo ./host-setup.sh --runner-token <token> --name wrpac-signer-01 --group signers --labels wrpac
```

What it does, idempotently:

- installs `yubihsm-connector`, `yubihsm-shell`, `yubihsm-pkcs11`, `gh` (2.49+
  so the runner can verify release attestations and comment on PRs), `jq`, `file`, `make`;
- enables the connector on `127.0.0.1:12345` and writes
  `/etc/yubihsm_pkcs11.conf` with the connector URL and nothing else;
- creates the `runner` user, installs the latest actions runner, registers it
  in the `signers` group with the extra label `wrpac`, and installs it as a
  systemd service. `YUBIHSM_PKCS11_CONF` is set in the runner's `.env` so every
  job sees it.

The runner is persistent, as the org's existing signer is: an ephemeral runner
needs an organization credential on the host to fetch a fresh registration per
job, which is a worse secret to keep there than a runner credential that can
only take jobs. Workflows check out fresh each run.

The workflows select `runs-on: {group: signers, labels: [self-hosted, Linux]}`.

Before upgrading workflows on an existing signer host (including Ubuntu 26.04
multi-instance hosts), install `make`: `sudo apt-get update && sudo apt-get install -y make`.
The signer workflows require it.

## Standby

Run the same script **without** `--runner-token` after replicating the keys per
the ceremony: everything is installed, nothing is registered. Failover is
registering it and unregistering the primary. Nothing else changes: the
register names key labels, not devices.

## Ubuntu 26.04: the multi-instance signer host

Ubuntu 26.04 has no `yubihsm-connector` package, so `host-setup.sh` does not
apply there. Use `signer-host/signer-host.sh` from
[sirosfoundation/trust-lists](https://github.com/sirosfoundation/trust-lists/tree/main/signer-host)
instead: one YubiHSM per instance (by serial, over `yhusb://`), its own system user
and group, and a runner registered to the registry repository with the labels
`signer` and `<instance>`.

```sh
sudo ./signer-host.sh add <instance> --hsm-serial <serial> --repo <owner>/<domain> \
     --runner-token "$(gh api -X POST repos/<owner>/<domain>/actions/runners/registration-token --jq .token)"
```

The registry's workflow files then select the runner by label and point at the
instance's PKCS#11 configuration:

```yaml
    with:
      runner-labels: '["self-hosted","Linux","signer","<instance>"]'
      pkcs11-conf: /etc/signers/<instance>/yubihsm_pkcs11.conf
```

Skip step 5's runner-group access: a repository runner needs none.
