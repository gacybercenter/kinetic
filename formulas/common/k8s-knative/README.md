# k8s-knative Formula

Installs Knative Serving for Run:ai standard inference and points it at the Traefik Gateway this cluster already has. It does not install Kourier, HAProxy, Istio, Contour, or Envoy Gateway. Run:ai's documented install is the operator plus Kourier plus HAProxy. This cluster already has Gateway API and Traefik, so the networking extension is `net-gateway-api`.

`init.sls` includes `configure.sls`. `configure.sls` includes `install.sls`. `formulas/runai` includes this formula and the cluster chart waits on `knative_ready`.

Pillar keys and defaults are in `pillar.example`. The one value this cluster sets is `res-k8s:knative:domain`.

## Version

Run:ai 2.26 supports Serving 1.19 through 1.21. OpenShift Serverless is 1.17 and is not this path. Defaults are Serving `knative-v1.21.3` and `net-gateway-api` `knative-v1.21.1`. That extension has no 1.21.3 tag. A version whose minor is outside 19-21 fails `knative_version_supported` before anything is downloaded. The tag has to start with `knative-v1.` and include a patch, or the minor parses as 0 and the state fails.

`net-gateway-api` 1.21.1 was tested against Gateway API v1.4.1 and Istio, Contour, and Envoy Gateway. Traefik is not in that list. `supported-features` is left empty.

## Install

1. Creates namespace `res-k8s:knative:namespace`, default `knative-serving`.
2. Downloads the Serving CRDs, Serving core, Serving HPA, and the `net-gateway-api` release into `/var/cache/kinetic`. Checksums are not verified.
3. Applies each with `kubectl apply --server-side --force-conflicts`. The CRDs are too large for a client-side apply. HPA is the extension Run:ai uses for latency, throughput, and concurrency autoscaling.
4. Scales `controller`, `webhook`, and `autoscaler` to 2 replicas. The operator's `high-availability.replicas` is 2. The YAML bundle leaves them at 1. Activator is owned by its HPA, so the floor is raised with `minReplicas: 2` instead of a Deployment replica.
5. Waits up to 600s for every Deployment in the namespace to be Available.

The `net-gateway-api` bundle resets `config-gateway` to the Istio example. `configure.sls` patches that after the wait.

## Configure

Patches are JSON files under `/var/cache/kinetic`, applied with `kubectl patch --type merge`. Merge does not delete keys. The default `example.com` domain is removed with a JSON patch after the merge, and only when that key is still present.

`config-network` sets the ingress class to `gateway-api.ingress.networking.knative.dev`, turns on cluster domain claims, and sets the domain template and external scheme. External is `{{.Name}}-{{.Namespace}}.{{.Domain}}` and `https`. Cluster-local (`access: cluster-local`) is `{{.Name}}.{{.Namespace}}.{{.Domain}}` and `http`. Do not set `domain_template` in a Jinja pillar. Salt renders the braces.

`config-gateway` points both the external and local gateway entries at the same Gateway. `class` is the GatewayClass (`traefik`), not the Gateway name. `service` is what `net-gateway-api` probes and the address it publishes. Default is `ingress/traefik-internal`. The Helm release is still named `traefik-external`. If no Service exists with the default name, set `gateway.service` to the Service that holds the internal address.

`config-features` enables the podspec flags Run:ai's inference pods need (scheduler name, node selector, GPU tolerations, PVCs, hostNetwork, hostIPC, and the rest of the documented list). `config-autoscaler` sets `enable-scale-to-zero: true`. `config-observability` sends request metrics to `metrics_endpoint`, default `http://prometheus-operated.runai.svc.cluster.local:9090/api/v1/otlp/v1/metrics`. That Service does not exist until the Run:ai cluster chart is installed. Knative still serves if the endpoint is down.

`queue_sidecar_image` is the air-gap override. The default queue-proxy image is on `gcr.io`.

External access without `domain` fails `configure_knative_domain`. Cluster-local uses `svc.cluster.local` if `domain` is empty.

## TLS

Leave `issuer` unset when the `websecure` listener already presents a cert for `*.<domain>`. This cluster's wildcard is that cert. Setting `issuer` mints Certificate `runai-cluster-inference-tls` and appends Secret `runai-cluster-inference-tls-secret` to the listener named `gateway.section` (default `websecure`). The secret is created in the Gateway namespace, not `knative-serving`. Traefik terminates TLS there and picks the cert by SNI. Run:ai's doc puts that secret in `knative-serving` because their path is HAProxy. A missing issuer kind uses `ClusterIssuer`. A domain plus an empty issuer is a no-op, not a failure.

The Gateway must allow routes from `knative-serving` and from every project namespace that will run a Knative Service. `traefik-internal` allows all. HTTPRoute backends stay in the Service namespace, so no ReferenceGrant is required for backends.

Wildcard DNS for the domain has to resolve to that Gateway's address. A second inference wildcard is not required.

## Orchestration

```bash
salt-run state.orchestrate orch.k8s-knative pillar='{"k8s": "master-rsc-0"}'
```

That applies this formula. `orch.k8s-runai` applies it as well, and the Run:ai cluster chart waits on `knative_ready`. A missing domain fails that wait.
