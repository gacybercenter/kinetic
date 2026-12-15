# kinetic-bindy records

Salt execution module `kinetic_bindy` and state module `bindy` for the DNS
records in the [Bindy records guide](https://bindy.firestoned.io/guide/records-guide/).

Each function creates or updates one namespaced custom resource through the
Kubernetes API... It does not write a manifest. A second run that already
matches reports success with no changes.

These are the v0.8.3 CRD fields. That is the release `formulas/bind/install.sls`
pins. The guides examples are close, but not always the schema: `text` is a
list, and `ipv4Address` (singular) is gone.

## How a record gets into a zone

A `DNSZone` does not list its records. It selects them with `recordsFrom`.
A record with no matching label is created and then never published.

```yaml
apiVersion: bindy.firestoned.io/v1beta1
kind: DNSZone
metadata:
  name: example-com
  namespace: bindy-system
spec:
  zoneName: example.com
  clusterProviderRef: production-dns
  recordsFrom:
    - selector:
        matchLabels:
          zone: example.com
```

Every record state below sets `metadata.labels` from the `labels` argument.
That map has to include whatever the selector matches. `zone: example.com` is
the usual key. It is not special to the operator.

`name` on the state is the Kubernetes object name. `record_name` is the name
inside the zone. `@` is the apex. Those are different; `www-example` can hold
the record `www`.

Targets that the guide calls FQDNs (`target`, `mail_server`, `nameserver`)
must end with a dot. Without it, BIND treats the name as relative to the zone.

`spec` is an optional dict merged over the fields built from the other
arguments. Use it for a field this module does not name. It wins on conflict.

## States

All of these take `namespace`, `labels`, and optional `ttl`, `annotations`,
and `spec`.

| Guide type | State | Required besides name, namespace, labels |
|---|---|---|
| A | `bindy.a_record_present` | `record_name`, `ipv4_addresses` |
| AAAA | `bindy.aaaa_record_present` | `record_name`, `ipv6_addresses` |
| CNAME | `bindy.cname_record_present` | `record_name`, `target` |
| MX | `bindy.mx_record_present` | `record_name`, `mail_server`, `priority` |
| TXT | `bindy.txt_record_present` | `record_name`, `text` |
| NS | `bindy.ns_record_present` | `record_name`, `nameserver` |
| SRV | `bindy.srv_record_present` | `record_name`, `port`, `priority`, `weight`, `target` |
| CAA | `bindy.caa_record_present` | `record_name`, `flags`, `tag`, `value` |
| PTR | `bindy.ptr_record_present` | `record_name`, `target` |

The execution functions have the same arguments under `kinetic_bindy.*`.

### A

`ipv4_addresses` is the whole RRset. One address or several. A string, a
comma-separated string, or a list all work.

```yaml
www_example:
  bindy.a_record_present:
    - namespace: bindy-system
    - labels:
        zone: example.com
    - record_name: www
    - ipv4_addresses:
      - 192.0.2.1
      - 192.0.2.2
    - ttl: 300
```

`record_name: "@"` is the apex. Do not put a CNAME on `@`.

```bash
salt '*' kinetic_bindy.a_record_present www-example bindy-system '{"zone": "example.com"}' record_name=www ipv4_addresses='["192.0.2.1"]'
```

### AAAA

Same shape as A, with `ipv6_addresses`.

```yaml
www_example_v6:
  bindy.aaaa_record_present:
    - namespace: bindy-system
    - labels:
        zone: example.com
    - record_name: www
    - ipv6_addresses:
      - "2001:db8::1"
```

### CNAME

`target` must end with a dot. Not valid at the apex, and no other record may
use the same `record_name`.

```yaml
blog_example:
  bindy.cname_record_present:
    - namespace: bindy-system
    - labels:
        zone: example.com
    - record_name: blog
    - target: www.example.com.
    - ttl: 300
```

### MX

Lower `priority` is tried first. Equal priorities share load. `mail_server`
must end with a dot, and that name still needs an A or AAAA record.

```yaml
mx_primary:
  bindy.mx_record_present:
    - namespace: bindy-system
    - labels:
        zone: example.com
    - record_name: "@"
    - priority: 10
    - mail_server: mail.example.com.
    - ttl: 3600
```

A backup is another MXRecord, same `record_name`, higher `priority`.

### TXT

SPF, DKIM, DMARC, and verification strings. The guide shows `text` as one
string. The CRD stores a list of chunks, each at most 255 characters. Pass
either; a string is wrapped.

A second value at the same DNS name is a second TXTRecord, not a second
string in this one. This object is one RRset.

```yaml
spf_example:
  bindy.txt_record_present:
    - namespace: bindy-system
    - labels:
        zone: example.com
    - record_name: "@"
    - text: "v=spf1 mx include:_spf.google.com ~all"
    - ttl: 3600

dmarc_example:
  bindy.txt_record_present:
    - namespace: bindy-system
    - labels:
        zone: example.com
    - record_name: _dmarc
    - text: "v=DMARC1; p=quarantine; rua=mailto:dmarc@example.com"
```

DKIM uses the selector as `record_name`, for example `default._domainkey`.

### NS

One nameserver per object. Delegate with at least two. `nameserver` must end
with a dot. `record_name` is the subdomain being delegated; `@` is the apex.

If the nameserver is inside the delegated zone, add a glue A or AAAA record
for it in the parent zone.

```yaml
dev_ns1:
  bindy.ns_record_present:
    - namespace: bindy-system
    - labels:
        zone: example.com
    - record_name: dev
    - nameserver: ns1.hosting-provider.com.
    - ttl: 3600
```

### SRV

`record_name` is `_service._proto`, for example `_sip._tcp`. `target` must
end with a dot. Lower `priority` is preferred. `weight` is relative to other
records with that same priority. `port` is the service port.

```yaml
sip_example:
  bindy.srv_record_present:
    - namespace: bindy-system
    - labels:
        zone: example.com
    - record_name: _sip._tcp
    - port: 5060
    - priority: 10
    - weight: 20
    - target: sip.example.com.
```

### CAA

`flags` is `0` (non-critical) or `128` (critical). `tag` is `issue`,
`issuewild`, or `iodef`. `value` is the CA domain, or a `mailto:` / `https:`
URI for `iodef`.

```yaml
caa_example:
  bindy.caa_record_present:
    - namespace: bindy-system
    - labels:
        zone: example.com
    - record_name: "@"
    - flags: 0
    - tag: issue
    - value: letsencrypt.org
```

### PTR

Reverse DNS. The zone is the reverse zone (`2.0.192.in-addr.arpa` for
`192.0.2.0/24`). `record_name` is only the host part inside that zone, so
`1` publishes `1.2.0.192.in-addr.arpa`. `target` is the forward name and must
end with a dot.

```yaml
ptr_10:
  bindy.ptr_record_present:
    - namespace: bindy-system
    - labels:
        zone: 2.0.192.in-addr.arpa
    - record_name: "1"
    - target: www.example.com.
```

## What a no-op looks like

A record whose spec, labels, and annotations already match is left alone.
Operator labels (`bindy.firestoned.io/*`) are not part of that comparison and
are kept across an update. Dropping a label you set earlier does remove it,
which is how a record leaves a zone.
