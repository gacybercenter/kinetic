# osh-placement Formula

Deploys OpenStack Placement with the OpenStack-Helm chart and publishes the API on the external Gateway. There is no `formulas/placement` package path and no standalone orchestration file.

`install.sls` is empty. `init.sls` includes `configure.sls`.

## What it does

1. Includes the OpenStack-Helm repo state (`formulas/osh-helm-repos`), which installs the `osh` Helm plugin and adds `openstack-helm`.
2. Creates HTTPRoute `placement-route` in `openstack`. It attaches to Gateway `traefik-external` in `ingress`, listener `websecure-ext`, and sends `/` to Service `placement-api` port 8778.
3. Installs release `placement` from chart `openstack-helm/placement` in namespace `openstack`. No chart version is pinned. Chart values are `osh:placement:values`. The `--set` flags below override that dict. The values file is kept. Helm waits, with a 300s timeout and a 10s interval. `wait` is left at the default, true.

TLS terminates on the Gateway listener. This formula does not create the certificate. The Gateway and listener have to exist before the route is useful. The route is created before the Helm release.

The chart registers Placement in Keystone. This formula does not create service or endpoint objects itself. No RabbitMQ user is injected. Placement does not take one here.

## Orchestration

There is no `orch/k8s-osh-placement.sls`. Apply it directly, or as part of the compute kit:

```bash
salt '<minion>' state.apply formulas.osh-placement
salt-run state.orchestrate orch.k8s-osh-compute-kit pillar='{"k8s": "<minion>"}'
```

The compute kit applies Placement after Libvirt and before Nova. Nova's Keystone user `nova_placement` is a different account. It is not created here.

MariaDB and Keystone are not installed here.

## Pillar

`osh:placement_ingress:hosts` is required. It is not under `osh:placement`. Each entry is a hostname string, or a dict with a `host` key. Both shapes are flattened to the HTTPRoute `hostnames` list. A missing key fails the render before any state runs.

```yaml
osh:
  mariadb_admin: ...
  osh_users:
    admin: ...                 # Keystone admin password
  placement_ingress:
    hosts:
      - placement.rsc.gacyberrange.org
  placement_users:
    placement: ...             # db user placement, and Keystone user placement
  placement:
    values:                    # chart values; --set wins over this dict
```

Usernames are fixed in the state, not read from pillar: MariaDB admin `root`, database user `placement`, Keystone user `placement`. Only the passwords come from pillar. The Keystone admin username is left to the chart values.
