package e2e

import (
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"testing"
)

func TestEveryScriptIsWiredOrManualOnly(t *testing.T) {
	manualOnly := map[string]string{
		"description-smoke-test.sh":           "Builds a separate TiDB, server and embedder stack.",
		"embedding-config-smoke-test.sh":      "Provisions a cloud tenant and calls a billed embedding provider.",
		"fuse-s3-express-append-log.sh":       "Mounts a hosted S3 Express Directory Bucket.",
		"git-feature-smoke-test.sh":           "Runs the extended Git workload on a dedicated FUSE mount.",
		"image-extract-config-smoke-test.sh":  "Uses tenant credentials and a billed image provider.",
		"native-smoke-test.sh":                "Provisions a tenant with TiDB Cloud credentials.",
		"object-auth-cos-hosted-test.sh":      "Requires Tencent credentials and a dedicated COS bucket.",
		"object-auth-s3-hosted-test.sh":       "Requires AWS credentials and a dedicated S3 bucket.",
		"object-auth-smoke-test.sh":           "Mints cloud STS credentials against a registered object backend.",
		"object-auth-tos-hosted-test.sh":      "Requires Volcengine credentials and a dedicated TOS bucket.",
		"s3-express-append-log-smoke-test.sh": "Requires a hosted S3 Express Directory Bucket.",
		"video-extract-config-smoke-test.sh":  "Requires a video fixture and a billed video provider.",
	}
	paths, err := filepath.Glob("*.sh")
	if err != nil {
		t.Fatal(err)
	}
	wired := map[string]bool{"smoke-all.sh": true}
	run := regexp.MustCompile(`(?m)^\s*(?:run_(?:fuse_)?case "[^"]+" "e2e/|bash "\$SCRIPT_DIR/)([\w.-]+\.sh)"`)
	source := regexp.MustCompile(`(?m)^\s*(?:source|\.) "\$SCRIPT_DIR/([\w.-]+\.sh)"`)
	for _, path := range paths {
		data, err := os.ReadFile(path)
		if err != nil {
			t.Fatal(err)
		}
		if path == "smoke-all.sh" || path == "fuse-release-gate.sh" {
			for _, match := range run.FindAllSubmatch(data, -1) {
				wired[string(match[1])] = true
			}
		}
		for _, match := range source.FindAllSubmatch(data, -1) {
			wired[string(match[1])] = true
		}
	}
	for _, path := range paths {
		if !wired[path] && manualOnly[path] == "" {
			t.Errorf("wire %s into a smoke runner or document its manual prerequisites", path)
		}
	}
}

func TestHermeticScriptSelfTests(t *testing.T) {
	for _, tc := range []struct{ program, path string }{
		{"bash", "../scripts/test-hosted-config-smoke-guards.sh"},
		{"bash", "durability-contract-test.sh"},
		{"bash", "remote-residue-test.sh"},
		{"python3", "../scripts/compare_fuse_performance_metrics_test.py"},
	} {
		t.Run(filepath.Base(tc.path), func(t *testing.T) {
			t.Setenv("PYTHONDONTWRITEBYTECODE", "1")
			if output, err := exec.Command(tc.program, tc.path).CombinedOutput(); err != nil {
				t.Fatalf("%v\n%s", err, output)
			}
		})
	}
}
