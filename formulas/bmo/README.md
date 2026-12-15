# bmo Formula

Installs VirtualBMC, the MariaDB operator, cert-manager, and the Ironic standalone operator, then creates a MariaDB, an nginx-ingress release, a local image server, and one BareMetalHost per `bmh` entry. Ironic itself is an `ironic.metal3.io/v1alpha1` `Ironic` custom resource. There is no orchestration file.

`init.sls` includes `install.sls` only. `state.apply formulas.bmo` does not create the Ironic CR or any BareMetalHost. That is `configure.sls`.

`configure_tmp.sls` is not included. Do not apply it. It still calls `virt.*`.

The checked-in examples are stale. `bmh_pillar.example` and `files/bmh-pillar-example.sls` do not match the keys `configure.sls` reads. `readme.md` described a kustomize install that is not in these files.

## What install does

`install.sls` includes `k8s-certmanager/install` (releases only, no issuers), `vbmc`, `k8s-mariadb`, and `ironic-operator`. The Ironic operator include pulls `configure.sls`, which clones `ironic-standalone-operator` and applies it. Those formulas have their own pillar.

Then, in `pillar['bmo_namespace']`:

1. Creates the namespace with `kubectl create ns` unless `kubectl get ns` output contains that string. A substring match skips creation.
2. Creates `ironic_db_dir` owned by `999:999` and a local-storage PV/PVC for that path. The MariaDB module ignores `pvc_name` and lets the operator create its own claim. This directory and PV are not mounted by `ironic-mariadb`.
3. Creates MariaDB instance `ironic-mariadb` (`mariadb:10.6`, 5Gi, `local-storage`, 1 replica). Root password is `ironic_password`. Root host access is hardcoded to `192.168.1.41`, not `%`.
4. Creates database `ironic` (`utf8` / `utf8_general_ci`, `cleanup_policy: Delete`).
5. Creates a DB user. The name is `pillar['ironic-user']` if that key exists, otherwise `ironic_username`. The password is `ironic_user_password` if set, otherwise the root password. The Secret is `ironic-user`. The user is not required to exist before the database state, and the database state is not required before the user state.
6. Writes `/tmp/ingress-values.yaml` and installs chart `ingress-nginx/ingress-nginx` as release `nginx-ingress`. The repo added here is named `nginx-ingress`, not `ingress-nginx`. `helm release_present` will not find the chart unless that repo name already exists. The `unless` greps `helm list` for `nginx-ingress`. If that matches, the release is not updated, including when the values file changes. The values file points at ConfigMap `baremetal-operator-system/tcp-services`, which nothing creates, and sets `loadBalancerIP` to `ironic_endpoint_ip` with class `kube-vip.io/kube-vip-class`.
7. Clones `metal3-io/baremetal-operator` at `bmo_version` into `script_dir`. The `unless` is `-f <script_dir>`, which is not a command, so it never skips. If the target already exists and is not that clone, `git.cloned` fails.
8. `create_ironic_image_dir` creates `ironic_db_dir` again, not `ironic_image_dir`. `ensure_image_storage` then points a PV at `ironic_image_dir`. That state fails unless the directory already exists. The image server does not use this PV. `k8s.image_server_present` creates its own PVC, `ironic-images-pvc`.
9. Runs an image server as a LoadBalancer. The listen port is hardcoded to `6182`. The external IP is hardcoded to `10.150.1.41`. It does not require the image PV state.

`install_dependencies` declares both `pkg.installed` and `cmd.run` under one state id. Salt rejects that (`Too many functions declared`). The SLS does not compile, so the kustomize download never runs. Packages that would have been installed: `kubectl`, `curl`, `apache2-utils`, `golang`, `libvirt-dev`, `pkg-config`. `apache2-utils` and `golang` are unused. `libvirt-python` is installed with `salt-pip`.

`files/service.j2` and `files/ingress.sh.j2` are not referenced.

## What configure does

Writes two files and does not run them:

- `{{ script_dir }}/config/default/ironic.env`
- `{{ script_dir }}/deploy_state.sh`

`deploy_state.sh` calls `/opt/metal3/baremetal-operator/tools/deploy.sh`. That path is not `script_dir`. Nothing executes the script. Ironic is not installed by that deploy path.

`ironic.env` has no `makedirs` and no require on the clone. It can run before `script_dir` exists.

Then:

1. Generates Secret `ironic-tls` (CN `ironic-operator`, 365 days) in `bmo_namespace` if it is missing. An existing secret is left as-is, including after expiry. This is a local self-signed cert, not cert-manager. Requires `formulas/ironic-operator/configure`.
2. Writes Secret `uuids` in namespace `salt` from UUIDs in the `bmh` pillar and, if the secret changes, restarts Deployment `salt-master`.
3. Creates Ironic CR `ironic` in `bmo_namespace`. API port `6385`, credentials Secret `ironic-api-creds` (username `ironic`, password `ironic_api_password`). Database user is `ironic_username` against host `ironic-mariadb` and Secret `ironic-user`. If `ironic-user` and `ironic_username` differ, the CR user is not the user install created. Keepalived is on; the VIP is `ironic_endpoint_ip`. DHCP range, gateway, and CIDR come from pillar. `serveDNS` is false. DNS is `dns_server`, default `8.8.8.8`. The module hardcodes `imageServerPort: 6180` and `imageServerTLSPort: 6183`. That is not the image server's `6182`.

For each key under `bmh`, the host role is the first `-` segment, lowercased. `compute-133-26` uses `hosts.compute`. A missing `hosts` entry fails the render. Every BMH, Secret, and libvirt object is created in namespace `baremetal-operator-system`, not `bmo_namespace`. If those differ, the hosts are not in the namespace Ironic was installed into.

