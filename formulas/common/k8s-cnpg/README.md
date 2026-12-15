# k8s-cnpg Formula

Installs the CloudNativePG operator. It does not create a Postgres cluster. Keycloak creates one from `kc-db:db:spec`. Guacamole creates its own. Both include this formula so the operator is present first.

`init.sls` includes `configure.sls`. `configure.sls` only includes `install.sls` and `formulas/common/helm`. The release is in `install.sls`.

`files/operator.yaml` is a vendored operator manifest. No state applies it. The Helm chart is what gets installed.

## What it does

1. Includes the Helm binary install. That include does not order the states below it.
2. Adds repo `cloudnative-pg` at `https://cloudnative-pg.github.io/charts`. `update_cache` is left at the default, true.
3. Installs release `cloudnative-pg` from chart `cloudnative-pg/cloudnative-pg` in namespace `cnpg_namespace`, default `cnpg-system`. Chart values are `res-k8s:cnpg:helm_values`. No chart version is pinned. Helm waits, 300s timeout, 10s interval. `wait` is left at the default, true. No `--set` overrides.

There is no `namespace_present` state. The chart creates `cnpg-system` when that is the release namespace. A non-default `cnpg_namespace` has to exist already, or the release creates it only if the Helm module does.

## Orchestration

```bash
salt-run state.orchestrate orch.k8s-authdb pillar='{"k8s": "<minion>"}'
```

That applies `formulas.common.k8s-cnpg` on the named minion. The comment in that file says authentication and storage. The only state is this operator.

`orch.k8s-auth` applies this formula, then Keycloak, then LDAP. The Keycloak step does not require this one. Keycloak's own install includes this formula anyway.

```bash
salt '<minion>' state.apply formulas.common.k8s-cnpg
```

## Pillar

```yaml
cnpg_namespace: cnpg-system    # default
res-k8s:
  cnpg:
    helm_values: {}            # operator chart values, passed through
```

Cluster specs are not this pillar. A `Cluster` resource is `k8s.cnpg_cluster_present` in the formula that owns the database.
