# runai Formula

Deploys the NVIDIA GPU Operator, Knative Serving, kube-prometheus-stack, and the Run:ai control plane and cluster charts. `init.sls` includes all three. Applying `formulas.runai` is not a Run:ai-only install.

`install.sls` is a nop so the include is not whitespace-only. The chart work is in `configure.sls`. Knative is documented in `formulas/common/k8s-knative/README.md`. The cluster chart waits on `knative_ready`.

`orch/k8s-runai.sls` still says it deploys the GPU Operator. The state id is `deploy_gpu_runai`. It applies this formula.

## What it does

1. Adds the NGC Helm repo `runai` (`https://helm.ngc.nvidia.com/nvidia/runai`, user `$oauthtoken`, password `res-k8s:gpu:runai:ngc_api_key`).
2. Installs kube-prometheus-stack. CRDs are applied with `kubectl apply --server-side` before the release, and the release sets `crds.enabled=false` so Helm does not fight that apply. `prometheus.prometheusSpec.maximumStartupDurationSeconds` is forced to 600. The nil selector flags are forced false so Prometheus scrapes Run:ai monitors that do not carry this release's labels.
3. Creates the Run:ai namespace (default `runai`).
4. Copies `ca.crt` from ConfigMap `res-k8s:rsc-cert-ca:name` (default `rsc-cert-ca`) in that namespace into Secret `runai-ca-cert` key `runai-ca.pem`. A missing chain fails the state. The cluster pre-install hook reads that secret only when `global.customCA.enabled=true`, which this formula sets on the cluster release.
5. Creates docker-registry Secret `runai-reg-creds` for `nvcr.io` and `https://nvcr.io`. A missing NGC key fails the state.
6. Creates the control-plane admin Secret from `res-k8s:gpu:runai:admin_account`. A missing name or pass fails the state.
7. Creates HTTPRoutes from `res-k8s:gpu:runai:gateway:routes` on Gateway `traefik-internal` in `ingress`, section `websecure`. A route with `websocket: true` gets Traefik Middleware `websocket-headers` in that route's namespace. Routes are skipped entirely when `values.controlPlane.global.gatewayAPI.enabled` is true. The chart then owns them, and both sets fight the Gateway.
8. Installs the control-plane chart (`runai/control-plane`, release `runai-backend`) from `res-k8s:gpu:runai:values:controlPlane`. Helm waits, up to 900s. The routes are required first, because the upgrade probes the public URL.
9. Polls the Management API, registers the cluster, and writes `/var/cache/kinetic/runai-cluster-connect.yaml` with `cluster.uid` and a bootstrap token. The token expires in about two hours and is not printed. The API client secret is read from a pillar key, not rendered into the state.
10. Grants LDAP/Keycloak group `admins` the Run:ai role `System administrator` on this cluster. The role id is looked up. The cluster must already be registered.
11. Installs the cluster chart (`runai/runai-cluster`, release `runai-cluster`) from `res-k8s:gpu:runai:values:cluster`. `name`, `version`, `chart`, `release`, and `api` are omitted from the values file. The connect file from step 9 is a second values file. `global.customCA.enabled=true` is set. `wait` is false.
12. Registers Keycloak client `runai-broker` in realm `rsc` as a public client with PKCE forced off, plus an OIDC group-membership mapper. `full.path` is false so the claim value is `admins`, which is what the access rule matches.

A missing control-plane values dict, cluster values dict, API client, or broker client fails that one state instead of installing a half-configured release.

## Orchestration

```bash
salt-run state.orchestrate orch.k8s-runai pillar='{"k8s": "<minion>"}'
```

GPU Operator, Knative, Prometheus, and both Run:ai charts run in that one apply. Keycloak and the Traefik Gateways are not installed here. The broker client fails if Keycloak is down. Knative inference still needs `res-k8s:knative:domain` or the cluster chart waits on a failed `knative_ready`.

## Pillar

```yaml
res-k8s:
  rsc-cert-ca:
    name: rsc-cert-ca
  knative:
    domain: runai.int.rsc.gacyberrange.org
  gpu:
    runai:
      ngc_api_key: ...
      namespace: runai
      controlplane_version: ...
      admin_account:
        name: admin
        pass: ...
      gateway:
        name: traefik-internal
        namespace: ingress
        section: websecure
        routes:
          - name: runai-ui
            service: runai-backend
            port: 80
            hostnames: [runai.int.rsc.gacyberrange.org]
            websocket: true
      prometheus:
        version: ...          # pins CRDs and the operator chart
        namespace: monitoring
        values: {}
      oidc_client:
        runai:
          client_id: runai-broker
          realm: rsc
          redirect_uris: []
          secret: ...         # sent even though the client is public
      values:
        controlPlane:        # chart values. global.domain is also the API URL.
          global:
            domain: runai.int.rsc.gacyberrange.org
            gatewayAPI:
              enabled: false
        cluster:
          name: rsc
          version: ...
          chart: runai/runai-cluster
          release: runai-cluster
          api:
            client_id: ...
            client_secret: ...   # pillar path, not copied into the highstate
```

`values.cluster.api` is the location the state looks at first. `res-k8s:gpu:runai:api` is the fallback. `gateway.routes` used to live at `httproutes` or `gateway_name`. Those keys still work. New pillar should use `gateway`.
