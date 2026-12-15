# osh-rabbitmq Formula

Installs the OpenStack-Helm RabbitMQ chart in `openstack` and sets the `rabbitmq` user password. Service charts (Cinder, Nova, Keystone, Neutron, and the rest) read `osh:rabbitmq_admin` as the messaging admin password. This formula is what sets that password on the server. Those charts create their own users (`cinder`, `nova`, `keystone`, `neutron`). This formula does not.

`install.sls` is empty. `init.sls` includes `configure.sls`.

## What it does

1. Includes the OpenStack-Helm repo state (`formulas/osh-helm-repos`), which installs the `osh` Helm plugin and adds `openstack-helm`.
2. Installs release `rabbitmq` from chart `openstack-helm/rabbitmq` in namespace `openstack`. No chart version is pinned. Chart values are `osh:rabbitmq`. The values file is not kept. Helm waits, with a 600s timeout and a 10s interval. `wait` is left at the default, true.

One `--set` pair overrides the values dict:

```text
endpoints.oslo_messaging.auth.user.username = rabbitmq
endpoints.oslo_messaging.auth.user.password = osh:rabbitmq_admin
```

The username is fixed. A missing `osh:rabbitmq_admin` fails the render before Helm runs.

## Orchestration

```bash
salt-run state.orchestrate orch.k8s-osh-rabbitmq pillar='{"k8s": "<minion>"}'
```

That applies `formulas.osh-rabbitmq.configure` on the named minion. `init.sls` only includes that file, so `formulas.osh-rabbitmq` is the same set of states. Apply this before the service charts. They will not create the broker.

## Pillar

```yaml
osh:
  rabbitmq_admin: ...
  rabbitmq: {}          # chart values; --set wins for the rabbitmq user
```

`readme.md` in this directory is stale. It documents `osh_values:rabbitmq` and `keep_values_file: true`. The state reads `osh:rabbitmq` and does not keep the values file.
