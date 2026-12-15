{# Knative Serving for NVIDIA Run:ai standard inference, plus the Gateway
   API network extension. Run:ai 2.26 supports Serving 1.19 through 1.21
   (OpenShift Serverless is 1.17 and is not this path). Serving 1.21.3 is
   the newest patch in that range. net-gateway-api has no 1.21.3 tag; 1.21.1
   is the matching release. It was tested against Gateway API v1.4.1 and
   Istio, Contour, and Envoy Gateway, not Traefik.

   Run:ai's own install is the operator, Kourier, and an HAProxy Ingress.
   This cluster already has Gateway API and Traefik. Do not install Kourier,
   Istio, Contour, Envoy Gateway, or HAProxy. configure.sls points
   net-gateway-api at the existing Gateway and applies the same Serving
   config Run:ai puts on the KnativeServing CR.

   serving-hpa is the optional extension Run:ai needs for latency,
   throughput, and concurrency autoscaling. Server-side apply: the CRDs
   are too large for last-applied-configuration. #}
{% set knative = salt['pillar.get']('res-k8s:knative', {}) %}
{% set knative_version = knative.get('version', 'knative-v1.21.3') %}
{% set net_gw_version = knative.get('net_gateway_api_version', 'knative-v1.21.1') %}
{% set knative_ns = knative.get('namespace', 'knative-serving') %}
{% set cache = '/var/cache/kinetic' %}
{% set crds = cache ~ '/knative-' ~ knative_version ~ '-serving-crds.yaml' %}
{% set core = cache ~ '/knative-' ~ knative_version ~ '-serving-core.yaml' %}
{% set hpa = cache ~ '/knative-' ~ knative_version ~ '-serving-hpa.yaml' %}
{% set net_gw = cache ~ '/knative-' ~ net_gw_version ~ '-net-gateway-api.yaml' %}
{% set serving_minor = (knative_version.split('.')[1] | int) if knative_version.startswith('knative-v1.') and (knative_version.split('.') | length) > 2 else 0 %}
{% set net_gw_minor = (net_gw_version.split('.')[1] | int) if net_gw_version.startswith('knative-v1.') and (net_gw_version.split('.') | length) > 2 else 0 %}
{% set serving_ok = serving_minor >= 19 and serving_minor <= 21 %}
{% set net_gw_ok = net_gw_minor >= 19 and net_gw_minor <= 21 %}

{% if serving_ok and net_gw_ok %}
knative_version_supported:
  test.nop:
    - name: {{ knative_version }}
    - comment: "Serving {{ knative_version }} and net-gateway-api {{ net_gw_version }} are inside the Run:ai 1.19-1.21 window."
{% else %}
knative_version_supported:
  test.fail_without_changes:
    - name: {{ knative_version }}
    - comment: "Run:ai 2.26 supports Knative Serving 1.19-1.21. res-k8s:knative:version is {{ knative_version }} and res-k8s:knative:net_gateway_api_version is {{ net_gw_version }}. Defaults are knative-v1.21.3 and knative-v1.21.1."
{% endif %}

ensure_knative_namespace:
  k8s.namespace_present:
    - namespace: {{ knative_ns }}
    - require:
      - test: knative_version_supported

knative_serving_crds:
  file.managed:
    - name: {{ crds }}
    - source: https://github.com/knative/serving/releases/download/{{ knative_version }}/serving-crds.yaml
    - skip_verify: True
    - makedirs: True
    - mode: 644
    - require:
      - test: knative_version_supported

knative_serving_core:
  file.managed:
    - name: {{ core }}
    - source: https://github.com/knative/serving/releases/download/{{ knative_version }}/serving-core.yaml
    - skip_verify: True
    - makedirs: True
    - mode: 644
    - require:
      - test: knative_version_supported

knative_serving_hpa:
  file.managed:
    - name: {{ hpa }}
    - source: https://github.com/knative/serving/releases/download/{{ knative_version }}/serving-hpa.yaml
    - skip_verify: True
    - makedirs: True
    - mode: 644
    - require:
      - test: knative_version_supported

{# Release bundle ships the controller and an Istio-shaped config-gateway.
   configure.sls patches that ConfigMap after this apply. #}
knative_net_gateway_api:
  file.managed:
    - name: {{ net_gw }}
    - source: https://github.com/knative-extensions/net-gateway-api/releases/download/{{ net_gw_version }}/release.yaml
    - skip_verify: True
    - makedirs: True
    - mode: 644
    - require:
      - test: knative_version_supported

install_knative_serving_crds:
  cmd.run:
    - name: kubectl apply --server-side --force-conflicts -f {{ crds }}
    - require:
      - k8s: ensure_knative_namespace
      - file: knative_serving_crds

install_knative_serving_core:
  cmd.run:
    - name: kubectl apply --server-side --force-conflicts -f {{ core }}
    - require:
      - cmd: install_knative_serving_crds
      - file: knative_serving_core

install_knative_serving_hpa:
  cmd.run:
    - name: kubectl apply --server-side --force-conflicts -f {{ hpa }}
    - require:
      - cmd: install_knative_serving_core
      - file: knative_serving_hpa

install_knative_net_gateway_api:
  cmd.run:
    - name: kubectl apply --server-side --force-conflicts -f {{ net_gw }}
    - require:
      - cmd: install_knative_serving_core
      - file: knative_net_gateway_api

{# Operator high-availability.replicas is 2. YAML install leaves controller,
   webhook, and autoscaler at 1. Activator is scaled by its HPA, so raise
   the floor there instead of fighting the HPA with a Deployment replica. #}
scale_knative_ha:
  cmd.run:
    - name: kubectl scale deployment/controller deployment/webhook deployment/autoscaler -n {{ knative_ns }} --replicas=2
    - unless: test "$(kubectl get deploy controller -n {{ knative_ns }} -o jsonpath='{.spec.replicas}')" = 2 && test "$(kubectl get deploy webhook -n {{ knative_ns }} -o jsonpath='{.spec.replicas}')" = 2 && test "$(kubectl get deploy autoscaler -n {{ knative_ns }} -o jsonpath='{.spec.replicas}')" = 2
    - require:
      - cmd: install_knative_serving_core

scale_knative_activator:
  cmd.run:
    - name: kubectl patch hpa activator -n {{ knative_ns }} --type merge -p '{"spec":{"minReplicas":2}}'
    - unless: test "$(kubectl get hpa activator -n {{ knative_ns }} -o jsonpath='{.spec.minReplicas}')" = 2
    - require:
      - cmd: install_knative_serving_core

wait_knative:
  cmd.run:
    - name: kubectl wait --for=condition=available --timeout=600s -n {{ knative_ns }} deployment --all
    - require:
      - cmd: install_knative_net_gateway_api
      - cmd: install_knative_serving_hpa
      - cmd: scale_knative_ha
      - cmd: scale_knative_activator
