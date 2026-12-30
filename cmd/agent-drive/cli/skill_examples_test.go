package cli

import (
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"

	"github.com/Stevepyl/agent-drive/pkg/client"
)

func TestSkillFSExamples(t *testing.T) {
	commands := map[string]func(*client.Client, []string) error{
		"layer": Layer, "find": Find, "grep": Grep, "ls": Ls, "stat": Stat, "tasks": Tasks,
	}
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusTeapot)
	}))
	t.Cleanup(server.Close)
	c := client.New(server.URL, "")
	files, err := filepath.Glob("../../../docs/skills/*.md")
	if err != nil || len(files) == 0 {
		t.Fatalf("locate skill documents: %v (found %d)", err, len(files))
	}
	for _, file := range files {
		data, err := os.ReadFile(file)
		if err != nil {
			t.Fatal(err)
		}
		for i, line := range strings.Split(string(data), "\n") {
			for j, span := range strings.Split(line, "`") {
				if j > 0 && j%2 == 0 {
					continue
				}
				example, ok := strings.CutPrefix(strings.TrimSpace(span), "agent-drive fs ")
				if !ok {
					continue
				}
				verb, _, hasArgs := strings.Cut(example, " ")
				run := commands[verb]
				if run == nil || (j%2 == 1 && !hasArgs && !strings.HasPrefix(line, "|")) {
					continue
				}
				t.Run(fmt.Sprintf("%s:%d/%s", filepath.Base(file), i+1, verb), func(t *testing.T) {
					const tokenize = "import json, shlex, sys; print(json.dumps(shlex.split(sys.argv[1], comments=True)))"
					out, err := exec.Command("python3", "-c", tokenize, example).Output()
					if err != nil {
						t.Fatalf("parse %q: %v", example, err)
					}
					var argv []string
					if err := json.Unmarshal(out, &argv); err != nil {
						t.Fatal(err)
					}
					err = run(c, argv[1:])
					var status *client.StatusError
					if !errors.As(err, &status) || status.StatusCode != http.StatusTeapot {
						t.Errorf("agent-drive fs %s: expected request to the test server, got %v", example, err)
					}
				})
			}
		}
	}
}
