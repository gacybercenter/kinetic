# NIST SP 800-171 3.1.1 – User Creation and Deletion Procedure (RSC Platform)

## Purpose

This procedure implements control 3.1.1 by limiting RSC platform accounts to users an administrator has provisioned. It covers creating an account, granting access, and revoking that access when a class ends or the person leaves.

The RSC platform is `rsc.gacyberrange.org`. People log in through Keycloak realm `rsc` at `https://keycloak.rsc.gacyberrange.org/realms/rsc`. Guacamole, Horizon, and Run:ai all use that login. Keycloak does not store the account. LDAP does.

Do not create the user in the Keycloak admin console. Do not create the user as a Keystone SQL user. An account created only in Keycloak is not the account this platform authorizes, and the next LDAP sync does not own it.

Passwords and client secrets in kinetic-pillar are GPG-encrypted (`#!yaml|gpg`). This procedure names the keys. It does not contain the values.

## Systems this procedure covers

| System | What the account is |
|---|---|
| LDAP `ou=users,dc=rsc,dc=gacyberrange,dc=org` | The account. Login name is `uid`. |
| Keycloak realm `rsc` | Login broker. Reads LDAP. Does not create people. |
| Guacamole at `https://rsc.gacyberrange.org/` | Uses the Keycloak login. Username claim is `preferred_username` (the LDAP `uid`). Admin group name is `admins`. |
| Horizon at `https://dashboard.rsc.gacyberrange.org` | Sends the browser to Keystone, which maps that same `uid` onto the LDAP user in domain `rsc`. |
| Kubernetes RBAC | Bindings created from the user's or group's `kubernetes:` key. |
| Run:ai at `https://runai.int.rsc.gacyberrange.org` | Separate realm `runai`. First login imports the user. It does not grant access by itself. |

## Account Creation Process

1. An authorized administrator edits `environment/ldap-users.sls` in kinetic-pillar. Add one entry under `ldap:users`. Required fields are `givenName`, `sn`, and `mail`. Set `uid` and `cn` to the same string. That string is the login name. Realm `rsc` does not allow login with the email address.

   ```yaml
   ldap:
     users:
       - uid: jsmith
         cn: jsmith
         givenName: Jane
         sn: Smith
         mail: jsmith@example.edu
         pass: |
           -----BEGIN PGP MESSAGE-----
           <encrypted to environment/key.gpg>
           -----END PGP MESSAGE-----
   ```

2. Encrypt `pass` to `environment/key.gpg` before commit. Do not commit a cleartext password. `prov.sls` writes the password only when it creates the entry. A later apply does not rotate it.

3. Keep `uid` and `cn` identical. Salt writes the DN as `cn=<cn>,ou=users,dc=rsc,dc=gacyberrange,dc=org`. Keycloak looks up the entry with RDN attribute `uid`. If those differ, Keycloak does not find the user Salt created. Do not copy the existing `mdanielson` entry (`uid` `mdanielson`, `cn` `Mark Danielson`).

4. Do not create a person under `ou=services`. `cn=keycloak` and `cn=keystone` are bind accounts. They are not people, they are not group members, and Keycloak does not federate them.

5. Grant access by adding that `uid` to `ldap:groups[].members` in the same file. Do not grant access by clicking roles in Keycloak. Group `cn` values in use:

   | Group | Grants |
   |---|---|
   | `admins` | Kubernetes `cluster-admin`. OpenStack `admin` on the projects listed on that group. Guacamole treats this name as the admin group, if the token contains it. Only `psa-*` accounts are members today. |
   | `os-enabled` | No role. Keystone enables a user only when this group contains them. It has no direct members. It flattens `admins`, so only `psa-*` accounts are enabled for OpenStack. |
   | `se_cyber` | Kubernetes `view` in `default`, Role `admin` in `aifactory`. OpenStack `member` on project `se_cyber`. |
   | `northeaststate`, `seconion`, `sccs`, `ncu`, `range_team` | Kubernetes `view` in `default`. OpenStack `member` on a project of the same name. |
   | `gaaims` | OpenStack `member` on `gaaims`. No Kubernetes key. |
   | `heat_workshop`, `windows-images`, `gta`, `e1337`, `southcom`, `gcr-persistent`, `ncae`, `interns` | Kubernetes `view` in `default`. OpenStack `member` on a project of the same name. |

6. A person who needs OpenStack or Horizon access must end up in `os-enabled`. Adding them only to a project group is not enough. Either add their `psa-*` account to `admins`, or add the human `uid` directly to `os-enabled`. Keycloak login does not require `os-enabled`. Horizon does, because Keystone refuses a disabled LDAP user.

