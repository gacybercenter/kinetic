# keycloak Formula

Deploys Keycloak from a Helm chart, with a CloudNativePG database, and configures realms through the Admin API. Realm field names are in `PILLAR-EXAMPLE.md`. The `keycloak` state module is documented in `docs/kinetic-keycloak.md`.

`PILLAR-EXAMPLE.md` says realms are read from `res-k8s:keycloak:realms`. `realms.sls` reads `ldap:realms`. A realm only under `res-k8s:keycloak:realms` is not applied.

## What it does

1. Includes Helm and the CloudNativePG operator (`formulas/common/k8s-cnpg`).
2. Creates the namespace in `kc-db:namespace`.
3. Writes Secret `<db name>-superuser` from `kc-db:dbsuperuser`.
4. Creates a CNPG Cluster named `kc-db:db:name` from `kc-db:db:spec`.
5. Writes ConfigMap `res-k8s:logger-kc-cm` in namespace `keycloak`. The state id is `ensure_ldap_fluentbit_configmap`.
6. Writes Secret `keycloak-admin` in namespace `keycloak`. Username and password are `res-k8s:keycloak:values:keycloak:adminUser` and `adminPassword`. That is the Admin API secret, not the chart bootstrap secret and not the database superuser.
7. Installs release `keycloak` in namespace `keycloak`. Chart name is `res-k8s:keycloak:chart_name`. Values are `res-k8s:keycloak:values`.
8. `realms.sls` applies each entry under `ldap:realms`.

`kc-cluster` is read and never used. The Helm release has no require on the database, the admin secret, or the operator. `realms.sls` has no require on the release. A first apply can talk to Keycloak before the chart is up.

## Realms

Connection defaults, overridable under `res-k8s:keycloak:connection`:

| key | default |
| --- | --- |
| `keycloak_addr` | `k8s://keycloak/keycloak-service:8443` |
| `namespace` | `keycloak` |
| `secret_name` | `keycloak-admin` |
| `verify` | false |

Per realm, in order: realm, events, required actions, authentication flows and their executions, flow bindings, clients and default scopes, user federation, LDAP mappers, then mapper prune. Everything except the realm requires the realm state. Flow bindings require every flow. Prune requires every mapper on that federation.

`prune_mappers` defaults to true when `mappers` is set. Keycloak's built-in mappers are deleted unless a mapper key has the same name. Set `prune_mappers: false` to leave them. A client value that is not a mapping fails that one state and the rest of the realm still renders.

## Orchestration

```bash
salt-run state.orchestrate orch.k8s-auth-kc pillar='{"k8s": "<minion>"}'
```

That applies `formulas.keycloak` on the named minion. `orch.k8s-auth` applies the same formula, plus the CNPG operator and LDAP. The Keycloak step in that orchestration does not wait on the operator. LDAP does.

## Pillar

```yaml
kc-db:
  namespace: keycloak
  dbsuperuser:
    user: postgres
    password: ...
  db:
    name: keycloak-db
    spec: {}                 # CNPG Cluster spec, passed through
kc-cluster: {}               # read, unused
res-k8s:
  logger-kc-cm:
    name: logger-kc
    data: {}
  keycloak:
    chart_name: codecentric/keycloakx
    values:
      keycloak:
        adminUser: admin
        adminPassword: ...   # also written to Secret keycloak-admin
    connection:
      secret_name: keycloak-admin
ldap:
  realms:
    rsc:
      enabled: true
      clients: {}
      user_federation: {}
```

Realm, client, and federation keys are listed in `PILLAR-EXAMPLE.md`. Put them under `ldap:realms`, not where that file shows them.
