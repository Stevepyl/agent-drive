# agent-drive vault — Quickstart

This guide walks through using `agent-drive vault` end-to-end. For the normative spec (errno table, invariants, contracts), see [`docs/specs/vault-interaction-end-state.md`](../specs/vault-interaction-end-state.md).

## Mental model

- A **secret** is a directory (e.g. `prod-db`).
- A **key** is a file inside that directory (e.g. `prod-db/DB_URL`).
- You read/write keys with ordinary POSIX commands (`cat`, `printf >`, `ls`, `rm`).
- The control plane has 4 verbs: `put`, `grant`, `revoke`, `with`. (A post-M1 `reauth` verb is deferred — see spec §17.)
- Credentials live in `~/.agent-drive/config` as **contexts**. The active context governs what **new** `mount` and invocation-time verbs (`vault grant`, `vault with`, `ctx import`) authenticate as. Already-mounted mounts are bound to whichever credential was active at mount time and keep that binding for the mount's lifetime — to rotate, `umount` and `mount` again (Invariant #3 / §17 in the spec).

---

## Part 1 — Owner workflow

### 1. Register an owner context

Tenant owners start with an API key from provisioning:

```bash
agent-drive ctx add --api-key <owner-api-key> --name owner-prod --server https://agent-drive.example.com
agent-drive ctx use owner-prod
```

Verify:

```bash
agent-drive ctx ls
# CURRENT   NAME         TYPE   SCOPE  PERM  EXPIRES_AT  STATUS
# *         owner-prod   owner  *      rw    —           active
```

### 2. Mount

```bash
agent-drive mount vault /n/vault
```

`/n/vault` is now a directory tree. Each subdirectory is a secret.

### 3. Create a secret (batch, recommended)

```bash
mkdir -p ./prod-db.envdir
printf 'postgres://db.example.com:5432/app' > ./prod-db.envdir/DB_URL
printf 'app_user'                           > ./prod-db.envdir/DB_USER
printf 'super-secret-password'              > ./prod-db.envdir/DB_PASSWORD

agent-drive vault put /n/vault/prod-db --from ./prod-db.envdir
```

The `put` is atomic — concurrent readers see either the full old state or the full new state.

### 4. Add or rotate a single key

```bash
printf 'sk-live-rotated-456' > /n/vault/prod-db/API_KEY     # new key, or overwrite existing
```

### 5. Read

```bash
cat /n/vault/prod-db/DB_URL
cat /n/vault/prod-db/@env       # dotenv view
cat /n/vault/prod-db/@all       # JSON snapshot
ls  /n/vault/prod-db            # list keys
```

### 6. Inject a secret into a child process

```bash
agent-drive vault with /n/vault/prod-db -- ./myapp
```

Reads `@env`, forks, injects into the child’s environment, execs. The parent shell never sees the values.

The child's environment is deliberately **not** inherited wholesale: `vault with` strips `AGENT_DRIVE_API_KEY`, `AGENT_DRIVE_VAULT_TOKEN`, and `AGENT_DRIVE_SERVER` before injecting `@env`, so a child process cannot accidentally pick up the caller's agent-drive credentials for a different principal. If the child itself needs to talk to agent-drive, it should read `@env` entries or use its own `ctx`.

### 7. Delete

```bash
rm /n/vault/prod-db/OLD_KEY                 # remove a key
rm -r /n/vault/prod-db                      # remove the whole secret
```

Deleting a key does **not** cascade-revoke existing grants. Holders see `ENOENT` on subsequent reads; the audit log records `affected_grants`.

---

## Part 2 — Granting a scoped token

The canonical way to share a key with another agent is `vault grant`. Scope can be a whole secret or a single key.

### Grant a single key for 1 hour

```bash
agent-drive vault grant /n/vault/prod-db/DB_URL --agent alice --perm read --ttl 1h
```

Output (human default):

```
agent-drive ctx import --from-file -
vt_eyJhbGc...
---
grant_id:   grt_7f2a
expires_at: 2026-04-18T19:00:00Z
```

Send the whole block to Alice over a secure channel (email with a password-protected attachment, password manager share, Signal, etc.). Alice will save the JWT to a file and pipe it into `ctx import` (see Part 3). The JWT is displayed once and is not re-fetchable — if it is lost, issue a new grant.

