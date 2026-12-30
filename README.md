<div align="center">

# Agent Drive

### Server-side workspace kernel for AI agents

**Sandboxes are disposable. Workspaces should not be.**

[![Go](https://img.shields.io/badge/go-1.27+-0C0C0C?labelColor=FAFAFA&logo=go&logoColor=0C0C0C)](go.mod)
[![License](https://img.shields.io/badge/license-Apache--2.0-0C0C0C?labelColor=FAFAFA)](#license)
[![Docs](https://img.shields.io/badge/docs-design%20notes-0C0C0C?labelColor=FAFAFA)](docs/)

</div>

Agent Drive gives AI agents a durable workspace that can be mounted from any
sandbox, forked for parallel attempts, checkpointed, rolled back, and committed
with server-side conflict detection.

Local disks run the process. Git stores the final result. **Agent Drive keeps the
working state in between.**

```bash
# Sandbox A mounts the workspace and starts working.
agent-drive mount --mode=fuse :/repo ./work
mkdir -p ./work/notes
printf 'fix attempt A\n' > ./work/notes/run-42.txt
agent-drive umount ./work

# Sandbox A is gone. Sandbox B mounts the same workspace and continues.
agent-drive mount --mode=fuse :/repo ./work
cat ./work/notes/run-42.txt
```

## Why Agent Drive

Agents now clone repositories, edit files, install dependencies, run tests,
produce logs, create artifacts, and try multiple approaches. The sandbox may
last minutes; the work often needs to last longer.

Most stacks treat workspace state as an after-the-fact handoff: sync a folder,
commit to Git, dump files into object storage, or serialize session state into a
database. Agent Drive moves those runtime questions into the workspace layer:

- Which files, logs, and artifacts survive sandbox replacement?
- Where do parallel attempts stay isolated, commit, or roll back?
- Who decides whether an agent can write this path right now?
- What happens when two attempts started from the same base both want to commit?

Agent Drive is runtime-managed workspace state, not just a network folder.

## What It Gives Agents

### Ordinary Filesystem Tools

Mount a server-side workspace and keep using Git, npm, grep, test runners, and
shell scripts. Agents do not need a new file API.

```bash
agent-drive ctx add --name local --server http://127.0.0.1:9009 --api-key "$AGENT_DRIVE_API_KEY"
agent-drive ctx use local
agent-drive mount --mode=fuse :/ ~/agent-drive
git clone https://github.com/Stevepyl/agent-drive.git ~/agent-drive/agent-drive
```

The CLI also supports bulk tree download as a single archive, with the same
profile-based filtering that mount uses to skip `node_modules`/`.git`/`dist`:

```bash
agent-drive fs archive :/proj ./proj.tar.gz --profile coding-agent
agent-drive fs archive :/proj --stdout | tar -tzf -    # stream to stdout for piping
```

### Two-Tier Workspace State

Source files and work products are durable workspace state. `.git`, dependencies,
build outputs, and tool caches can stay in the local execution layer and be
restored with pack/unpack when a replacement sandbox needs a warm workspace.

```bash
agent-drive mount --mode=fuse --profile=portable :/workspace /mnt/workspace
# work with normal tools; local overlay paths stay local for tool performance
agent-drive pack --mount /mnt/workspace

agent-drive unpack --local-root /tmp/new-local --remote-root /workspace --profile portable
agent-drive mount --mode=fuse --profile=portable :/workspace /mnt/workspace
```

### Scoped Workspace Access

Issue short-lived filesystem credentials scoped by path, operation, and time.
Agents get the workspace surface they need, not a full workspace key.

```bash
agent-drive token issue agent-17 \
  --ttl 1h \
  --allow /repo/src:read,list,search,write \
  --allow /repo/tests:read,list,search
```

Expected behavior under that token:

```bash
cat /repo/src/main.go          # allowed
cat /repo/tests/auth_test.go   # allowed
echo x > /repo/tests/new.log   # denied: write not granted
cat /repo/secrets/token.txt    # denied: path outside scope
```

### Fast Git Workspaces

Clone repositories into an Agent Drive mount with Git-aware fast clone support. Use a
blobless local `.git` and hydrate clean tree content as needed.

```bash
agent-drive mount --mode=fuse :/ ~/agent-drive
agent-drive git clone --fast --blobless --hydrate=background \
  https://github.com/Stevepyl/agent-drive.git ~/agent-drive/agent-drive-fast
```

### Server-Side Context Forks

Create a copy-on-write workspace context for heavier exploration. A fork can be
mounted from another sandbox without copying the whole workspace up front.

```bash
agent-drive ctx fork experiment-auth --from prod
agent-drive ctx use experiment-auth
agent-drive mount --mode=fuse :/ ./work
```

### LayerFS Attempts

Run writable attempts over a read-only base. Failed attempts roll back without
polluting the base; successful attempts commit back after Agent Drive checks whether
the base changed.

```bash
# Two agents start from the same base workspace.
agent-drive fs layer create :/repo --name fix-auth-a --tag agent=a
agent-drive fs layer create :/repo --name fix-auth-b --tag agent=b

agent-drive mount --mode=fuse --layer fix-auth-a :/repo ./attempt-a
agent-drive mount --mode=fuse --layer fix-auth-b :/repo ./attempt-b

# Each agent edits, tests, and checkpoints independently.
agent-drive fs layer checkpoint fix-auth-a --label tests-pass
agent-drive fs layer checkpoint fix-auth-b --label alternative-pass

# The first commit updates the base. The second is preserved if it conflicts.
agent-drive fs layer commit fix-auth-a
agent-drive fs layer commit fix-auth-b   # becomes conflicted if the base moved
```

A conflicted layer is not silently overwritten or discarded. It stays available
for review, diff, rollback, or manual resolution.

### Vault and Journal Surfaces

Workspace state often depends on credentials and audit trails. Agent Drive includes a
vault namespace for scoped secrets and an append-only journal for agent/workflow
events.

```bash
agent-drive mount vault /n/vault
agent-drive vault grant /n/vault/prod-db/DB_URL --agent alice --perm read --ttl 1h

agent-drive journal new -id run-42 -title "run 42"
echo '{"type":"tool.call.completed","summary":{"tool":"pytest"}}' \
  | agent-drive journal append run-42
agent-drive journal verify run-42
```

### Run Commands Against a Workspace

When the server enables it, `agent-drive exec` runs a command remotely against your
drive at `/workspace`. The server selects a lightweight executor or a sandbox
before starting. Output streams live, writes are in Agent Drive
when it exits, and the exit status is the command's:

```bash
cd ~/agent-drive/repo && agent-drive exec npm test   # inside a mount: your local edits, same directory
agent-drive exec -w repo 'npm ci && npm test'   # from anywhere
```

Commands using a sandbox can reuse a warm one, so packages you install stay
around between them; only `/workspace` is durable.

## Architecture

```mermaid
flowchart TB
    A[AI agents<br/>sandboxes<br/>humans] --> B[FUSE mount<br/>CLI<br/>Go SDK<br/>HTTP API]
    B --> C[Agent Drive server]

    C --> D[Workspace state<br/>paths, revisions, layers,<br/>checkpoints, scoped tokens]
    C --> E[Local execution layer<br/>.git, deps, build cache,<br/>tool state, packs]
    C --> F[Vault + journal<br/>secrets, grants,<br/>agent/workflow audit]

    D --> G[(TiDB / MySQL-compatible<br/>metadata store)]
    F --> G
    D --> H[(S3-compatible<br/>object storage)]
    E --> H
```

Small files and metadata live in the metadata store. Large content, LayerFS
objects, and local-state packs use S3-compatible object storage. Agent Drive owns
mount, fork, attempt, checkpoint, rollback, commit, conflict handling, scoped
access, and audit/search metadata.

## Runtime-Managed, Not After-the-Fact

| Approach | Where state mainly lives | Best at | Limit |
| --- | --- | --- | --- |
| Local sandbox disk | One sandbox or VM | Fast execution | Dies with the sandbox |
| Git | Repository history | Final review and merge | Weak for logs, caches, failed attempts, and work-in-progress state |
| Object storage + database | Application code | Custom persistence | Every framework rebuilds branching, recovery, permissions, and conflicts |
| ArtifactFS-style FUSE + Git systems | Local overlay plus Git handoff | Repo cold start and Git-native workflow | Workspace state is mostly handed off after work happens |
| AgentFS-style session systems | Portable session database | Queryable agent/session state | Workspace files are not a live server-side runtime object |
| **Agent Drive** | Server-side workspace state | Runtime workspace lifecycle | Requires an Agent Drive server and explicit workspace model |

Use ArtifactFS-style systems when the main problem is opening repositories
quickly. Use AgentFS-style systems when the main problem is carrying a portable
session database. Use Agent Drive when the main problem is managing the worksite while
agents are still working.

## Quick Start

Build the binaries:

```bash
make build
```

The CLI and SDKs default to `http://127.0.0.1:9009`. For a local server, start
TiDB on port 4000 and run `make run-server-local`. For a remote deployment,
use its HTTPS endpoint and a key issued by that server.

To connect with an existing API key and mount a workspace:

```bash
bin/agent-drive ctx add --name dev --server http://127.0.0.1:9009 --api-key "$AGENT_DRIVE_API_KEY"
bin/agent-drive ctx use dev
bin/agent-drive mount --mode=fuse :/ ~/agent-drive
```

For region discovery, set `AGENT_DRIVE_REGION_MANIFEST_URL` or run
`agent-drive region list --manifest-url URL`. Self-updates require an explicit
HTTPS release root. Run `agent-drive update --check --base-url URL` to check
the version without installing it. The root must serve the version, checksums
and platform binaries under `/releases/`.

Simulate a sandbox handoff:

```bash
# Sandbox A
printf 'notes from run 42\n' > ~/agent-drive/run-42.txt
bin/agent-drive umount ~/agent-drive

# Sandbox B
bin/agent-drive mount --mode=fuse :/ ~/agent-drive
cat ~/agent-drive/run-42.txt
```

## Boundaries

- Agent Drive keeps workspace state. `agent-drive exec` runs remote commands, but it
  is not an agent loop or durable job system.
- It does not preserve live processes, sockets, terminals, or in-memory model context.
- It is not a Git replacement; Git remains the final review and history layer.
- It targets agent workspace workloads, not full general-purpose POSIX compatibility.
- Search and semantic metadata exist, but Agent Drive is not a vector-memory product.

## Documentation

- [LayerFS V1 design](docs/design/layered-filesystem-v1-design.md)
- [Pack/unpack profile spec](docs/design/pack-unpack-profile-spec.md)
- [Git fast clone workspace design](docs/design/git-fast-clone-workspace.md)
- [Quota CLI and API guide](docs/guides/quota.md)
- [Go SDK integration guide](docs/guides/go-sdk-integration.md)
- [Go SDK vs CLI parity notes](docs/guides/go-sdk-cli-parity.md)
- [Vault quickstart](docs/guides/vault-quickstart.md)
- [Remote exec](docs/guides/runtime-exec.md)

## Development

```bash
go test ./...
go test -race ./pkg/fuse ./pkg/backend ./pkg/server
```

Focused end-to-end suites live under `e2e/`, including FUSE write/read gates,
Git workflow gates, portable pack/unpack, and LayerFS smoke tests.

This repository uses the Go module path `github.com/Stevepyl/agent-drive`.
To use it from another Go project, follow the
[local SDK setup](docs/guides/go-sdk-integration.md#install).

## License

Apache 2.0.
