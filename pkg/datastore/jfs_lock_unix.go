package datastore

import "syscall"

// POSIX lock types in the JuiceFS meta protocol.
const (
	jfsLockUnlock = uint32(syscall.F_UNLCK)
	jfsLockWrite  = uint32(syscall.F_WRLCK)
)
