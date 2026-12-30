package cli

import (
	"fmt"
	"os"
)

func scrubMountCredentialEnvironment() error {
	for _, name := range []string{"AGENT_DRIVE_API_KEY", "AGENT_DRIVE_VAULT_TOKEN", "AGENT_DRIVE_SERVER"} {
		if err := os.Unsetenv(name); err != nil {
			return fmt.Errorf("unset %s: %w", name, err)
		}
	}
	return nil
}
