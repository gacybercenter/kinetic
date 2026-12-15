# nova Formula

Deploys OpenStack Nova with the OpenStack-Helm chart and publishes the compute API and the SPICE console. This is not `formulas/old/nova`. That path writes `/etc/nova/nova.conf`. It is unused.

`pillar.example` is the chart's own values file, not the kinetic wrapper. The formula reads `osh:nova:values`. Paste or trim `pillar.example` into that key.

## What it does

1. Includes the OpenStack-Helm repo state (`formulas/osh-helm-repos`), which installs the `osh` Helm plugin and adds `openstack-helm`.
2. Creates HTTPRoute `nova-route` in `openstack`. It attaches to Gateway `traefik-external` in `ingress`, listener `websecure-ext`, and sends `/` to Service `nova-api` port 8774.
3. Creates Traefik Middleware `force-spice-https-proto` in `openstack`. It sets `X-Forwarded-Proto: https`. spiceproxy sees the Gateway connection as HTTP and would return `ws://`. The browser is on TLS and needs `wss://`.
4. Creates HTTPRoute `console-route` in `openstack`. It attaches to Gateway `traefik-internal`, listener `websecure`, applies that middleware, and sends `/` to Service `nova-spiceproxy` port 6082. The console is internal. The compute API is external.
5. Deletes every Job in `openstack` labeled `application=nova`. Job pod templates are immutable. Helm cannot patch `nova-cell-setup`, `db-sync`, `db-init`, or the Keystone jobs once values change, and every apply sends values. Deployments and DaemonSets are not Jobs, so `nova-api` and `nova-compute` stay up.
6. Installs release `nova` from chart `openstack-helm/nova` in `openstack`. No chart version is pinned. Chart values are `osh:nova:values`. The `--set` flags below override that dict. The values file is kept. `wait` is false, so the state returns when Helm accepts the release, not when the pods are Ready.

`install.sls` is empty. `init.sls` includes `configure.sls`.

TLS terminates on the Gateway listeners. This formula does not create the certificates. Both Gateways have to exist before the routes are useful. Both routes, and the Job delete, run before the Helm release.

The chart registers Nova in Keystone. This formula does not create service or endpoint objects itself.

## Orchestration

```bash
salt-run state.orchestrate orch.k8s-osh-nova pillar='{"k8s": "<minion>"}'
```

That applies `formulas.nova` alone. Use it for a route, middleware, or chart change without the rest of the compute kit.

`orch.k8s-osh-compute-kit` applies Nova after Placement and before Neutron. Open vSwitch and Libvirt are earlier steps in that file.

MariaDB, RabbitMQ, Keystone, and the Ceph secret are not installed here.

## Pillar

`osh:nova_ingress:hosts` and `osh:console_ingress:hosts` are required. They are not under `osh:nova`. Each entry is a hostname string, or a dict with a `host` key. Both shapes are flattened to that route's `hostnames` list. A missing key fails the render before any state runs.

```yaml
osh:
  mariadb_admin: ...
  rabbitmq_admin: ...
  libvirt_ceph_secret: ...       # conf.ceph.cinder.secret_uuid and conf.nova.libvirt.rbd_secret_uuid
  osh_users:
    admin: ...                   # Keystone admin password
  nova_ingress:
    hosts:
      - nova.rsc.gacyberrange.org
  console_ingress:
    hosts:
      - console.rsc.gacyberrange.org
  nova_users:
    nova: ...                    # db (api, cell0, cell1), rabbitmq, and Keystone user nova
    nova_service_user: ...
    nova_neutron: ...
    nova_ironic: ...
    nova_placement: ...
    nova_cinder: ...
    nova-test: ...               # hyphen, matching the chart username
  nova:
    values:                      # chart values; see pillar.example. --set wins.
```

Usernames are fixed in the state, not read from pillar: MariaDB admin `root`, database user `nova` on `oslo_db`, `oslo_db_cell0`, and `oslo_db_cell1`, RabbitMQ admin `rabbitmq`, RabbitMQ user `nova`. Keystone usernames are also fixed: `nova`, `nova_service_user`, `nova_neutron`, `nova_ironic`, `nova_placement`, `nova_cinder`, `nova-test`. Only the passwords come from `osh:nova_users`. The Keystone admin username is left to the chart values.
