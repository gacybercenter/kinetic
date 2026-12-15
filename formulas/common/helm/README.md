# helm Formula

Installs the Helm binary on the minion. It does not add a chart repo and does not install a release. Chart repos are the service formulas (`formulas/osh-helm-repos`, the ingress formula, Run:ai). Releases go through `k8s_helm.helm_release_present`.

`init.sls` includes `install.sls`. Including `formulas/common/helm` and `formulas/common/helm/install` is the same set of states.

## What it does

1. Installs `wget`.
2. Downloads `helm_url` to `/tmp/helm-<helm_version>.tar.gz`.
3. Checks that `sha256sum` output contains `helm_checksum`. This is a substring grep, not `sha256sum -c`.
4. Extracts the tarball to `/tmp/helm-<helm_version>`.
5. Copies `linux-amd64/helm` to `/usr/local/bin/helm`, mode `0755`, owned by root.
6. Deletes the tarball and the extract directory.

Every step except the package install and the cleanup is skipped when `/usr/local/bin/helm` exists and `helm version --short` contains `helm_version`. A wrong checksum is not rechecked on a later run. The version string has to appear in the short version (`v3.16.0+g...`), so the pillar value should be the version Helm prints, usually with the `v` prefix.

The binary path is `linux-amd64` only. An ARM minion gets an amd64 binary or a failed copy.

The salt-pip installs of `saltext-kubernetes` and `kubernetes` at the top of `install.sls` are commented out. This formula does not install the Python client the `k8s` states use.

## Who includes it

`formulas/common/k8s`, Cilium, Multus, the ingress controller, Rook, Vault, LDAP, the GPU operator, CNPG, Typo3, MariaDB, Guacamole, and the GitLab runner include this formula or `install.sls` before they add a repo. `formulas/osh-helm-repos` includes `install.sls` and then adds `openstack-helm`. A chart formula that does not include this one assumes Helm is already at `/usr/local/bin/helm`.

## Pillar

All three keys are required. The state uses `pillar['helm_version']`, not `pillar.get`, so a missing key fails the render.

```yaml
helm_version: v3.16.0
helm_url: https://get.helm.sh/helm-v3.16.0-linux-amd64.tar.gz
helm_checksum: <sha256 of that tarball>
```

There is no orchestration file. Apply it directly, or apply a formula that includes it:

```bash
salt '<minion>' state.apply formulas.common.helm
```
