package cli

import (
	"bytes"
	"crypto/sha256"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestUpdateCheckReportsAvailable(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/releases/version" {
			http.NotFound(w, r)
			return
		}
		_, _ = fmt.Fprintln(w, "v0.2.0")
	}))
	defer srv.Close()

	var stdout bytes.Buffer
	err := updateWithDeps([]string{"--check"}, updateDeps{
		baseURL:              srv.URL,
		currentVersion:       "v0.1.0",
		goos:                 "linux",
		goarch:               "amd64",
		httpClient:           srv.Client(),
		stdout:               &stdout,
		allowInsecureBaseURL: true,
	})
	if err != nil {
		t.Fatalf("update --check: %v", err)
	}
	if !strings.Contains(stdout.String(), "agent-drive update available: v0.1.0 -> v0.2.0") {
		t.Errorf("stdout = %q, want update-available line", stdout.String())
	}
}

func TestUpdateHelpFlagAfterOptionPrintsUsage(t *testing.T) {
	var stdout bytes.Buffer
	err := updateWithDeps([]string{"--check", "-h"}, updateDeps{
		stdout: &stdout,
	})
	if err != nil {
		t.Fatalf("update --check -h: %v", err)
	}
	if !strings.Contains(stdout.String(), "usage: agent-drive update") {
		t.Errorf("stdout = %q, want update usage", stdout.String())
	}
}

func TestUpdateDownloadsVerifiesAndReplacesExecutable(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	payload := []byte("#!/bin/sh\necho new-agent-drive\n")
	sum := sha256.Sum256(payload)
	target := filepath.Join(t.TempDir(), "agent-drive")
	if err := os.WriteFile(target, []byte("old-agent-drive"), 0o755); err != nil {
		t.Fatalf("write target: %v", err)
	}

	srv := httptest.NewServer(updateTestReleaseHandler(t, payload, fmt.Sprintf("%x", sum[:])))
	defer srv.Close()

	var stdout bytes.Buffer
	err := updateWithDeps(nil, updateDeps{
		baseURL:              srv.URL,
		currentVersion:       "v0.1.0",
		goos:                 "linux",
		goarch:               "amd64",
		executable:           func() (string, error) { return target, nil },
		httpClient:           srv.Client(),
		stdout:               &stdout,
		allowInsecureBaseURL: true,
		replaceExecutable: func(newPath, targetPath string) error {
			if err := os.Remove(targetPath); err != nil {
				return err
			}
			return os.Rename(newPath, targetPath)
		},
	})
	if err != nil {
		t.Fatalf("update: %v", err)
	}
	got, err := os.ReadFile(target)
	if err != nil {
		t.Fatalf("read target: %v", err)
	}
	if string(got) != string(payload) {
		t.Errorf("updated binary = %q, want %q", got, payload)
	}
	if !strings.Contains(stdout.String(), "agent-drive updated: v0.1.0 -> v0.2.0") {
		t.Errorf("stdout = %q, want update success line", stdout.String())
	}
}

func TestUpdateRejectsChecksumMismatch(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	target := filepath.Join(t.TempDir(), "agent-drive")
	if err := os.WriteFile(target, []byte("old-agent-drive"), 0o755); err != nil {
		t.Fatalf("write target: %v", err)
	}

	srv := httptest.NewServer(updateTestReleaseHandler(t, []byte("new-agent-drive"), strings.Repeat("0", 64)))
	defer srv.Close()

	err := updateWithDeps(nil, updateDeps{
		baseURL:              srv.URL,
		currentVersion:       "v0.1.0",
		goos:                 "linux",
		goarch:               "amd64",
		executable:           func() (string, error) { return target, nil },
		httpClient:           srv.Client(),
		stdout:               &bytes.Buffer{},
		allowInsecureBaseURL: true,
		replaceExecutable: func(string, string) error {
			t.Fatal("replaceExecutable must not run after checksum mismatch")
			return nil
		},
	})
	if err == nil || !strings.Contains(err.Error(), "checksum mismatch") {
		t.Errorf("update error = %v, want checksum mismatch", err)
	}
	got, err := os.ReadFile(target)
	if err != nil {
		t.Fatalf("read target: %v", err)
	}
	if string(got) != "old-agent-drive" {
		t.Errorf("target changed after checksum mismatch: %q", got)
	}
}

