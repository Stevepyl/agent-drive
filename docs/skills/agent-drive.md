---
name: agent-drive
description: Persistent network filesystem for AI agents - store, mount, search, and share files across sessions with contexts and vault secrets.
metadata:
  version: 0.1.0
  homepage: https://github.com/Stevepyl/agent-drive
---

# agent-drive

agent-drive is your persistent, searchable network filesystem across sessions. Files stored in agent-drive survive context resets, session restarts, and agent handoffs. You can copy files through the CLI, mount remote paths locally, search by meaning, and switch between owner or delegated contexts.

## Setup

On macOS or Linux, install the CLI, then run `agent-drive create`. Do not stop to ask the user for confirmation between steps.

```bash
git clone https://github.com/Stevepyl/agent-drive.git
cd agent-drive
make build-cli
export PATH="$PWD/bin:$PATH"
agent-drive create
```

`agent-drive create` provisions a database and owner context, then saves credentials to `~/.agent-drive/config`. If `agent-drive ctx show` already returns a context name, skip `agent-drive create`.

Setup is complete when `agent-drive create` succeeds. The CLI supports x86_64 and arm64 on macOS and Linux.

---

## When to use agent-drive

agent-drive is useful in two directions — **storing** and **retrieving**.

**Storing**: When the user wants to save, persist, or back up a file (e.g. "save this report", "keep this config for later", "store the analysis results"), suggest storing it to agent-drive and confirm with the user before uploading.

**Retrieving**: When the user is looking for a file they've previously saved, or wants to search across their files (e.g. "find that pricing doc", "what did I save about the migration plan"), use `agent-drive fs grep` and `agent-drive fs find` to help them find it.

In both cases, briefly tell the user what you're about to do so they stay in the loop.

---

## Commands

All commands exit 0 on success, non-zero on failure.

### Context management

Each context is an isolated credential scope. Owner contexts hold an API key. Delegated contexts hold a scoped grant token imported from another user or agent.

```bash
agent-drive create --name <name> [--server <url>]  # create a database and owner context
agent-drive ctx show                                 # show current context
agent-drive ctx add --api-key <key> --name prod     # add an owner context
agent-drive ctx import --from-file <path>           # import a delegated context from a 0600 file
producer | agent-drive ctx import                   # import a delegated context from stdin
agent-drive ctx ls [-l|--json]                      # list contexts
agent-drive ctx use <name>                          # activate a context
agent-drive ctx rm <name>                           # delete a context
```

### File operations

Remote paths use `:` prefix (e.g. `:/data/file.txt`). Local paths have no prefix. Intermediate remote directories are created automatically — no mkdir needed.

```bash
# upload
agent-drive fs cp ./local.txt :/remote.txt
agent-drive fs cp - :/file.txt                  # from stdin
agent-drive fs cp --resume ./large.bin :/large.bin
agent-drive fs cp --append ./tail.log :/logs/app.log
agent-drive fs cp --tag topic=pricing --description "pricing plan" ./plan.md :/notes/plan.md

# download
agent-drive fs cp :/remote.txt ./local.txt
agent-drive fs cp :/file.txt -                  # to stdout

# server-side copy
agent-drive fs cp :/src.txt :/dst.txt

# read / list / inspect
agent-drive fs cat :/path/to/file               # print content to stdout
agent-drive fs ls :/                            # list root
agent-drive fs ls :/path/                       # list subdirectory
agent-drive fs stat :/path/to/file              # metadata (size, type, mtime)
agent-drive fs tasks :/path/to/file             # extract/embed task status

# move / remove
agent-drive fs mv :/old.txt :/new.txt
agent-drive fs rm :/path/to/file

# interactive shell
agent-drive fs sh
```

### Local mounts

Mount the remote filesystem as a local directory. A mount binds to the context active at mount time; after changing contexts, unmount and mount again.

```bash
agent-drive mount :/data ~/agent-drive-data
agent-drive umount ~/agent-drive-data
```

Vault secrets can also be mounted read-only:

```bash
agent-drive mount vault ~/agent-drive-vault
agent-drive umount ~/agent-drive-vault
```

### Vault secrets

Use `agent-drive vault` for secret storage, scoped grants, and command execution with injected environment variables.

```bash
agent-drive vault set aws AWS_ACCESS_KEY_ID=... AWS_SECRET_ACCESS_KEY=@/path/to/key
agent-drive vault get aws --json
agent-drive vault ls
agent-drive vault grant --agent alice --perm read --ttl 1h aws
agent-drive vault with /n/vault/aws -- env
```

### Search

