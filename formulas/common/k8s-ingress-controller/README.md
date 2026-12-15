# k8s-ingress-controller Formula

Installs MetalLB and one Traefik release, then creates two Gateway API Gateways and two cert-manager Certificates. It does not install NGINX. `orch/k8s-ingress-controller.sls` still says NGINX. The state id is `deploy_nginx_ingress_controller`.

`init.sls` includes `configure.sls`. `configure.sls` includes `install.sls`. Applying `formulas.common.k8s-ingress-controller` is the whole set. Applying `install.sls` alone fails, because the MetalLB release requires `metallb_namespace`, and that state is in `configure.sls`.

## What it does

1. Includes the Helm binary install, then a `test.nop` that requires that SLS.
2. Adds repos `metallb` (`https://metallb.github.io/metallb`) and `traefik` (`https://traefik.github.io/charts`), then runs `helm repo update`.
3. Creates namespace `metallb_namespace`, default `metallb-system`.
4. Creates two MetalLB pools and L2 advertisements. Each pool is a single address, written as `ip-ip`. Pool names are `lb-pool-internal` and `lb-pool-external`. The advertisement namespace is hardcoded `metallb-system`, not `metallb_namespace`. The `namespace` argument on those states is `unused-namespace`. MetalLB is cluster-scoped.
5. Installs MetalLB release `metallb` from `metallb/metallb` in `metallb_namespace`. No chart values. Helm waits, 300s.
6. Installs one Traefik release, `traefik-external`, from `traefik/traefik` in `traefik_external_namespace`, default `ingress`. Values are `res-k8s:lbs:ingress`. `--set ports.websecure.transport.respondingTimeouts.idleTimeout=3600s` wins over that dict. That key is an entrypoint transport setting, not a Gateway listener field. One hour keeps Run:ai websockets from being closed while idle. The values file is kept. Helm waits, 300s.
7. Creates two cert-manager Certificates in `ingress`, from `res-k8s:certs:external` and `res-k8s:certs:internal`. Secret name is `<name>-secret`. Issuer kind is `ClusterIssuer`. Duration 2160h, renew 360h before expiry. These are not HTTP-01 HTTPRoutes. The issuer has to already exist. External is typically Let's Encrypt. Internal is `cyberrange-ca-issuer` from `formulas/common/k8s-certmanager`.
8. Creates Gateway `traefik-external` in `ingress`, class `traefik`. Address is hardcoded `10.150.1.247`. Listeners `web-ext` port 9080 and `websecure-ext` port 9443. TLS on `websecure-ext` uses Secret `ext-ingress-cert-secret`. Routes from all namespaces are allowed.
9. Creates Gateway `traefik-internal` in `ingress`, class `traefik`. Address is hardcoded `10.150.1.43`. Listeners `web` port 80 and `websecure` port 443. TLS uses Secret `int-ingress-cert-secret`. Routes from all namespaces are allowed.

There is one Traefik Helm release. The second Gateway is a second Gateway object programmed by that same controller. The chart Service is named after the release, `traefik-external`. There is no `traefik-internal` Service unless the chart values create one.

The Gateway addresses are not `res-k8s:lbs:ips`. MetalLB is given those pillar addresses. The Gateways still request the hardcoded ones. If the pillar IPs differ, MetalLB will not hand the Gateway the address in its spec.

The formula does not create GatewayClass `traefik`. The chart does, when the values enable the Gateway API provider. A values dict that leaves the provider off leaves both Gateways unprogrammed.

Other formulas attach routes to these listeners. OpenStack public APIs use `traefik-external` / `websecure-ext`. Consoles, OpenSearch, and Run:ai use `traefik-internal` / `websecure`. Knative probes the Service named in `res-k8s:knative:gateway:service`, default `traefik-internal`, which this formula does not create.

## Orchestration

```bash
salt-run state.orchestrate orch.k8s-ingress-controller pillar='{"k8s": "<minion>"}'
```

That applies this formula on the named minion. cert-manager and its issuers are not installed here.

## Pillar

```yaml
metallb_namespace: metallb-system          # default. Pools ignore this and use metallb-system.
traefik_external_namespace: ingress        # default
res-k8s:
  lbs:
    ips:
      internal: 10.150.1.43                # MetalLB pool only. Gateway address is hardcoded.
      external: 10.150.1.247
    ingress: {}                            # Traefik chart values. idleTimeout --set wins.
  certs:
    external:
      name: ext-ingress-cert
      issuer: letsencrypt-prod
      commonname: example.com
      dns_names:
        - example.com
    internal:
      name: int-ingress-cert
      issuer: cyberrange-ca-issuer
      commonname: internal.example.com
      dns_names:
        - internal.example.com
```

Secret names follow the certificate `name`, plus `-secret`. The Gateways look up `ext-ingress-cert-secret` and `int-ingress-cert-secret`. A different `name` creates a secret the Gateway does not reference.
