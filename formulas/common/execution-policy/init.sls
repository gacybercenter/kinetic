# Implements: 800-171 3.4.8 3.4.9
# Deny-by-exception: software on infra nodes is the Salt-applied package set.
# The policy file is always written. The package snapshot and weekly diff
# run only when dry_run is false.

{% set cfg = salt['pillar.get']('execution_policy', {}) %}
{% if cfg.get('enabled', False) %}

/etc/gcr/software-execution-policy.txt:
  file.managed:
    - makedirs: True
    - mode: "0644"
    - contents: |
        Infra nodes install and remove packages only through Salt.
        Software not in the Salt-applied package snapshot is unauthorized.
        Training VMs use the class image and are destroyed after the class.
        Users shall not install software on infra nodes.

{% if not cfg.get('dry_run', True) %}
/usr/local/sbin/gcr-package-snapshot:
  file.managed:
    - mode: "0755"
    - contents: |
        #!/bin/sh
        mkdir -p /var/lib/gcr
        dpkg --get-selections | awk '$2=="install"{print $1}' | sort > /var/lib/gcr/authorized-packages.txt

package_snapshot:
  cmd.run:
    - name: /usr/local/sbin/gcr-package-snapshot
    - onchanges:
      - file: /usr/local/sbin/gcr-package-snapshot

package_diff_schedule:
  schedule.present:
    - function: cmd.run
    - job_args:
      - dpkg --get-selections | awk '$2=="install"{print $1}' | sort | diff -u /var/lib/gcr/authorized-packages.txt - || true
    - days: {{ cfg.get('schedule_days', 7) }}
    - splay: 3600
{% else %}
execution_policy_dry_run:
  test.nop:
    - name: "3.4.8 dry_run: set execution_policy:dry_run false after G2 to snapshot packages"
{% endif %}

{% endif %}
