package cli

import (
	agentdrivefuse "github.com/Stevepyl/agent-drive/pkg/fuse"
)

func probeMountPointReadyCLI(mountPoint string) bool {
	return agentdrivefuse.ProbeMountPointReady(mountPoint) == nil
}

func mountPointStillActiveImpl(mountPoint string) bool {
	// Authoritative kernel mount-table check: the previous stat-based probe
	// reported lazily (MNT_DETACH) detached mounts as inactive while their
	// kernel entry lingered until the last reference was reaped, letting
	// umount return success for a still-listed mount (#928).
	return agentdrivefuse.KernelMountTableHas(mountPoint)
}

func forceUnmountMountPointCLI(mountPoint string) {
	agentdrivefuse.ForceUnmountLazy(mountPoint)
}

func unmountSyscallCLI(mountPoint string) error {
	return agentdrivefuse.UnmountSyscall(mountPoint, false)
}

func ensureCleanMountPointCLI(mountPoint string) (bool, error) {
	return agentdrivefuse.EnsureCleanMountpoint(mountPoint)
}
