# NIST SP 800-171 – Account Lifecycle Features Not Yet Implemented (RSC Platform)

## Purpose

Feature backlog for RSC platform account management. The current procedure is [NIST SP 800-171 3.1.1 – User Creation and Deletion Procedure (RSC Platform)](new-user.md). Items marked implemented are done by `ldap:deprov` in `formulas/common/ldapadmin/prov.sls`. The rest are still missing.

Control numbers are NIST SP 800-171 Rev 2, the numbering already used in this repo (`3.1.1`, `3.5.8`). Do not treat this file as a procedure.

| Control | Requirement this list is aiming at |
|---|---|
| 3.1.1 | Authorize access only to authorized users. |
| 3.1.2 | Limit what an authorized user can do. |
| 3.1.5 | Least privilege. |
| 3.1.6 | Separate privileged and non-privileged accounts. |
| 3.1.7 | Stop a non-privileged user from performing privileged functions. |
| 3.1.11 | End a session when the condition for access no longer holds. |
| 3.5.6 | Disable an identifier after inactivity. |
| 3.5.7 | Enforce password complexity. |
| 3.5.8 | Prohibit password reuse. |
| 3.5.9 | Force a change of a temporary password at first use. |

## Features

### 1. LDAP account de-provisioning

**Controls:** 3.1.1

**Status:** Implemented as a lock, not a delete.

`ldap:deprov` wins over `ldap:users`. `orch.k8s-auth-sync` sets `userPassword` to `{CRYPT}!` and removes that DN from every `groupOfNames` under `ou=groups`. A missing DN is success. Removing the user from `ldap:users` without adding them to `ldap:deprov` still leaves the DN in place, and realm `rsc` still authenticates it.

**Still missing:** `ldap.user_absent`, so the DN is actually deleted. The procedure no longer tells the administrator to lock the password by hand.

### 2. Keycloak session revocation

**Controls:** 3.1.1, 3.1.11

**Status:** Sessions are logged out. The cached user is not deleted.

After the LDAP lock and the full sync, `prov.sls` calls `POST /admin/realms/{realm}/users/{id}/logout` for every realm in `ldap:realms`. That drops sessions and refresh tokens and sets `notBefore`. A uid Keycloak has never imported is success.

**Still missing:** Deleting or disabling the cached user. Federation does not set `removeInvalidUsers`, so a full sync does not remove the account after the LDAP entry is locked or gone. Offline sessions are not removed. An access token a client validates locally still works until `exp`. Realm `runai` is not in `ldap:realms`, so it is not logged out.

### 3. Run:ai imported-user de-provisioning

**Controls:** 3.1.1

**Gap:** Realm `runai` imports a user on first `RSC Login` (`sync_mode: IMPORT`). Nothing deletes or disables that imported user when the LDAP account is removed. Run:ai is `https://runai.int.rsc.gacyberrange.org`, IdP alias `rsc-oidc`.

**Needed:** De-provision the imported user in realm `runai` as part of the same orchestration that removes the LDAP account. First-login import must not outlive the LDAP entry.

### 4. Remove Kubernetes bindings that leave the pillar

**Controls:** 3.1.1, 3.1.2, 3.1.5

**Status:** User subjects are removed for `ldap:deprov` only.

`k8s.subject_bindings_absent` strips that uid from every RoleBinding and ClusterRoleBinding where the subject kind is `User`. A binding with no subjects left is deleted. A Group subject with the same name is left alone. Group bindings such as `admins` → `cluster-admin` stay, which is correct once the uid is no longer a member.

**Still missing:** Removing a binding because its `kubernetes:` key left the pillar, when that uid is not in `ldap:deprov`. `cluster_roles` or `roles` removed from a group that still exists are not deleted.

### 5. Remove OpenStack role assignments that leave the pillar

**Controls:** 3.1.1, 3.1.2, 3.1.5

**Gap:** `formulas/keystone/federation.sls` only emits `role_assignment_present`. Removing a group from a project, or removing the group's `openstack:` key, does not revoke the Keystone assignment. Domain is `rsc`. Project names default to the group `cn`.