Distribute the JWT as a file attachment or as piped input — never as a positional argument to a shell command. The positional form (`agent-drive ctx import <jwt>`) is not accepted; it was removed because a runtime warning cannot unexpose a secret that has already reached shell history and `/proc/<pid>/cmdline`.

### Script-friendly output

```bash
agent-drive vault grant ... --token-only       # prints the raw JWT, nothing else
agent-drive vault grant ... --json             # {token, grant_id, expires_at, scope[], perm, ttl}
```

### Grant variants

```bash
# Whole secret, read-only
agent-drive vault grant /n/vault/prod-db --agent alice --perm read --ttl 1h

# Several scopes in one grant
agent-drive vault grant /n/vault/prod-db/DB_URL /n/vault/prod-db/DB_USER \
  --agent alice --perm read --ttl 1h

# Write permission (e.g. credential rotation)
agent-drive vault grant /n/vault/prod-db/DB_PASSWORD --agent rotator --perm write --ttl 10m
```

### Introspect existing grants

```bash
ls  /n/vault/prod-db/@grants/
cat /n/vault/prod-db/@grants/grt_7f2a
```

---

## Part 3 — Delegatee workflow

Alice receives a grant message from the owner containing the JWT.

### 1. Save and import the grant

Save the JWT to a file (e.g. from a password manager download):

```bash
# Save the JWT body to a file that only Alice can read
install -m 600 /dev/null ~/alice-grant.jwt
# paste the JWT into the editor, or save it from your password manager
$EDITOR ~/alice-grant.jwt

agent-drive ctx import --from-file ~/alice-grant.jwt
rm ~/alice-grant.jwt
```

Or, if the JWT is already on the clipboard and the shell supports it, pipe via stdin:

```bash
pbpaste | agent-drive ctx import --from-file -
# or on Linux: xclip -o | agent-drive ctx import --from-file -
```

Either form writes a **delegated** context to Alice's `~/.agent-drive/config`. The JWT is decoded locally; no server round-trip is required. If the token is already expired, import is refused immediately. The JWT never lands in shell history or `/proc/<pid>/cmdline`.

When stdin is a pipe (`isatty(0) == false`), `agent-drive ctx import` with no arguments reads the JWT from stdin by default — the explicit `--from-file -` form is accepted for scripts that want the intent to be unambiguous. When stdin is a TTY and no flag is given, `ctx import` exits with a one-line help pointing at the canonical forms.

### 2. Activate and mount

```bash
agent-drive ctx use alice-prod-db
agent-drive mount vault /n/vault
```

### 3. Use

```bash
cat /n/vault/prod-db/DB_URL                     # OK
ls  /n/vault/prod-db                            # only keys Alice can see
cat /n/vault/prod-db/DB_PASSWORD                # ENOENT — not visible under this grant
agent-drive vault with /n/vault/prod-db -- ./alice-tool
```

Owners and delegatees run the **same** commands. Only the active context differs.

### 4. Check context status locally

```bash
agent-drive ctx ls
# CURRENT   NAME            TYPE        SCOPE                 PERM   EXPIRES_AT            STATUS
# *         alice-prod-db   delegated   prod-db/DB_URL        read   2026-04-18T19:00:00Z  active
```

`ctx ls` is offline — it reads the local config only. `CURRENT` marks the active context; `STATUS` (`active` / `expired`) is computed from `expires_at` at display time and is independent of `CURRENT`.

---

## Part 4 — Revocation and remount

