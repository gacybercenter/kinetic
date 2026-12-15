# neutron Formula

Deploys OpenStack Neutron with the OpenStack-Helm chart and publishes the API on the external Gateway. This is not `formulas/neutron/old`. That path installs the apt packages and writes `/etc/neutron`. It is unused. `formulas/network` still mounts one file from that tree, `files/taas_rootwrap_filter`.

Pillar is under `osh`. There is no `pillar.example` in this directory.

## What it does

1. Includes the OpenStack-Helm repo state (`formulas/osh-helm-repos`), which installs the `osh` Helm plugin and adds `openstack-helm`.
2. Creates HTTPRoute `neutron-route` in `openstack`. It attaches to Gateway `traefik-external` in `ingress`, listener `websecure-ext`, and sends `/` to Service `neutron-server` port 9696.
3. Installs release `neutron` from chart `openstack-helm/neutron` in `openstack`. No chart version is pinned. Chart values are `osh:neutron:values`. The `--set` flags below override that dict. The values file is kept. `wait` is false, so the state returns when Helm accepts the release, not when the pods are Ready. The timeout and interval are set and unused.

`install.sls` is empty. `init.sls` includes `configure.sls`.

TLS terminates on the Gateway listener. This formula does not create the certificate. The Gateway and listener have to exist before the route is useful. The route is created before the Helm release.

The chart registers Neutron in Keystone. This formula does not create service or endpoint objects itself. The OVS agent and the rest of the networking pods come from `osh:neutron:values`, not from extra states here.

## Orchestration

```bash
salt-run state.orchestrate orch.k8s-osh-neutron pillar='{"k8s": "<minion>"}'
```

That applies `formulas.neutron` on the named minion.

`orch.k8s-osh-compute-kit` applies it after Nova. Open vSwitch, Libvirt, and Placement are earlier steps in that file. `orch.k8s-osh-libvirt` says this formula is included from Libvirt and that no standalone Neutron orchestration exists. Neither is true. Libvirt does not include this formula, and `orch/k8s-osh-neutron.sls` is the standalone file.

MariaDB, RabbitMQ, and Keystone are not installed here.

## Pillar

`osh:neutron_ingress:hosts` is required. It is not under `osh:neutron`. Each entry is a hostname string, or a dict with a `host` key. Both shapes are flattened to the HTTPRoute `hostnames` list. A missing key fails the render before any state runs.

```yaml
osh:
  mariadb_admin: ...
  rabbitmq_admin: ...
  osh_users:
    admin: ...                      # Keystone admin password
  neutron_ingress:
    hosts:
      - neutron.rsc.gacyberrange.org
  neutron_users:
    neutron: ...                    # db, rabbitmq, and Keystone user neutron
    neutron_nova: ...
    neutron_placement: ...
    neutron_designate: ...
    neutron_ironic: ...
    neutron_test: ...
  neutron:
    values:                         # chart values; --set wins over this dict
```

Usernames are fixed in the state, not read from pillar: MariaDB admin `root`, database user `neutron`, RabbitMQ admin `rabbitmq`, RabbitMQ user `neutron`. Keystone usernames are also fixed: `neutron`, `neutron_nova`, `neutron_placement`, `neutron_designate`, `neutron_ironic`, `neutron_test`. Only the passwords come from `osh:neutron_users`. The Keystone admin username is left to the chart values.
