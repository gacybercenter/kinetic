# Implements: 800-171 3.11.2
# Weekly vulnerability report for installed packages. debsecan reads the
# Debian/Ubuntu security tracker. dry_run defaults true.
# This is not a substitute for 3.14.1 patching.

{% set cfg = salt['pillar.get']('vulnscan', {}) %}
{% if cfg.get('enabled', False) %}

{% if not cfg.get('dry_run', True) %}
debsecan_package:
  pkg.installed:
    - name: debsecan

vulnscan_schedule:
  schedule.present:
    - function: cmd.run
    - job_args:
      - debsecan --format report
    - days: {{ cfg.get('schedule_days', 7) }}
    - splay: 3600
    - require:
      - pkg: debsecan_package
{% else %}
vulnscan_dry_run:
  test.nop:
    - name: "3.11.2 dry_run: set vulnscan:dry_run false after G2"
{% endif %}

{% endif %}
