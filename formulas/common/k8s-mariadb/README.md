# k8s-mariadb Formula

Installs the MariaDB operator and its CRDs. It does not create a MariaDB database. This is not `formulas/osh-mariadb`. That formula installs the OpenStack-Helm MariaDB chart with `k8s_helm`. This one uses Salt's built-in `helm` states.

`init.sls` includes `install.sls`. `formulas/bmo` and `formulas/ironic-operator` include this formula. Ironic requires `install.sls` by SLS id, not by a state inside it.

## What it does

1. Includes the Helm binary install. That include does not order the states below it.
2. Creates namespace `mariadb_namespace` with `kubectl create ns`. Skipped when `kubectl get ns` output contains that name. A namespace whose name is a substring of another one skips the create and then the release lands in the wrong place.
3. Adds repo `mariadb-operator` at `https://helm.mariadb.com/mariadb-operator` and updates the repo cache.
4. Installs release `mariadb-operator-crds` from `mariadb-operator/mariadb-operator-crds` in that namespace. Skipped when `helm list` output contains `mariadb-operator-crds`.
5. Installs release `mariadb-operator` from `mariadb-operator/mariadb-operator` in that namespace. The `unless` greps for `mariadb-operator ` with a trailing space so it does not match the CRDs release.

Neither release requires the namespace state, the repo, or the other release. A first apply can start Helm before the namespace exists. No chart version is pinned. No values are passed. There is no `wait` argument. `helm.release_present` does not use `k8s_helm`, so `pillar_key` and `keep_values_file` do not apply.

`mariadb_namespace` is required. The state reads `pillar['mariadb_namespace']`. A missing key fails the render.

## Orchestration

There is no `orch` file. Apply it directly, or apply BMO or the Ironic operator, which include it:

```bash
salt '<minion>' state.apply formulas.common.k8s-mariadb
```

## Pillar

```yaml
mariadb_namespace: mariadb-system
```