**Needed:** `role_assignment_absent` for assignments that were created from `ldap:groups[].openstack` and are no longer in pillar. A group removed from `admins` must lose `admin` on those projects without a manual `openstack role remove`.

### 6. End every session when access is revoked

**Controls:** 3.1.11, 3.1.1

**Status:** Keycloak realm sessions for a `ldap:deprov` uid are logged out. See feature 2.

**Still missing:** Keystone. Fernet tokens are not stored, so there is no per-user delete. Token expiration is 28800 seconds. A later validation should fail because the LDAP user is locked and out of `os-enabled`. A token already accepted is not pulled back. Guacamole keeps its own HTTP session after the OIDC login. Realm `runai` is a separate Keycloak and is not logged out. Group removal without `ldap:deprov` still does not end a Keycloak session.

### 7. Rotate passwords after create

**Controls:** 3.5.9, 3.5.7

**Gap:** `ldap.user_present` writes `pass` only when it creates the entry. A later change to the encrypted `pass` in `environment/ldap-users.sls` is not applied. Service bind accounts under `ou=services` (`cn=keycloak`, `cn=keystone`) are the same: `pass` is set on create and never updated. There is no forced change at first login for a password an administrator set.

**Needed:** Apply a changed `pass` on the next run, or force `UPDATE_PASSWORD` at first login for administrator-set passwords. Service bind passwords need a separate rotate path. Both values stay GPG-encrypted in pillar. This list does not contain them.

### 8. Password policy on human accounts

**Controls:** 3.5.7, 3.5.8

**Gap:** `prov.sls` installs the `ppolicy` overlay with `olcPPolicyDefault` unset and `olcPPolicyUseLockout` false, so it does not apply to people. The only policy object is `cn=service,ou=policies,dc=rsc,dc=gacyberrange,dc=org`, and it has no history, no lockout, and no max age. Realm `rsc` has its own policy (`length(24)` plus character classes). That policy does not see slapd `pwdHistory`, and a direct LDAP bind does not see the realm policy.

**Needed:** A human `pwdPolicy` in `ou=policies`, referenced by `pwdPolicySubentry` on user entries, with minimum length, history, and lockout enforced by OpenLDAP. Keycloak must stay a client of that policy, not a second copy of it. This is the unfinished piece of the `nist-800-171-3.5.8-password-history` work.

### 9. Disable inactive identifiers

**Controls:** 3.5.6

**Gap:** Nothing records last LDAP or Keycloak login against a uid and nothing disables an identifier after a period of inactivity. A user who finished a class and was never removed can still authenticate.

**Needed:** A last-login check against realm `rsc` (or the OpenLDAP audit log) that locks or removes uids with no successful login inside the defined window, then runs the same de-provision path as feature 1.

### 10. Enforce the privileged / non-privileged split

**Controls:** 3.1.5, 3.1.6, 3.1.7

**Gap:** The split exists only as a naming convention. `psa-*` accounts are the privileged identities (`admins` → Kubernetes `cluster-admin` and OpenStack `admin`). Human uids are the non-privileged identities. Nothing stops a human `uid` from being added to `admins`. `os-enabled` has no direct members and flattens `admins`, so every privileged account is also an OpenStack-enabled account, and a human uid in a project group is still disabled in Keystone.

**Needed:** Reject a non-`psa-*` uid in `admins` at render time. Make OpenStack enablement an explicit `os-enabled` membership, not a side effect of `admins`. A project group such as `se_cyber` must not be the only step that an operator thinks grants Horizon access.

### 11. Create the `groups` client scope the other clients already name

**Controls:** 3.1.1, 3.1.2

**Gap:** Keystone, Guacamole, OpenSearch, and the Run:ai broker all list `groups` as a default client scope. These formulas never create that scope. The only group protocol mapper is on client `runai-broker` (claim `groups`, value is the group `cn`). Guacamole's `admin_group` is `admins`, and its requested scope is `openid email profile`. A user in `admins` can fail to receive that group in the Guacamole token.

**Needed:** A realm `rsc` client scope named `groups`, with the group-membership mapper (claim `groups`, full path off), attached to every client that already lists it. Guacamole must request that scope or it cannot enforce `admins`.
