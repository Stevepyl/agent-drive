//go:build !linux

package cli

func hardenMountCredentialProcess() error { return scrubMountCredentialEnvironment() }
