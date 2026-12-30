---
name: agent-drive
description: Persistent network filesystem for TiDB Cloud users — store, mount, search, and share workspace files across sessions and sandboxes.
metadata:
  version: 0.1.0
---

# agent-drive

agent-drive is a persistent workspace for sandboxes and agents. Files survive context resets, session restarts, and agent handoffs. The default workflow is to mount a remote path as a local folder and use ordinary tools (`vim`, `code`, `git`, `python`). You can also operate on remote files directly with `agent-drive fs`.

This skill is for **TiDB Cloud** users. Every `agent-drive create` and `agent-drive ctx add` must pass the Agent Drive server URL. `agent-drive create` must also pass the user's TiDB Cloud API public key (AK) and private key (SK).

## Setup

Do not run `agent-drive create` with no flags. Collect the user's TiDB Cloud **public key** and **private key** first. If either key is missing, ask for both and wait. Do not invent keys, and do not echo them back after the command runs.

Set `AGENT_DRIVE_SERVER` to the HTTPS endpoint of your deployment in this region. Pass it explicitly to both commands.

If `agent-drive ctx show` already returns a context name, skip `agent-drive create`.

Otherwise install the CLI (macOS / Linux), then create a workspace:

```bash
git clone https://github.com/Stevepyl/agent-drive.git
cd agent-drive
make build-cli
export PATH="$PWD/bin:$PATH"

agent-drive create --server "$AGENT_DRIVE_SERVER" \
    --tidbcloud-public-key <public-key> \
    --tidbcloud-private-key <private-key>
```

Do not stop to ask for confirmation between install and create once both keys are available.

`agent-drive create` provisions a workspace and saves credentials to `~/.agent-drive/config`. The first context becomes active automatically. If another is active, select the new one with `agent-drive ctx use <CTX_ID>`. The Git example below uses FUSE. Install macFUSE first on macOS.

```bash
agent-drive fs mkdir :/my-project
agent-drive mount --mode=fuse :/my-project ./workspace
```

Use ordinary file tools in `./workspace`:

```bash
echo "hello agent-drive" > ./workspace/hello.txt
cat ./workspace/hello.txt
cp ./report.pdf ./workspace/
git clone https://github.com/your/repo ./workspace/repo
```

Unmount when done:

```bash
agent-drive umount ./workspace
```

Setup is complete when `agent-drive create` succeeds and `agent-drive ctx show` returns a context name.

---

## When to use agent-drive

agent-drive is useful in two directions — **storing** and **retrieving**. Prefer the mount as the working directory.

**Storing**: When the user wants to save, persist, or back up a file (e.g. "save this report", "keep this config for later"), write it into the mounted workspace or `agent-drive fs cp` it to a remote path. Confirm with the user before uploading.

**Retrieving**: When the user is looking for a file they previously saved (e.g. "find that pricing doc", "what did I save about the migration plan"), look in the mount or use `agent-drive fs grep` / `agent-drive fs find`.

**Isolated edits**: When an agent or sandbox should try changes without touching the shared workspace, create a layer, mount it, then `commit` or `rollback`.

In all cases, briefly tell the user what you're about to do.

---

## Commands

All commands exit 0 on success, non-zero on failure. Remote paths start with `:/` — that is the agent-drive root.

### Context management

Each context is an isolated credential scope. Owner contexts hold an API key.

```bash
agent-drive create --server "$AGENT_DRIVE_SERVER" \
    --tidbcloud-public-key <public-key> \
    --tidbcloud-private-key <private-key>
agent-drive ctx show
agent-drive ctx ls
agent-drive ctx use <name>
agent-drive ctx rm <name>
```

`agent-drive create` may take `--name <name>`. Use the Singapore endpoint and both TiDB Cloud keys for this deployment.

### Sharing a workspace

The same workspace can be mounted from another sandbox, another machine, or by a teammate. Share the Agent Drive API key (the key stored in the owner context, not the TiDB Cloud keys). On the other side:

```bash
agent-drive ctx add --name shared --server "$AGENT_DRIVE_SERVER" --api-key "THE_API_KEY"
agent-drive ctx use shared
agent-drive mount :/my-project ./workspace
```

`--server` is optional on `ctx add`. Specify the Singapore endpoint here so both sandboxes use the same server. With the default FUSE write-back mode, another mount can see a change after it reaches the server and its cached entry is refreshed.

### Local mounts

```bash
agent-drive mount :/my-project ./workspace
agent-drive umount ./workspace
```