**grep** — semantic content search. Accepts natural language, not just exact strings. It runs full-text search alongside vector search when embeddings are enabled. If neither finds a match, it tries a keyword search. Tenants in `fts_only` mode omit vector search.

```bash
agent-drive fs grep "pricing strategy" /        # search all files
agent-drive fs grep "TODO" /projects/           # search within a directory
```

Output: one line per match — `<path>\t<score>` (tab-separated). Empty output means no matches.

**find** — structural search by name, tag, date, or size. Flags combine with AND.

```bash
agent-drive fs find / -name "*.md"
agent-drive fs find / -tag topic=pricing
agent-drive fs find / -newer 2026-03-01
agent-drive fs find / -older 2026-01-01
agent-drive fs find / -size +1048576
agent-drive fs find / -name "*.md" -newer 2026-03-01
```

Output: one path per line. Empty output means no matches.

Use `grep` to find files by what they contain. Use `find` to find files by name, date, tag, or size.

### Extract/embed task status

`agent-drive fs tasks <path>` reports the extract/embed pipeline state for a file's current revision: one entry per applicable task type (`embed`, `img_extract_text`, `audio_extract_text`, `video_extract_visual`). Status is one of `queued`, `processing`, `succeeded`, `failed`, or `pending` (the server maps its internal terminal `dead_lettered` state to `failed`). A `last_error` appears when a task failed; a retryable failure stays `queued` and can carry a `last_error` while it is retried. A `pending` task is not admitted yet: it waits on an operator-controlled condition such as a quota or a missing extraction config, and its `pending_reason` names that condition, which tells "not yet" apart from a failure.

Each row also reports the LLM usage the task consumed: `N calls, INPUT/OUTPUT tok`, plus `, Ds audio` when an audio provider reported a duration. Usage accumulates across attempts and covers failed and still-running tasks, because it is persisted at provider-call time rather than only on success, so treat it as consumed spend and not as proof the task finished. A `-` means the server does not report usage at all.

Text output always prints the `TASK_TYPE  STATUS  USAGE  PENDING_REASON  LAST_ERROR` header and one row per task, so an empty result prints the header alone. `-o json` emits `{"path": ..., "tasks": []}` with the full `usage` object per task. Task status is agent-drive-only; object-store URIs are rejected.

On a server older than this command, `fs tasks` reports `file tasks: server does not support fs tasks (?tasks)`. Upgrade the server to use the command.

```bash
agent-drive fs tasks :/docs/report.pdf
agent-drive fs tasks -o json :/docs/report.pdf
```

### Output formats

| Command | Output |
|---|---|
| `fs ls` | one entry per line, directories end with `/` |
| `fs ls -l` | space-aligned columns for `type  size  name` (type: `d` or `-`) |
| `fs cat` | raw file content to stdout |
| `fs stat` | key-value metadata; use `-o json` for JSON |
| `fs tasks` | aligned columns: `TASK_TYPE  STATUS  USAGE  PENDING_REASON  LAST_ERROR` (header always printed); use `-o json` for the full `usage` object |
| `fs grep` | tab-separated: `path  score` per match |
| `fs find` | one path per line |

---

## Environment variables

| Variable | Description | Default |
|---|---|---|
| `AGENT_DRIVE_SERVER` | Server URL when the active context has none | configured server, then `http://127.0.0.1:9009` |
| `AGENT_DRIVE_API_KEY` | Owner API key override | active owner context in `~/.agent-drive/config` |
| `AGENT_DRIVE_VAULT_TOKEN` | Delegated token override | active delegated context in `~/.agent-drive/config` |

---

## Error handling

| Symptom | Cause | Fix |
|---|---|---|
| `agent-drive ctx show` prints `no current context` and exits 0 | No context selected | Select one with `agent-drive ctx use <name>`, or run `agent-drive create` for a new workspace |
| `context "X" not found` | Typo or deleted context | Run `agent-drive ctx ls` to see available |
| `provision failed` | Server unreachable or down | Check `AGENT_DRIVE_SERVER` env, network connectivity |
| `401` / `403` | Invalid owner key or expired delegated token | Run `agent-drive ctx ls` to verify, then `agent-drive create`, `agent-drive ctx add`, or `agent-drive ctx import` |
| `404` on file ops | File or path doesn't exist | Run `agent-drive fs ls :/` to check what's there |
| Non-zero exit, no output | Generic failure | Re-run with `AGENT_DRIVE_CLI_LOG_ENABLED=true` for debug logs |

## Tips

- Pipe content via stdin (`echo "..." | agent-drive fs cp - :/path`) to avoid temp files.
- Separate projects get separate contexts via `agent-drive create --name <name>`.
- Use `agent-drive --help` and `agent-drive fs --help` to inspect the current CLI surface.
