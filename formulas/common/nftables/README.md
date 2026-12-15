# nftables Formula

Installs nftables, removes firewalld, and opens the OpenStack public API ports from `networking:subnets:public`. There is no `init.sls`. The SLS id is `formulas/common/nftables/nftables`. `formulas/common/networking.sls` includes it. There is no orchestration file.

## What it does

1. Installs `nftables` and enables the service.
2. Removes `firewalld`.
3. Loads `/etc/nftables.conf` with `nft -f` unless `nft list table inet filter` already contains the string `inet`.
4. Adds an accept rule and a drop rule for new TCP connections from `networking:subnets:public`.

The accept rule matches destination ports `53`, `cache:lancache:http_port`, `443`, `9292`, `7480`, `5000`, `8774`, `8778`, `8776`, `9696`, `8004`, `8000`, `9001`, `9517`, and `cache:nexusproxy:port`. Those are the public OpenStack ports (Keystone, Glance, Nova, Placement, Cinder, Neutron, Heat, CloudFormation) plus DNS, HTTPS, the cache, and Ironic. The drop rule is every other new connection from that subnet. Established traffic is not matched.

Each rule is declared twice. `nftables.append` writes it through the Salt module and saves. `openstack_api_cmd` and `public_block_cmd` add the same rule with `nft add rule`. Both pairs skip when the live table listing already contains the public subnet and either `tcp dport` or `drop`. If the module state runs first and the unless matches, the command state is a no-op. If the module state fails, the command state is the one that actually installs the rule. Neither requires `nft_init`. A first run can add a rule before the table exists.

A later apply does not update the port list. The `unless` only checks that some rule for that source exists. Changing `lancache` or `nexusproxy` ports leaves the old rule in place.

`networking:subnets:public`, `cache:lancache:http_port`, and `cache:nexusproxy:port` are required. A missing key fails the render.

## Apply

```bash
salt '<minion>' state.apply formulas.common.nftables.nftables
```

`formulas/common/networking` includes this file and then removes ifupdown and disables NetworkManager. That file has states with no colon after `pkg.removed` and `pkg.installed`, so a highstate that includes it may not load.

## Pillar

```yaml
networking:
  subnets:
    public: 10.150.1.0/24
cache:
  lancache:
    http_port: 80
  nexusproxy:
    port: 8081
```
