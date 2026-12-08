# Implements: 800-171 3.14.6
# Suricata IDS on infra nodes, alerts to syslog (already forwarded).
# dry_run defaults true. 3.14.7 LOGIN_ERROR is a different control.

{% set cfg = salt['pillar.get']('ids', {}) %}
{% if cfg.get('enabled', False) %}

{% if not cfg.get('dry_run', True) %}
suricata_package:
  pkg.installed:
    - name: suricata

suricata_service:
  service.running:
    - name: suricata
    - enable: True
    - require:
      - pkg: suricata_package
{% else %}
ids_dry_run:
  test.nop:
    - name: "3.14.6 dry_run: set ids:dry_run false after G2 before suricata starts"
{% endif %}

{% endif %}