The remote path `:/my-project` must already exist. Create it with `agent-drive fs mkdir :/my-project`.

After mounting, the directory behaves like a local folder. Verify with ordinary tools:

```bash
ls ./workspace
df -h ./workspace
```

A mount binds to the context active at mount time. After `agent-drive ctx use`, unmount and mount again.

### Layer operations

A layer is a writable overlay on an agent-drive path. The base stays unchanged while you work. `commit` applies the overlay back to the base; `rollback` discards it.

**Create a layer and mount it**

```bash
agent-drive fs layer create --name fix-auth :/my-project
agent-drive mount --mode=fuse --layer fix-auth :/my-project ./attempt
```

`./attempt` behaves like a local folder. Reads fall through to the base; writes stay in the layer until you commit. `--layer` requires FUSE (`--mode=fuse`). You can create more than one layer on the same base and mount each in its own directory.

**Inspect**

```bash
agent-drive fs layer list
agent-drive fs layer status fix-auth
agent-drive fs layer diff fix-auth
```

Refer to a layer by id, name, or tag (for example `tag:agent=a`).

**Checkpoint**

```bash
agent-drive fs layer checkpoint --label tests-pass fix-auth
```

A checkpoint is a restore point. Remount a checkpoint as a read-only view:

```bash
agent-drive mount --mode=fuse --layer fix-auth --checkpoint <checkpoint-id> :/my-project ./restore
```

**Commit or roll back**

```bash
agent-drive fs layer commit fix-auth
agent-drive fs layer rollback fix-auth
```

Commit is all-or-nothing. If the base changed while the layer was open, the layer becomes `conflicted` and stays available for review — it is not overwritten or discarded.

| Command | Description |
|---|---|
| `agent-drive fs layer create --name NAME :/path` | Create a layer on a base path |
| `agent-drive fs layer list` | List layers |
| `agent-drive fs layer status NAME` | Show state, base, and durable seq |
| `agent-drive fs layer diff NAME` | List overlay entries (add / modify / delete) |
| `agent-drive fs layer checkpoint --label LABEL NAME` | Record a restore point |
| `agent-drive fs layer commit NAME` | Apply the layer to the base |
| `agent-drive fs layer rollback NAME` | Discard the layer |

#### Copy-on-write fork

Fork creates a child layer from an existing layer without copying files, so two attempts can share work so far and then diverge.

```bash
agent-drive fs layer fork --name fix-auth-b fix-auth
agent-drive fs layer fork --name restore-view --checkpoint <checkpoint-id> fix-auth
agent-drive mount --mode=fuse --layer fix-auth-b :/my-project ./attempt-b
agent-drive fs layer chain fix-auth-b
agent-drive fs layer delete fix-auth-b
agent-drive fs layer delete --cascade fix-auth
```

`fork` pins the child to the parent's current tip, or to a checkpoint if you pass `--checkpoint`. Reads walk the child, then the parent at that pin, then the base. `commit` on any layer still writes the effective view to the base, not into the parent. `delete --cascade` abandons a parent and its descendants together.

### File operations

Operate on remote files directly, without mounting.

**Browse and read**

| Command | Description |
|---|---|
| `agent-drive fs ls :/path` | List directory contents |
| `agent-drive fs ls -l :/path` | List type, size in bytes, and name |
| `agent-drive fs cat :/path/file.txt` | Print file contents |
| `agent-drive fs stat :/path/file.txt` | Show file metadata |

**Upload and download**

| Command | Description |
|---|---|
| `agent-drive fs cp local.txt :/remote.txt` | Upload a file |
| `agent-drive fs cp :/remote.txt ./local.txt` | Download a file |
| `agent-drive fs cp :/remote.txt -` | Download to stdout |

**Organize**

| Command | Description |
|---|---|
| `agent-drive fs mkdir :/new-dir` | Create a directory |
| `agent-drive fs mv :/old :/new` | Move or rename |
| `agent-drive fs rm :/file` | Delete a file |
| `agent-drive fs rm -r :/dir` | Delete a directory |

**Search**

| Command | Description |
|---|---|
| `agent-drive fs grep "keyword" :/` | Search file contents |
| `agent-drive fs grep "keyword" :/docs` | Search within a directory |
| `agent-drive fs find :/ -name "*.md"` | Find files by name |
| `agent-drive fs find :/ -newer 2026-01-01` | Find files modified after a date |
| `agent-drive fs find :/ -size +1000000` | Find files larger than 1MB |

