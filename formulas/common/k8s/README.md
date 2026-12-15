# k8s Formula

Installs the Kubernetes node packages and the host settings kubeadm expects. It does not run `kubeadm init`, join a node, or install a CNI. Those steps are `orch/k8s-bootstrap.sls` and the CNI formulas.

There is no `init.sls`. Apply `formulas/common/k8s/configure`. That file includes `install.sls`. `install.sls` includes `formulas/common/helm`, so the Helm binary is installed on the same minion.

The module that the `k8s.*` states call is documented in `docs/kinetic-k8s.md`. This formula does not call those states.

## What it does

1. Adds the Kubernetes and CRI-O apt repos from pillar and installs their GPG keys.
2. Installs `kubelet`, `kubeadm`, and `kubectl` with `hold: True`, so a later `apt upgrade` does not move them. Also installs `cri-o`, `containerd`, and the usual apt helpers (`ca-certificates`, `curl`, `apt-transport-https`, `gpg`, `make`).
3. Writes `/etc/modules-load.d/k8s.conf` with `overlay` and `br_netfilter`.
4. Writes `/etc/sysctl.d/k8s.conf` with bridge netfilter and `net.ipv4.ip_forward = 1`.
5. Renders `files/registries.conf.j2` to `/etc/containers/registries.conf.d/crio.conf` and restarts `cri-o` when that file changes.
6. Enables and starts `containerd`. The state id is `containerd-service.dead`. The state is `service.running`. Both runtimes are left running. CRI-O is the one this formula configures.
7. Applies each entry in `k8s_sysctl` with `sysctl.present`, and loads each name in `k8s_modules` with `kmod.present`.

The file writes do not load the modules or apply the sysctl file themselves. Steps 3 and 4 are the on-disk config. Step 7 is what actually loads them, and only for the names in those two pillar lists. If `k8s_modules` omits `overlay` or `br_netfilter`, the file lists them and they stay unloaded until the next boot, and only if something reads `/etc/modules-load.d`.

## Registry mirror

`registries.conf.j2` marks every name in `res-k8s:registry:cache` insecure and mirrors it to `res-k8s:registry:local` port 3143, also insecure. `unqualified-search-registries` is set to the same `cache` value. That key is a list in the loop below it. A list rendered into that scalar is not a valid registries.conf value. Use one registry name if unqualified search has to parse.

## Orchestration

`orch/k8s-bootstrap.sls` applies `formulas/common/k8s/configure` on the first node in `res-k8s:k8s_nodes` whose pillar has `k8s_control_plane: true`. It then pulls kube-vip with containerd. The rest of cluster bootstrap is in that file, not here.

```bash
salt '<minion>' state.apply formulas.common.k8s.configure
```

## Pillar

`k8s_repo`, `k8s_source_file`, `k8s_gpg_key`, `crio_repo`, `crio_source_file`, `crio_gpg_key`, `k8s_sysctl`, `k8s_modules`, and `res-k8s:registry` are all read with `pillar['...']`. A missing key fails the render.

```yaml
k8s_repo: deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] https://pkgs.k8s.io/core:/stable:/v1.32/deb/ /
k8s_source_file: /etc/apt/sources.list.d/kubernetes.list
k8s_gpg_key: https://pkgs.k8s.io/core:/stable:/v1.32/deb/Release.key
crio_repo: ...
crio_source_file: /etc/apt/sources.list.d/cri-o.list
crio_gpg_key: ...
k8s_sysctl:
  - name: net.ipv4.ip_forward
    value: "1"
k8s_modules:
  - overlay
  - br_netfilter
res-k8s:
  registry:
    cache:
      - docker.io
    local: registry.example
```
