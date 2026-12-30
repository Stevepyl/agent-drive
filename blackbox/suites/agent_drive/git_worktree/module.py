from __future__ import annotations

from typing import Any

from harness.core import BlackboxError, Context

from suites.agent_drive._base import AgentDriveWorkflowBase


class AgentDriveGitWorktree(AgentDriveWorkflowBase):
    description = "agent-drive git worktree add/remove --fast on top of a fast-cloned FUSE repository."

    def run(self, ctx: Context) -> dict[str, Any]:
        bare = ctx.target.create_git_fixture("git-worktree-fixture")
        remote = ctx.target.remote_root(self.id)
        ctx.target.mkdir_remote(remote)
        handle = ctx.target.mount("agent_drive_git_worktree", remote, profile="coding-agent")
        try:
            repo = handle.mountpoint / "repo"
            result = ctx.target.agent_drive(
                "agent-drive-git-worktree-clone", ["git", "clone", "--fast", str(bare), str(repo)], timeout=self.timeout
            )
            if not result.ok:
                raise BlackboxError(f"agent-drive git clone --fast failed; see {result.stderr}")
            wt = handle.mountpoint / "repo-wt"
            result = ctx.target.agent_drive(
                "agent-drive-git-worktree-add",
                ["git", "worktree", "add", "--fast", str(repo), str(wt)],
                timeout=self.timeout,
            )
            if not result.ok:
                raise BlackboxError(f"agent-drive git worktree add --fast failed; see {result.stderr}")
            if not (wt / "README.md").exists():
                raise BlackboxError("worktree README missing")
            result = ctx.target.agent_drive(
                "agent-drive-git-worktree-remove",
                ["git", "worktree", "remove", "--fast", "--force", str(wt)],
                timeout=self.timeout,
            )
            if not result.ok:
                raise BlackboxError(f"agent-drive git worktree remove --fast failed; see {result.stderr}")
            return {"repo": str(repo), "worktree": str(wt)}
        finally:
            ctx.target.unmount(handle)
