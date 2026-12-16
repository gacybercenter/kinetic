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

Removing the pillar entry and re-applying does not delete the account. `formulas/common/ldapadmin/prov.sls` has `user_present` only. There is no `user_absent` state. Keycloak realm `rsc` will keep authenticating the LDAP entry until the entry is locked or deleted.

Disabling or deleting the user only in the Keycloak admin console does not revoke access. The account lives in LDAP. The next full sync, or a direct LDAP bind, still authenticates them. Guacamole and Horizon both go through that Keycloak login.

1. Remove the `uid` from every `ldap:groups[].members` list, including `admins` if the person has a `psa-*` account. Remove a direct entry on `os-enabled` if you added one.
2. Re-run `orch.k8s-auth-sync`. That updates LDAP group membership. Keystone reads those groups live, so OpenStack role grants through those groups stop. Kubernetes group bindings stay on the group. They stop applying to this person once the token no longer has the group, which follows the LDAP change after the Keycloak sync.
3. If the user entry itself has a `kubernetes:` key, Salt does not delete that RoleBinding when you remove the key. Delete the binding. A namespace binding is named `<uid>-<role>-binding`. A cluster binding is named `<uid>-<role>-clusterbinding`.
4. Lock or delete the LDAP entry `cn=<uid>,ou=users,dc=rsc,dc=gacyberrange,dc=org`. This is the step that stops Keycloak and Guacamole login. Salt will not do it. Until this entry is gone or its password is locked, realm `rsc` can still authenticate the user.
5. After the LDAP entry is gone, disable any cached user still listed in Keycloak realm `rsc` at `https://keycloak.rsc.gacyberrange.org`. That cache is not the source of truth. Do this only after step 4.
6. Run:ai realm `runai` may still have an imported user from the first `RSC Login`. This procedure does not delete it. Disable that imported user in the Run:ai Keycloak if that access must end.

## What this procedure does not do

- It does not rotate an existing LDAP password. `pass` is applied on create only.
- It does not delete a Kubernetes binding that has been removed from pillar. Step 3 of revocation is manual.
- It does not create the Keycloak `groups` client scope. Clients name that scope. The only group protocol mapper these formulas create is on the Run:ai broker client `runai-broker`.
- It does not grant Run:ai access. First login imports the user. An access rule is separate.
- It does not enroll OTP in LDAP. OTP enrollment happens at the Keycloak login.