func TestUpdateDoesNotInstallDowngradeWithoutForce(t *testing.T) {
	payload := []byte("older-agent-drive")
	sum := sha256.Sum256(payload)
	var requests []string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		requests = append(requests, r.URL.Path)
		updateTestReleaseHandlerWithVersion(t, "v0.8.0", payload, fmt.Sprintf("%x", sum[:]))(w, r)
	}))
	defer srv.Close()

	var stdout bytes.Buffer
	err := updateWithDeps(nil, updateDeps{
		baseURL:              srv.URL,
		currentVersion:       "v0.9.0",
		goos:                 "linux",
		goarch:               "amd64",
		httpClient:           srv.Client(),
		stdout:               &stdout,
		allowInsecureBaseURL: true,
		replaceExecutable: func(string, string) error {
			t.Fatal("replaceExecutable must not run for downgrade without --force")
			return nil
		},
	})
	if err != nil {
		t.Fatalf("update downgrade: %v", err)
	}
	if !strings.Contains(stdout.String(), "v0.8.0 is older than current v0.9.0; use --force") {
		t.Errorf("stdout = %q, want downgrade message", stdout.String())
	}
	if got, want := strings.Join(requests, ","), "/releases/version"; got != want {
		t.Errorf("requests = %q, want only %q", got, want)
	}
}

func TestUpdateForceInstallsDowngrade(t *testing.T) {
	payload := []byte("older-agent-drive")
	sum := sha256.Sum256(payload)
	target := filepath.Join(t.TempDir(), "agent-drive")
	if err := os.WriteFile(target, []byte("current-agent-drive"), 0o755); err != nil {
		t.Fatalf("write target: %v", err)
	}
	srv := httptest.NewServer(updateTestReleaseHandlerWithVersion(t, "v0.8.0", payload, fmt.Sprintf("%x", sum[:])))
	defer srv.Close()

	err := updateWithDeps([]string{"--force"}, updateDeps{
		baseURL:              srv.URL,
		currentVersion:       "v0.9.0",
		goos:                 "linux",
		goarch:               "amd64",
		executable:           func() (string, error) { return target, nil },
		httpClient:           srv.Client(),
		stdout:               &bytes.Buffer{},
		allowInsecureBaseURL: true,
		replaceExecutable: func(newPath, targetPath string) error {
			if err := os.Remove(targetPath); err != nil {
				return err
			}
			return os.Rename(newPath, targetPath)
		},
	})
	if err != nil {
		t.Fatalf("update --force downgrade: %v", err)
	}
	got, err := os.ReadFile(target)
	if err != nil {
		t.Fatalf("read target: %v", err)
	}
	if string(got) != string(payload) {
		t.Errorf("updated binary = %q, want %q", got, payload)
	}
}

func TestUpdateRejectsInsecureBaseURLByDefault(t *testing.T) {
	var requests []string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		requests = append(requests, r.URL.Path)
		http.NotFound(w, r)
	}))
	defer srv.Close()

	err := updateWithDeps([]string{"--check"}, updateDeps{
		baseURL:        srv.URL,
		currentVersion: "v0.1.0",
		goos:           "linux",
		goarch:         "amd64",
		httpClient:     srv.Client(),
		stdout:         &bytes.Buffer{},
	})
	if err == nil || !strings.Contains(err.Error(), "must use https") {
		t.Fatalf("update error = %v, want HTTPS requirement", err)
	}
	if len(requests) != 0 {
		t.Fatalf("requests = %v, want none before HTTPS validation", requests)
	}
}

