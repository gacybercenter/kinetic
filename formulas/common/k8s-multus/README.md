# k8s-multus Formula

Installs Multus from an upstream manifest and creates four NetworkAttachmentDefinitions. It does not install Cilium. `orch/k8s-bootstrap.sls` applies Cilium, then this formula, on the first control-plane node.

`install.sls` only includes `formulas/common/helm/install`. The Bitnami Helm repo and `bitnami/multus-cni` release in `init.sls` are commented out. Applying the formula does not install a chart. Helm is included and unused.

## What it does

1. Applies `res-k8s:multus:multus_manifest_url` with `kubectl apply -f`. Both keys are required. A missing one fails the render.
2. Creates four attachments in namespace `default`. Each waits on the manifest apply. Bridges have to exist on the nodes. This formula does not create them.

| name | master | cidr | range | gateway |
| --- | --- | --- | --- | --- |
| `sfe` | `sfe_br` | `10.150.2.0/24` | `.10`–`.200` | none |
| `sbe` | `sbe_br` | `10.150.3.0/24` | `.10`–`.200` | none |
| `priv` | `priv_br` | `10.150.4.0/24` | `.10`–`.200` | none |
| `pub` | `pub_br` | `10.151.0.0/16` | `10.151.0.10`–`10.151.255.200` | `10.151.255.254` |

The addresses are fixed. There is no pillar for them.

The `unless` on the manifest is not a version check. It is true when the image contains `multus_version`, and also when the DaemonSet `kube-multus-ds` already exists in `kube-system`. An existing DaemonSet of any version skips the apply. A changed URL is not pulled until that DaemonSet is gone.

## Orchestration

```bash
salt '<minion>' state.apply formulas.common.k8s-multus
```

`orch.k8s-bootstrap` applies the same SLS after Cilium. It does not wait on the Cilium release. Multus can be applied before Cilium is Ready.

`PILLAR-EXAMPLE.md` documents the commented Helm path and `pillar['multus']['values']`. The live state does not read that key.
