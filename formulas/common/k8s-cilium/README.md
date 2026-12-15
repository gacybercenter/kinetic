# k8s-cilium Formula

Installs Cilium as the cluster CNI from the Cilium Helm chart. It does not install Multus. `orch/k8s-bootstrap.sls` applies Multus as the next step.

`install.sls` only includes `formulas/common/helm/install`. The chart states are in `init.sls`. Applying `formulas.common.k8s-cilium` is the same as applying `init.sls`.

## What it does

1. Includes the Helm binary install.
2. Adds repo `cilium` at `https://helm.cilium.io/` and refreshes the cache.
3. Installs release `cilium` from chart `cilium/cilium` in namespace `kube-system`. Chart values are `res-k8s:cilium:values`. No chart version is pinned. Helm waits, 600s timeout, 15s interval. `wait` is left at the default, true. No `--set` overrides.

The release does not require the Helm install state. Including `install.sls` does not order states. A minion that does not already have `/usr/local/bin/helm` can fail the repo add on the first apply.

## Orchestration

```bash
salt-run state.orchestrate orch.k8s-bootstrap pillar='{"k8s": "<minion>"}'
```

That applies this formula on the first control-plane node, after `kubeadm init` and the join token. It does not wait on the join token. A direct apply also works once `kubectl` on that minion can reach the API:

```bash
salt '<minion>' state.apply formulas.common.k8s-cilium
```

## Pillar

```yaml
res-k8s:
  cilium:
    values: {}    # chart values, passed through
```

Hubble TLS generation in the chart reads `cluster.name`. Put that inside `values`, not beside it.

`PILLAR-EXAMPLE.md` is stale. It says the state reads `cilium:values`. The state reads `res-k8s:cilium:values`. The example YAML also puts `cluster` as a sibling of `values`, so that example does not set `cluster.name` on the chart.