func TestCompareReleaseVersions(t *testing.T) {
	tests := []struct {
		name    string
		current string
		latest  string
		want    releaseRelation
	}{
		{name: "newer", current: "v0.1.0", latest: "v0.2.0", want: releaseNewer},
		{name: "same ignores build", current: "v0.2.0+local", latest: "0.2.0", want: releaseSame},
		{name: "older", current: "v0.9.0", latest: "v0.8.0", want: releaseOlder},
		{name: "release newer than prerelease", current: "v1.0.0-rc.1", latest: "v1.0.0", want: releaseNewer},
		{name: "semver latest updates non-semver current", current: "dev", latest: "v0.2.0", want: releaseNewer},
		{name: "unknown latest", current: "v0.2.0", latest: "new123", want: releaseUnknown},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if got := compareReleaseVersions(tt.current, tt.latest); got != tt.want {
				t.Fatalf("compareReleaseVersions(%q, %q) = %v, want %v", tt.current, tt.latest, got, tt.want)
			}
		})
	}
}

func TestUpdateRejectsEnvBaseURLWithoutRequests(t *testing.T) {
	var requests int
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		requests++
		http.NotFound(w, r)
	}))
	defer srv.Close()

	// An inherited environment variable cannot select the update source.
	t.Setenv("AGENT_DRIVE_UPDATE_BASE_URL", srv.URL)

	var stderr bytes.Buffer
	err := updateWithDeps([]string{"--check"}, updateDeps{
		currentVersion:       "v0.1.0",
		goos:                 "linux",
		goarch:               "amd64",
		httpClient:           srv.Client(),
		stdout:               &bytes.Buffer{},
		stderr:               &stderr,
		allowInsecureBaseURL: true,
	})
	if err == nil || !strings.Contains(err.Error(), "--base-url") {
		t.Fatalf("update error = %v, want explicit release root", err)
	}
	if requests != 0 {
		t.Fatalf("requests = %d, want none without explicit --base-url", requests)
	}
}

func TestUpdateExplicitBaseURLAllowsCustomHost(t *testing.T) {
	payload := []byte("new-agent-drive")
	sum := sha256.Sum256(payload)
	target := filepath.Join(t.TempDir(), "agent-drive")
	if err := os.WriteFile(target, []byte("old-agent-drive"), 0o755); err != nil {
		t.Fatalf("write target: %v", err)
	}

	srv := httptest.NewServer(updateTestReleaseHandler(t, payload, fmt.Sprintf("%x", sum[:])))
	defer srv.Close()

	var stderr bytes.Buffer
	err := updateWithDeps([]string{"--base-url", srv.URL}, updateDeps{
		currentVersion:       "v0.1.0",
		goos:                 "linux",
		goarch:               "amd64",
		executable:           func() (string, error) { return target, nil },
		httpClient:           srv.Client(),
		stdout:               &bytes.Buffer{},
		stderr:               &stderr,
		allowInsecureBaseURL: true,
		replaceExecutable: func(newPath, targetPath string) error {
			if err := os.Remove(targetPath); err != nil {
				return err
			}
			return os.Rename(newPath, targetPath)
		},
	})
	if err != nil {
		t.Fatalf("update with explicit --base-url: %v", err)
	}
	got, err := os.ReadFile(target)
	if err != nil {
		t.Fatalf("read target: %v", err)
	}
	if string(got) != string(payload) {
		t.Errorf("updated binary = %q, want %q", got, payload)
	}
	if !strings.Contains(stderr.String(), "custom release root") {
		t.Errorf("stderr = %q, want custom release root warning", stderr.String())
	}
}

type updateRedirectTransport struct {
	target string
	body   string
	hops   int
}

func (tr *updateRedirectTransport) RoundTrip(req *http.Request) (*http.Response, error) {
	tr.hops++
	if tr.hops == 1 && tr.target != "" {
		return &http.Response{
			StatusCode: http.StatusFound,
			Header:     http.Header{"Location": []string{tr.target}},
			Body:       io.NopCloser(strings.NewReader("")),
			Request:    req,
		}, nil
	}
	return &http.Response{
		StatusCode: http.StatusOK,
		Header:     http.Header{},
		Body:       io.NopCloser(strings.NewReader(tr.body)),
		Request:    req,
	}, nil
}