A running mount is bound to the credential that was active at mount time (Invariant #3). In M1 there is no in-process rebind — to rotate to a new credential you `umount` and `mount` again. A post-M1 `vault reauth` verb is tracked as a follow-up (see spec §17).

### Owner revokes early

```bash
agent-drive vault revoke grt_7f2a
```

### Delegatee sees stale auth

```bash
cat /n/vault/prod-db/DB_URL
# cat: Permission denied   (rotate the context, then umount and mount again)
```

### Rotate the context and remount

If the delegatee receives a new grant, they import it, switch contexts, and then remount:

```bash
install -m 600 /dev/null ~/alice-grant-v2.jwt
$EDITOR ~/alice-grant-v2.jwt
agent-drive ctx import --from-file ~/alice-grant-v2.jwt
rm ~/alice-grant-v2.jwt

agent-drive ctx use alice-prod-db-v2
agent-drive umount /n/vault
agent-drive mount vault /n/vault
```

### Operator notes for remount

- **Close open FDs first.** `umount` fails with `EBUSY` (Linux) or "Resource busy" (macOS) while any process still has a file open under the mount point. Stop editors, shells with `cwd` inside the mount, and any long-running readers before calling `umount`. On Linux, `fuser -vm /n/vault` and `lsof /n/vault` list holders.
- **Pending writes are best-effort across the remount boundary.** Writes that were queued against the old credential may not replay cleanly under the new credential (the new principal may lack permission on the same paths, or the owner may have revoked the underlying grant). M1 preserves the write-back cache on disk and re-plays what it can on the next mount, but does not promise lossless recovery. If loss is unacceptable, drain writes (`sync` on files of interest, wait for the cache to settle) **before** `umount`.
- **The new mount picks up whatever context is active at `mount` time.** If you forgot to `ctx use` after import, the new mount will bind to the previous active context. `agent-drive ctx ls` before `mount` is the cheapest way to confirm.

---

## Part 5 — Environment variable overrides (CI / one-off)

Contexts are the primary channel. For ephemeral or non-interactive shells, three env vars act as overrides:

- `AGENT_DRIVE_API_KEY` — owner credential override
- `AGENT_DRIVE_VAULT_TOKEN` — delegated credential override (JWT)
- `AGENT_DRIVE_SERVER` — server URL override (resolved independently of credentials)

Credential priority (first match wins):

1. Explicit CLI flag (e.g. `--api-key`)
2. `AGENT_DRIVE_VAULT_TOKEN` (narrower — delegated)
3. `AGENT_DRIVE_API_KEY` (broader — owner)
4. Active context in `~/.agent-drive/config`

An explicitly-empty flag (`--api-key=""`) is rejected at parse time — it is not treated as "unset and fall through." Pass a non-empty value or omit the flag entirely.

Server routing is resolved independently from credential selection, but an active context's `server` field wins over `AGENT_DRIVE_SERVER`. This prevents a stale shell export from silently sending the active context's credential to the wrong agent-drive server after `agent-drive ctx use`. The effective server order is: explicit `--server` flag, active context `server`, `AGENT_DRIVE_SERVER`, top-level config `server`, compiled default.

Migration note: if an existing CI job or one-off shell relied on `AGENT_DRIVE_SERVER` to override an active context with its own `server`, switch to a context pointed at the desired endpoint, clear/replace the active context for that invocation, or pass an explicit `--server` flag on commands that support it.

"First match wins" applies to **presence**, not to validity. A set-but-invalid `AGENT_DRIVE_VAULT_TOKEN` (malformed, expired, revoked, or issued by an unknown server) fails as `Permission denied` — it does not silently fall through to `AGENT_DRIVE_API_KEY` or the active context. To use the owner credential, unset `AGENT_DRIVE_VAULT_TOKEN`.

Example CI job:

```bash
export AGENT_DRIVE_SERVER=https://agent-drive.example.com
export AGENT_DRIVE_VAULT_TOKEN=$CI_INJECTED_JWT
agent-drive mount vault /n/vault
agent-drive vault with /n/vault/prod-db -- ./deploy
agent-drive umount /n/vault
```

The dual-principal separation (`AGENT_DRIVE_API_KEY` vs `AGENT_DRIVE_VAULT_TOKEN`) is intentional. Do not collapse them.

### Operator risk notes

Env-based ingress has real leak surfaces. agent-drive narrows the in-process window by unsetting `AGENT_DRIVE_VAULT_TOKEN`, `AGENT_DRIVE_API_KEY`, and `AGENT_DRIVE_SERVER` immediately after the credential resolver reads them — child processes forked by agent-drive (`vault with`, subprocesses) do **not** inherit the credential. That guarantee is agent-drive-specific; the remaining surfaces below are standard operator hygiene concerns shared by any env-based credential channel (AWS CLI, kubectl, gh, etc.).

- **`/proc/<pid>/environ`**: readable by the owning user. Any other same-user process (a stray shell, an editor, a monitoring agent) can snapshot it between the moment you `export` and the moment agent-drive's resolver unsets. Prefer inline form `AGENT_DRIVE_VAULT_TOKEN=... agent-drive ...` so the variable is scoped to a single command rather than the whole shell session.
- **Core dumps**: if agent-drive crashes with `ulimit -c > 0`, the core file contains memory at crash time — including any credential that was still resident. Set `ulimit -c 0` on CI runners, or ensure core files land on a volume scrubbed between jobs.
- **`printenv` / `env` in debug logs**: CI systems that log the environment of failed steps capture `AGENT_DRIVE_*` if exported at shell scope. Prefer per-command scoping: GitHub Actions `env:` on a single `run:` step, GitLab `variables:` with `protected: true`, etc.
- **Shell history**: `export` writes to `~/.bash_history` / `~/.zsh_history`. Inline form avoids the `export` but the full command line still lands in history unless your shell has `HISTCONTROL=ignorespace` (or equivalent) and you prefix with a leading space.

These are footguns, not agent-drive bugs — the same applies to any tool that accepts credentials via env. agent-drive adds the Unsetenv-after-read guarantee; the rest is up to the operator.

---

## Part 6 — End-to-end example

### Owner terminal

```bash
agent-drive ctx add --api-key $OWNER_KEY --name owner-prod --server https://agent-drive.example.com
agent-drive ctx use owner-prod
agent-drive mount vault /n/vault

mkdir -p ./prod-db.envdir
printf 'postgres://db.example.com:5432/app' > ./prod-db.envdir/DB_URL
printf 'app_user'                           > ./prod-db.envdir/DB_USER
printf 'super-secret-password'              > ./prod-db.envdir/DB_PASSWORD
agent-drive vault put /n/vault/prod-db --from ./prod-db.envdir

cat /n/vault/prod-db/DB_URL

agent-drive vault grant /n/vault/prod-db/DB_URL --agent alice --perm read --ttl 1h
# -> agent-drive ctx import --from-file -
#    vt_eyJhbGc...
#    ---
#    grant_id:   grt_7f2a
#    expires_at: 2026-04-18T19:00:00Z
```

### Alice terminal

```bash
# Save the JWT (e.g. from a secure channel into a file with 0600 perms)
install -m 600 /dev/null ~/alice-grant.jwt
$EDITOR ~/alice-grant.jwt
agent-drive ctx import --from-file ~/alice-grant.jwt
rm ~/alice-grant.jwt

agent-drive ctx use alice-prod-db
agent-drive mount vault /n/vault

cat /n/vault/prod-db/DB_URL               # OK
cat /n/vault/prod-db/DB_PASSWORD          # ENOENT
agent-drive vault with /n/vault/prod-db -- ./alice-tool
```

### Owner revokes early

```bash
agent-drive vault revoke grt_7f2a
```

### Alice’s next read

```bash
cat /n/vault/prod-db/DB_URL
# cat: Permission denied   (rotate the context, then umount and mount again)
```

---

## Quick reference

| Action | Command |
|---|---|
| Add owner credential | `agent-drive ctx add --api-key <k> --name <n>` |
| Add delegated credential | `agent-drive ctx import --from-file <path>` (or `--from-file -` for stdin) |
| List credentials | `agent-drive ctx ls` |
| Switch | `agent-drive ctx use <name>` |
| Mount | `agent-drive mount vault /n/vault` |
| Create/replace a secret | `agent-drive vault put /n/vault/<s> --from ./dir [--prune]` |
| Read a key | `cat /n/vault/<s>/<k>` |
| Write a key | `printf '…' > /n/vault/<s>/<k>` |
| Delete a key | `rm /n/vault/<s>/<k>` |
| List keys | `ls /n/vault/<s>` |
| Inject env | `agent-drive vault with /n/vault/<s> -- <cmd>` |
| Grant | `agent-drive vault grant <scope>... --agent <a> --perm <p> --ttl <t>` |
| Revoke | `agent-drive vault revoke <grant-id>` |
| Rebind after rotation (M1) | `agent-drive umount /n/vault && agent-drive mount vault /n/vault` |

## Errno quick reference

| Situation | errno |
|---|---|
| Key/secret not found | `ENOENT` |
| Key exists but not visible under current context | `ENOENT` (intentional) |
| Write without permission | `EACCES` |
| Context/token expired or revoked (runtime) | `EACCES` + umount+mount hint |
| `ctx use` on a locally-expired context | client-side error (not a new errno) |
| Backend / FUSE failure | `EIO` |

For full invariants and security rules, see the spec at `docs/specs/vault-interaction-end-state.md`.
