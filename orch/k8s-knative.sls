# Knative Serving 1.21 for Run:ai standard inference, with net-gateway-api
# pointed at the existing Traefik Gateway. Not Kourier, not HAProxy.
#
#   salt-run state.orchestrate orch.k8s-knative pillar='{"k8s": "master-rsc-0"}'

{% set k8s = salt['pillar.get']('k8s') %}

deploy_knative:
  salt.state:
    - tgt: {{ k8s }}
    - sls:
      - formulas.common.k8s-knative
