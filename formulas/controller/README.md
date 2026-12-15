# controller Formula

Prepares a KVM host that virtual_prep then uses to boot other minions. There is no `init.sls`. Highstate applies `configure.sls` when the minion id starts with a host type whose role is `controller`.

`top.sls` takes the first `-` field of the minion id, looks up `hosts:<type>:role` (defaulting to that field), and applies `formulas/<role>/configure`. A minion named `controller-<uuid>` with `hosts:controller:role: controller` gets this formula. `configure.sls` then includes `formulas/<role>/install`, which is this directory's `install.sls` only when the role grain is `controller`.

## What it does

1. Installs qemu, libvirt, guestfs, mdadm, xfsprogs, haveged, genisoimage, and virtualbmc. `libvirt-python` is installed with `salt-pip`.
2. Builds `/kvm` from `hosts:<grain type>:kvm_disk_config`. The grain is `type`, not `role`.
3. Creates `/kvm/images` and `/kvm/vms`, owned by `libvirt-qemu:kvm`, and defines a libvirt directory pool named `vms` on `/kvm/vms`.
4. Adds an AppArmor abstraction so libvirt-qemu may read and write `/kvm/vms/**`, and reloads AppArmor.
5. Builds base images from pillar `images` and points `<os>-latest` at the raw file.
6. Starts haveged. Authorizes `hosts:controller:ssh_cert` for the `ubuntu` user. The private-key file state below that is commented out.

`orch/states/virtual_prep.sls` is not part of this formula. `orch/deploy.sls` runs it on the controller named in the target when `style` is `virtual`. It copies `<os>-latest` to `/kvm/vms/<hostname>/disk0.raw`, resizes it, renders `files/common.xml`, `files/common.metadata`, and `files/common.userdata`, builds a `cidata` ISO, and runs `virsh create`. The guest cloud-init script installs a Salt minion and reboots.

## Disk

`kvm_disk_config.type` selects the layout. `members` is the device list.

| type | result |
| --- | --- |
| contains `raid` | RAID on `members`, level is the text after `raid` (`raid1` is level `1`). Chunk 512. PV, `kvm_vg`, `kvm_lv` at 100%FREE, XFS, mounted at `/kvm`. |
| contains `standard`, first member is not `rootfs` | Same LVM and XFS on that one device. No RAID. |
| `standard` and first member is `rootfs` | `/kvm` is a directory on the root filesystem. No LVM. |

A type that matches neither branch leaves `/kvm` uncreated. The image directories then fail their require.

The `rootfs` branch is missing the state-function colon:

```yaml
/kvm:
  file.directory
```

Salt will not load that render. The other two branches are valid. `pillar.example` for bare metal uses `type: standard` and `members: [rootfs]`, which is this broken branch.

XFS is created only when `disk.fstype` does not already report xfs. A second run does not wipe the volume.

## Images

`images` is a dict keyed by the filename stem. Each value needs `type` and `name`.

`virt-builder` runs in `/kvm/images` and writes `<key>.raw`. It requests 4 vCPU and 4096M, relabels SELinux, installs `cloud-init` and `cloud-utils-growpart`, and removes `firewalld`. The state is skipped when that raw file already exists.

`url` downloads to `<key>.original` with `skip_verify: True`, then `qemu-img convert` writes `<key>.raw`. The convert is skipped when the raw file exists.

Either type then runs `virt-sysprep` to truncate `/etc/machine-id`, only when the create state changed, and symlinks `/kvm/images/<key>-latest` to the raw file. virtual_prep copies `hosts:<type>:os` plus `-latest`, so that key has to match an `images` key.

## Pillar

```yaml
hosts:
  controller:
    role: controller
    ram: 8388608          # KiB, written into the domain XML
    cpu: 4
    disk: 40G             # qemu-img resize argument
    os: ubuntu2204-amd64  # images key, not a distro name by itself
    ssh_cert: ssh-ed25519 AAAA...
    ssh_enc: ed25519
    kvm_disk_config:
      type: raid1
      members:
        - /dev/sdb
        - /dev/sdc
    networks:
      management:
        interfaces: [ens3]   # slot is the text after 'ens'
images:
  ubuntu2204-amd64:
    type: virt-builder
    name: ubuntu-22.04
```

virtual_prep also reads `salt:record`, `salt:bootstrap_url`, and `salt:version` (default `latest`). The domain XML bridges each network to `<network>_br` and builds a MAC with `generate.mac`. The interface slot is `interfaces[0]` with the `ens` prefix stripped. A name that does not start with `ens` fails that render.

`hosts:<type>` is the guest type (`controller`, `compute`, and so on). `hosts:controller:ssh_cert` is always the hypervisor key, even when this formula runs for another grain type that still has role `controller`.