Per host:

1. Secret `<name>-bmc-auth`. Username is hardcoded `ADMIN`. Password is `bmh[name].bmc.password`, else `ipmi-password`. `bmc.credentialsName` in pillar is ignored.
2. Secret `<name>-network-data` from `hosts[role].interface`, `bootMACAddress`, `network.management_ip`, the management CIDR converted to a dotted netmask, `dhcp-options.mgmt_gateway`, and `dhcp-options.dns`. The template key is `prefix`; the value is a netmask. If the conversion fails, the netmask is `255.255.255.0` regardless of the CIDR. Skipped, and reported success, when the host has no `network` key.
3. Secret `<name>-user-data` from `files/cloudinit.j2`. The `gcr` password hash is `bmh[name].root_password_crypted`. The examples put that hash on `hosts.<role>`, so the password written into cloud-init is empty. The Salt master is hardcoded to `10.150.1.31`. The bootstrap script runs `state.apply /formulas/common/base` and `/formulas/common/networking`. Those are not state ids.
4. BareMetalHost from `files/bmh.j2`. `online`, BMC address, MAC, image checksum, format, URL, and `rootDeviceHints.deviceName` come from that host's pillar. `bootMode` in pillar is ignored; the template always sets `UEFI`. Image URLs in the examples use port `6180`, which neither the image server nor this formula serves. A missing BMH is created. A BMH whose spec differs, or whose status has an error, is replaced; if replace fails and it is in error, it is deleted and recreated. That recreate runs `host_bmc_auth_present` again.

If `hosts[role].style` is `virtual`, it also checks the libvirt URI, starts a `dir` pool `vms` at `/kvm/vms`, creates `<name>_disk0.qcow2` with size `bmh[name].disk`, defines a KVM domain, and runs `vbmc add` on `127.0.0.1`. The domain has no machine type, no firmware, and no boot device. A NIC is added per `hosts[role].networks` entry, bridged to `<network>_br`. Only the `management` NIC gets `bootMACAddress`. `vbmc add` is skipped when `vbmc show <name>` succeeds, so a later password, port, or URI change is not applied. The BMH state does not require the VM or the `vbmc add`. It can be created before either exists.

A physical host still needs `hosts[role].style` and `hosts[role].interface`. It does not need `connection`, `mem`, `cpu`, or `disk`.

## Apply

```bash
salt '<minion>' state.apply formulas.bmo.install
salt '<minion>' state.apply formulas.bmo.configure
```

`configure` includes `install`. Both need the `_states/k8s.py` and `_modules/kinetic-k8s.py` extensions synced to the minion.

Deleting a BareMetalHost and applying `configure` again creates it if it is missing. Nothing in this formula powers the node off, waits for cleaning, or deletes the libvirt domain.

## Pillar

Required to render `install.sls`:

```yaml
bmo_namespace: baremetal-operator-system
bmo_version: release-0.9
script_dir: /opt/metal3/baremetal-operator
ironic_db_dir: /var/lib/ironic-db
ironic_image_dir: /var/lib/ironic-images
ironic_password: <mariadb root>
ironic_username: ironic
ironic_endpoint_ip: 10.150.1.41
```

`ironic-user` overrides `ironic_username` for the database user only. `ironic_user_password` overrides the root password for that user only. Set both to the same value the Ironic CR uses, or the CR and the grant diverge.

`configure.sls` also requires:

```yaml
ironic_interface: enp1s0
ironic_dhcp_start: 10.150.1.50
ironic_dhcp_end: 10.150.1.200
ironic_api_password: <ironic api>
ironicInsecure: "true"
restart_container_certificate_updated: "true"
deploy_args: ""
node_deploy_key: ssh-ed25519 AAAA...
ipmi-password: <bmc>
dns_server: 10.100.10.10
networking:
  subnets:
    management: 10.150.1.0/24
dhcp-options:
  mgmt_gateway: 10.150.1.254
  dns: 10.100.10.10
hosts:
  compute:
    style: physical
    interface: enp97s0f0
  master:
    style: virtual
    interface: ens1
    networks:
      management:
        interfaces: [ens1]
bmh:
  compute-133-26:
    online: true
    uuid: 00000000-0000-0000-0000-000000000001
    bootMACAddress: "aa:bb:cc:dd:ee:01"
    root_password_crypted: "$6$..."
    bmc:
      address: ipmi://10.100.0.85
    image:
      checksum: http://10.150.1.41:6180/images/noble.checksum
      format: qcow2
      url: http://10.150.1.41:6180/images/noble.img
    rootDeviceHints:
      deviceName: /dev/nvme0n1
    network:
      management_ip: 10.150.1.75
  master-rsc-0:
    online: true
    mem: 8192
    cpu: 4
    disk: 64000
    uuid: 00000000-0000-0000-0000-000000000002
    connection: qemu+ssh://ubuntu@10.150.1.20/system
    connection-port: 6230
    bootMACAddress: "aa:bb:cc:dd:ee:02"
    root_password_crypted: "$6$..."
    bmc:
      address: ipmi://127.0.0.1:6230
    image:
      checksum: http://10.150.1.41:6180/images/noble.checksum
      format: qcow2
      url: http://10.150.1.41:6180/images/noble.img
    rootDeviceHints:
      deviceName: /dev/vda
    network:
      management_ip: 10.150.1.80
```

The Ironic operator include also needs `ironic_op_dir`, `ironic_op_release`, and `irso_namespace`.
