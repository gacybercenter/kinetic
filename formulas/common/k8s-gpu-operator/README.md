# k8s-gpu-operator Formula

Installs the NVIDIA GPU Operator. It does not label GPU nodes and does not install drivers outside what the chart does after a node is labeled. `formulas/runai` includes this formula, so a Run:ai apply installs the operator too.

`init.sls` includes `configure.sls`. `configure.sls` only includes `install.sls`. The release is in `install.sls`.

## What it does

1. Includes the Helm binary install. That include does not order the release.
2. Creates namespace `res-k8s:gpu:operator:namespace`, default `gpu-operator`.
3. Installs the chart named in `res-k8s:gpu:operator:chart` at `version`, release name default `gpu-operator`, in that namespace. Values are `res-k8s:gpu:operator:values`, including the MIG config. The values file is kept. `wait` is false. The 600s timeout is set and unused.

`chart` and `version` are required. The state reads `pillar['res-k8s']['gpu']['operator']` and then `gpu['chart']` and `gpu['version']`. A missing key fails the render. The comment says this is an OCI release. The chart string is passed through, so it has to be a reference Helm can pull, including an `oci://` URL if that is what NGC published.

`wait` is false on purpose. The operator stays unready until a GPU node is labeled and the driver install finishes. That is not a formula failure. A later apply does not check that the drivers came up.

## Orchestration

```bash
salt-run state.orchestrate orch.k8s-gpu-operator pillar='{"k8s": "<minion>"}'
```

That applies `formulas.common.k8s-gpu-operator` on the named minion. Node labels and the driver are cluster work after this. Run:ai's own orchestration also applies this formula, before Knative and the Run:ai charts.

## Pillar

```yaml
res-k8s:
  gpu:
    operator:
      namespace: gpu-operator
      release_name: gpu-operator
      chart: oci://nvcr.io/nvidia/charts/gpu-operator
      version: v25.10.0
      values: {}          # chart values, including MIG. Passed through.
```