func TestUpdatePinsRedirectsToChosenHost(t *testing.T) {
	tests := []struct {
		name     string
		location string
		wantErr  string
	}{
		{name: "same host", location: "https://AGENT-DRIVE.EXAMPLE/latest/version"},
		{name: "subdomain", location: "https://releases.agent-drive.example/version", wantErr: "release host changed"},
		{name: "lookalike", location: "https://agent-drive.example.other.example/version", wantErr: "release host changed"},
		{name: "userinfo", location: "https://agent-drive.example@other.example/version", wantErr: "release host changed"},
		{name: "different port", location: "https://agent-drive.example:8080/version", wantErr: "release host changed"},
		{name: "unpinned host", location: "https://releases.attacker.example/version", wantErr: "release host changed"},
		{name: "https downgrade", location: "http://agent-drive.example/version", wantErr: "require https"},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			transport := &updateRedirectTransport{target: tt.location, body: "v0.2.0\n"}
			var stdout bytes.Buffer
			err := updateWithDeps([]string{"--check"}, updateDeps{
				baseURL:        "https://agent-drive.example",
				currentVersion: "v0.1.0",
				goos:           "linux",
				goarch:         "amd64",
				httpClient:     &http.Client{Transport: transport},
				stdout:         &stdout,
			})
			if tt.wantErr != "" {
				if err == nil || !strings.Contains(err.Error(), tt.wantErr) {
					t.Fatalf("update error = %v, want %q", err, tt.wantErr)
				}
				if transport.hops != 1 {
					t.Fatalf("hops = %d, want the redirect to be refused before it is followed", transport.hops)
				}
				return
			}
			if err != nil {
				t.Fatalf("update --check through a pinned redirect: %v", err)
			}
			if transport.hops != 2 {
				t.Fatalf("hops = %d, want the pinned redirect to be followed", transport.hops)
			}
			if !strings.Contains(stdout.String(), "update available: v0.1.0 -> v0.2.0") {
				t.Errorf("stdout = %q, want update-available line", stdout.String())
			}
		})
	}
}

func TestParseChecksumsRejectsPathQualifiedArtifactNames(t *testing.T) {
	sum := strings.Repeat("a", sha256.Size*2)
	_, err := parseChecksums([]byte(fmt.Sprintf("%s  releases/agent-drive-linux-amd64\n", sum)))
	if err == nil || !strings.Contains(err.Error(), "must be a release artifact filename") {
		t.Fatalf("parseChecksums error = %v, want artifact filename error", err)
	}
}

func TestParseChecksumsRejectsDuplicateArtifactNames(t *testing.T) {
	first := strings.Repeat("a", sha256.Size*2)
	second := strings.Repeat("b", sha256.Size*2)
	_, err := parseChecksums([]byte(fmt.Sprintf("%s  agent-drive-linux-amd64\n%s  agent-drive-linux-amd64\n", first, second)))
	if err == nil || !strings.Contains(err.Error(), "duplicate checksum") {
		t.Fatalf("parseChecksums error = %v, want duplicate checksum error", err)
	}
}

func updateTestReleaseHandler(t *testing.T, payload []byte, checksum string) http.HandlerFunc {
	t.Helper()
	return updateTestReleaseHandlerWithVersion(t, "v0.2.0", payload, checksum)
}

func updateTestReleaseHandlerWithVersion(t *testing.T, version string, payload []byte, checksum string) http.HandlerFunc {
	t.Helper()
	return func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/releases/version":
			_, _ = fmt.Fprintln(w, version)
		case "/releases/checksums.txt":
			_, _ = fmt.Fprintf(w, "%s  agent-drive-linux-amd64\n", checksum)
		case "/releases/agent-drive-linux-amd64":
			_, _ = w.Write(payload)
		default:
			http.NotFound(w, r)
		}
	}
}
