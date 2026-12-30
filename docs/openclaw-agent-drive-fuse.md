---
name: agent-drive-fuse-openclaw
version: 0.1.0
description: Use agent-drive FUSE as OpenClaw workspace storage for persistent files.
homepage: https://github.com/Stevepyl/agent-drive
---

# agent-drive FUSE for OpenClaw

Mount an agent-drive tenant locally, then point OpenClaw workspace paths into the mount so files survive host restarts and can be queried through agent-drive.

## Prerequisites

- `agent-drive` CLI installed and authenticated (`AGENT_DRIVE_SERVER`, `AGENT_DRIVE_API_KEY` or `agent-drive ctx`)
- `openclaw` CLI installed
- Linux: `fuse3` package installed (`fusermount3` available)

Install `agent-drive` using the standard entrypoint:

```bash
git clone https://github.com/Stevepyl/agent-drive.git
cd agent-drive
make build-cli
export PATH="$PWD/bin:$PATH"
agent-drive --version
```

## 1) Provision (or reuse) an agent-drive tenant

```bash
agent-drive create --name openclaw
agent-drive ctx use openclaw
```

## 2) Mount agent-drive

```bash
mkdir -p "$HOME/agent-drive-openclaw"
agent-drive mount "$HOME/agent-drive-openclaw"
```

The mount supervisor runs in the background by default.

## 3) Run OpenClaw in an isolated shell rooted on the mount

Do not overwrite your global shell `HOME`. Use a subshell so only OpenClaw
state/config writes into agent-drive.

```bash
mkdir -p "$HOME/agent-drive-openclaw/openclaw-home"
(
  export HOME="$HOME/agent-drive-openclaw/openclaw-home"
  openclaw --version
)
```

## 4) Skill/plugin operations (example)

```bash
(
  export HOME="$HOME/agent-drive-openclaw/openclaw-home"
  openclaw plugins --help
  openclaw plugins install @tencent-weixin/openclaw-weixin
  openclaw plugins list
)
```

If remote registry throttles (`429`) or plugin install is memory-heavy, retry later or use a larger instance.

## 5) Verify data is really in agent-drive

```bash
# Write via mounted path
echo "openclaw-fuse-ok" > "$HOME/agent-drive-openclaw/openclaw-home/fuse-check.txt"

# Read via agent-drive API/CLI path
agent-drive fs cat /openclaw-home/fuse-check.txt
```

If output is `openclaw-fuse-ok`, OpenClaw-visible files are persisted in agent-drive.

## 6) Unmount safely

```bash
agent-drive umount "$HOME/agent-drive-openclaw"
```

On Linux, agent-drive now prefers `fusermount3`, then falls back to `fusermount`, then `umount`.