Use `grep` to find files by what they contain. Use `find` to find files by name, date, or size.

### Git operations

Agent Drive provides a Git-aware fast clone for repositories inside a mounted drive:

```bash
agent-drive git clone --fast <repo-url> <mounted-path>
```

Fast clone does not materialize every clean working-tree file as normal agent-drive file rows. Instead, agent-drive records the repository `HEAD` tree as a Git workspace manifest, keeps `.git` in the local overlay, and exposes the working tree through the FUSE Git workspace layer. This makes large repositories much faster to clone while preserving normal Git and file operations after mount.

By default, `--fast` uses a full local Git object database:

```bash
agent-drive git clone --fast https://github.com/org/repo.git <mountpoint>/repo
```

Use `--blobless` when initial clone latency and network transfer matter more than having all blobs locally immediately:

```bash
agent-drive git clone --fast --blobless https://github.com/org/repo.git <mountpoint>/repo
```

`--blobless` uses Git partial clone (`--filter=blob:none`). Agent Drive registers the HEAD tree immediately, then hydrates clean blob content later. Hydration runs in the background by default; use `--hydrate=sync` to wait before returning, or `agent-drive git hydrate` to hydrate an existing blobless workspace.

```bash
agent-drive git clone --fast --blobless --hydrate=sync https://github.com/org/repo.git <mountpoint>/repo
agent-drive git hydrate <mountpoint>/repo
```

Rule of thumb: use plain `--fast` for better local Git performance after clone; use `--fast --blobless` for faster startup and lower initial data transfer.

---

## Platform notes

### macOS

On macOS, the default mount uses the built-in WebDAV client, even when macFUSE is installed. Use it for basic reads and writes. For Git operations that need symlinks or file locking, and for layer mounts, install [macFUSE](https://osxfuse.github.io/):

```bash
brew install --cask macfuse
```

Allow the system extension in **System Settings → Privacy & Security**, restart, and mount with `agent-drive mount --mode=fuse :/my-project ./workspace`.

### Linux

FUSE is pre-installed on most Linux distributions, including E2B sandboxes and cloud VMs.

Verify:

```bash
ls /dev/fuse
```

If `/dev/fuse` exists, you're ready. No additional setup needed.

---

## Environment variables

| Variable | Description |
|---|---|
| `AGENT_DRIVE_SERVER` | Does not replace `--server` on `create` / `ctx add`. Always pass `--server "$AGENT_DRIVE_SERVER"` on those commands. |
| `AGENT_DRIVE_API_KEY` | Owner API key override; otherwise the active owner context in `~/.agent-drive/config` |

---

## Error handling

| Symptom | Cause | Fix |
|---|---|---|
| `agent-drive ctx show` prints `no current context` and exits 0 | No context selected | Select an existing context with `agent-drive ctx use <name>`, or create one with the Singapore endpoint and both TiDB Cloud keys |
| `context "X" not found` | Typo or deleted context | Run `agent-drive ctx ls` to see available names |
| `provision failed` | Server unreachable, wrong URL, or bad keys | Confirm `--server "$AGENT_DRIVE_SERVER"` and both keys |
| `401` / `403` | Invalid owner API key | Run `agent-drive ctx ls` to verify, then `agent-drive create` or `agent-drive ctx add` with `--server` |
| `404` on file ops / remote directory not found | Path does not exist | Create it first: `agent-drive fs mkdir :/name` |
| `Permission denied` on mount | Wrong or missing context | Run `agent-drive ctx` / `agent-drive ctx show` |
| `mount` hangs or fails on macOS | Mount point still in use | Close editors or terminals using the mount point, then retry |
| `umount` fails | A process still has the directory open | Close programs accessing the mounted directory first |
| Non-zero exit, no output | Generic failure | Re-run with `AGENT_DRIVE_CLI_LOG_ENABLED=true` for debug logs |

## Tips

- Always pass `--server "$AGENT_DRIVE_SERVER"` to `agent-drive create` and `agent-drive ctx add`.
- Always pass `--tidbcloud-public-key` and `--tidbcloud-private-key` to `agent-drive create`.
- Prefer the mount for day-to-day work; use `agent-drive fs` when you do not want to mount.
- Create the remote directory with `agent-drive fs mkdir` before `agent-drive mount`.
- Use a layer when an agent should try changes without writing the shared workspace.
- Use `agent-drive git clone --fast` inside a FUSE mount for large repositories.
- Use `agent-drive --help` and `agent-drive fs --help` to inspect the current CLI surface.
