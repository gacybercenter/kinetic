# ldapadmin Formula

Provisions the directory after OpenLDAP is up: root DN, OUs, users, service accounts, groups, ACLs, the service password policy, optional Kubernetes RBAC, and a Keycloak LDAP sync. It does not install OpenLDAP. That is `formulas/common/ldap`. It does not create OpenStack projects. That is `formulas/keystone/federation.sls`.

`install.sls` is empty. `init.sls` includes `prov.sls`. Applying `formulas.common.ldapadmin` and `formulas.common.ldapadmin.prov` is the same set of states.

The base DNs are hardcoded under `dc=rsc,dc=gacyberrange,dc=org`: `ou=users`, `ou=services`, `ou=groups`, `ou=policies`. A root DN outside that tree still gets created, and the users and groups are still written under the hardcoded base.

## What it does

1. Writes `/tmp/ca.pem` from `ldap:cert:ca` and registers connection `ldap_keycloak_connection`. URL is `ldap://` plus `ldap:cert:commonname`. Bind DN is `cn=<admin-user.name>,<ldap:values:global:ldapDomain>`. StartTLS is on. This is a different spec name from the one `formulas/common/ldap` registers.
2. Ensures the root DN and the OUs in `ldap:orgunits`. The OU base is hardcoded `dc=rsc,dc=gacyberrange,dc=org`, not `root_dn`.
3. Registers a `cn=config` bind, same admin name and password, and inserts four `olcAccess` rules at the front of `ldap:database_dn` (default `olcDatabase={2}mdb,cn=config`). Service accounts under `ou=services` can write `userPassword`, write ppolicy operational attributes, write the users subtree, and read the groups subtree. Existing rules are left in place.
4. Sets `olcPasswordHash` to `{SSHA512}` on `olcDatabase={-1}frontend,cn=config` and adds a `ppolicy` overlay with `olcPPolicyHashCleartext: TRUE`. A cleartext `userPassword` on add or modify is hashed. A value that already has a scheme prefix is not rewritten. The overlay is not the default policy, and `olcPPolicyUseLockout` is false. Human users are not pointed at the service policy. An account created before this flag was turned on stays cleartext until its password is written again.
5. Creates `cn=service,ou=policies,...`. Minimum length 12. No history, no lockout, no max age. Service accounts get `pwdPolicySubentry` pointing at this object. `pass` is set on create and not rotated.
6. Creates each user. `givenName`, `sn`, and `mail` are required. A missing field fails that entry and the rest still render. `uid` and `cn` default to the first letter of `givenName` plus `sn`, lowercased, with spaces, apostrophes, and hyphens removed. An explicit `uid` or `cn` is kept. `cn` is the RDN, so omitting it on an existing user renames the entry. `pass` is optional.
7. Creates each group. `members` are uids. A uid that is not a user in this pillar fails the group and leaves the existing member list alone. `member_groups` is flattened to those groups' user uids. Keycloak does not expand a group DN in `member`. A child that is not a group in this pillar fails that one entry. Cycles stop once no new uid is added. The LDAP `member` attribute is user DNs only.
8. For a `kubernetes` key on a user, service, or group: creates `custom_roles` (a Role if `namespace` is set, otherwise a ClusterRole), binds `roles` in the named namespace, and binds `cluster_roles` with `clusterrolebinding_group_present`. The subject is the uid or the group cn. Bindings require the LDAP object. They do not remove a binding that leaves the pillar.
9. If `res-k8s:keycloak:connection` is set, runs `triggerFullSync` on every `ldap:realms:<realm>:user_federation` provider. Timeout 120s. A member change does not touch the user entry, so the changed-users sync would miss it. Groups that failed to resolve are not required, but the sync still runs after the groups that did.

## Orchestration

```bash
salt-run state.orchestrate orch.k8s-ldap-prov pillar='{"k8s": "<minion>"}'
```

That applies `formulas.common.ldapadmin.prov`. It does not install OpenLDAP and it does not wait for Keystone. `orch.osh-ldapadmin` applies `formulas.common.ldapadmin`, which is the same states. The comment there says OpenStack LDAP administration.

`orch.k8s-auth-sync` applies this first, then `formulas.keystone.federation`. Use that when `ldap:groups` changes need both the directory and the OpenStack role assignments.

## Pillar

```yaml
ldap:
  cert:
    ca: |
      -----BEGIN CERTIFICATE-----
      ...
    commonname: ldap.rsc.gacyberrange.org
  admin-user:
    name: admin
    password: ...
  values:
    global:
      ldapDomain: dc=rsc,dc=gacyberrange,dc=org
  root_dn:
    dn: dc=rsc,dc=gacyberrange,dc=org
    o: RSC
  orgunits:
    - name: users
    - name: groups
    - name: services
  database_dn: olcDatabase={2}mdb,cn=config
  users:
    - givenName: Michael
      sn: Carpenter
      mail: mcarpenter@augusta.edu
      pass: ...
      kubernetes:
        cluster_roles: [view]
  services:
    - cn: keycloak
      pass: ...
  groups:
    - cn: admins
      members: [mcarpenter]
      member_groups: []
      kubernetes:
        cluster_roles: [cluster-admin]
  realms: {}                 # Keycloak sync targets. See formulas/keycloak.
```

RBAC field names are in `docs/kinetic-k8s.md`. OpenStack project keys on a group are ignored here. Federation reads them.
