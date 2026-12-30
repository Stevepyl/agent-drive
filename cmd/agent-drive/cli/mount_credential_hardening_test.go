package cli

import (
	"os"
	"testing"
)

func TestScrubMountCredentialEnvironment(t *testing.T) {
	for _, name := range []string{"AGENT_DRIVE_API_KEY", "AGENT_DRIVE_VAULT_TOKEN", "AGENT_DRIVE_SERVER"} {
		t.Setenv(name, "must-not-remain")
	}
	if err := scrubMountCredentialEnvironment(); err != nil {
		t.Fatal(err)
	}
	for _, name := range []string{"AGENT_DRIVE_API_KEY", "AGENT_DRIVE_VAULT_TOKEN", "AGENT_DRIVE_SERVER"} {
		if _, exists := os.LookupEnv(name); exists {
			t.Fatalf("%s remains in mount process environment", name)
		}
	}
}