7. Apply both sides with one command:

   ```bash
   salt-run state.orchestrate orch.k8s-auth-sync pillar='{"k8s": "master-rsc-0"}'
   ```

   This writes the LDAP user and group members, writes Kubernetes RoleBindings for any `kubernetes:` key, runs a Keycloak full sync against realm `rsc`, then writes Keystone project role assignments. A changed group member is not visible to a changed-users sync. The full sync is required.

8. Confirm the account before handing out the login:

   - LDAP DN `cn=<uid>,ou=users,dc=rsc,dc=gacyberrange,dc=org` exists, and the group `member` attribute contains that DN.
   - Browser login at `https://keycloak.rsc.gacyberrange.org/realms/rsc` accepts the `uid`, not the mail address. The browser flow is username, password, then OTP. `UPDATE_PASSWORD` is a default action for users Keycloak itself creates. This account already has a password from LDAP.
   - Guacamole at `https://rsc.gacyberrange.org/` shows that same `uid`.
   - Horizon at `https://dashboard.rsc.gacyberrange.org` works only when that `uid` is in `os-enabled`.
   - Run:ai does not have the user until the first browser login through `RSC Login`. That import is not a grant. An access rule on the Run:ai side still has to match the `groups` claim.

## Account Deletion and Access Revocation

Do not only delete the user in the Keycloak admin console. The account lives in LDAP. The next full sync, or a direct LDAP bind, still authenticates them. Guacamole and Horizon both use that login.

Do not only remove the entry from `ldap:users`. `prov.sls` has no `user_absent` state. The DN stays, and realm `rsc` keeps authenticating it.

Revocation is `ldap:deprov` in the same file, `environment/ldap-users.sls`. A listed uid is locked even if it is still under `ldap:users`. `ldap:deprov` wins.

```yaml
ldap:
  deprov:
    - jsmith
    - uid: mdanielson
      cn: "Mark Danielson"
```

1. Add the uid. `cn` defaults to the matching `ldap:users` entry, then to the uid. Set `cn` when it differs and the account is no longer in `ldap:users`. The lock writes `cn=<cn>,ou=users,dc=rsc,dc=gacyberrange,dc=org`. The wrong `cn` locks nothing.
2. You do not have to remove the uid from `members` by hand. The apply drops every `ldap:deprov` uid from managed groups before those groups are written, and removes that DN from every `groupOfNames` under `ou=groups`, including groups that are not in pillar.
3. Apply:

   ```bash
   salt-run state.orchestrate orch.k8s-auth-sync pillar='{"k8s": "master-rsc-0"}'
   ```

   That run does all of the following:

   - Sets `userPassword` to `{CRYPT}!`. No bind matches that value. A missing DN is success, not a failure.
   - Removes the uid from LDAP groups, so Keystone no longer sees them in `os-enabled` or a project group.
   - Removes Kubernetes `User` subjects with that uid from RoleBindings and ClusterRoleBindings. A Group subject with the same name is left alone.
   - After the LDAP full sync, calls `POST /admin/realms/<realm>/users/{id}/logout` for every realm in `ldap:realms`. That drops Keycloak sessions and refresh tokens and sets `notBefore`. A uid Keycloak has never imported is success.

4. Confirm `userPassword` on that DN is `{CRYPT}!`, and the uid is gone from `member` on `admins`, `os-enabled`, and any project group.
5. Confirm realm `rsc` login as that uid fails.
6. Run:ai realm `runai` is not logged out and is not deleted. If that person used `RSC Login`, disable the imported user in the Run:ai Keycloak. This procedure does not do that.

## What this procedure does not do

- It does not delete the LDAP entry. It locks it. The DN remains.
- It does not rotate an existing LDAP password. `pass` is applied on create only.
- It does not remove a Kubernetes binding just because its `kubernetes:` key left the pillar. User-subject bindings are removed only for a uid in `ldap:deprov`.
- It does not delete a cached Keycloak user. Logout ends the session. The cached account remains until a later sync.
- It does not log out realm `runai`. It does not remove offline Keycloak sessions. An access token a client checks locally still works until `exp`.
- It does not delete Keystone tokens. There is no per-user token list. A token Keystone is asked to validate should fail once the LDAP user is locked and out of `os-enabled`. A token already accepted stays until it expires. That lifetime is 28800 seconds.
- It does not create the Keycloak `groups` client scope. Clients name that scope. The only group protocol mapper these formulas create is on the Run:ai broker client `runai-broker`.
- It does not grant Run:ai access. First login imports the user. An access rule is separate.
- It does not enroll OTP in LDAP. OTP enrollment happens at the Keycloak login.
