{% set k8s = salt['pillar.get']('k8s') %}
deploy_osh_nova:
  salt.state:
    - tgt: {{ k8s }}
    - sls:
      - formulas.nova
