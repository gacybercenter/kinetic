# Orchestration script to deploy the Bindy DNS operator on a targeted
# Kubernetes minion. This script uses the k8s pillar value to target the
# minion where the installation should occur.

{% set k8s = salt['pillar.get']('k8s') %}

deploy_dns_records:
  salt.state:
    - tgt: {{ k8s }}
    - sls:
      - formulas.bind.prov
