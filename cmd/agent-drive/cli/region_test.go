package cli

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestRegionListTextAndJSON(t *testing.T) {
	manifest := newRegionManifestTestServer(t, []RegionManifestEntry{
		{
			RegionCode:    "ali-ap-southeast-1",
			Mode:          RegionModeTiDBCloudNative,
			ServerURL:     "https://native-sg.example",
			CloudProvider: "alicloud",
			TiDBRegion:    "ap-southeast-1",
		},
		{
			RegionCode:    "aws-us-east-1",
			Mode:          RegionModeAnonymous,
			ServerURL:     "https://public.example",
			CloudProvider: "aws",
			TiDBRegion:    "us-east-1",
		},
	})
	defer manifest.Close()

	textOut, err := captureStdoutE(t, func() error {
		return Region([]string{"list", "--manifest-url", manifest.URL})
	})
	if err != nil {
		t.Fatalf("region list: %v", err)
	}
	for _, want := range []string{
		"REGION",
		"MODE",
		"SERVER",
		"ali-ap-southeast-1",
		"TiDBCloud",
		"Anonymous",
		"https://public.example",
	} {
		if !strings.Contains(textOut, want) {
			t.Fatalf("text output = %q, want substring %q", textOut, want)
		}
	}
	if strings.Contains(textOut, "NAME") {
		t.Fatalf("text output = %q, want no NAME column", textOut)
	}
	if strings.Contains(textOut, "tidb_cloud_native") || strings.Contains(textOut, "anonymous") {
		t.Fatalf("text output = %q, want mapped mode labels", textOut)
	}

	jsonOut, err := captureStdoutE(t, func() error {
		return Region([]string{"list", "--manifest-url", manifest.URL, "--json"})
	})
	if err != nil {
		t.Fatalf("region list --json: %v", err)
	}
	var regions []regionListOutputEntry
	if err := json.Unmarshal([]byte(jsonOut), &regions); err != nil {
		t.Fatalf("decode json output: %v\n%s", err, jsonOut)
	}
	if len(regions) != 2 {
		t.Fatalf("json regions len = %d, want 2\n%s", len(regions), jsonOut)
	}
	if regions[0].RegionCode != "ali-ap-southeast-1" || regions[0].Mode != "TiDBCloud" || regions[0].ServerURL != "https://native-sg.example" {
		t.Fatalf("json region[0] = %#v", regions[0])
	}
	if regions[1].RegionCode != "aws-us-east-1" || regions[1].Mode != "Anonymous" || regions[1].ServerURL != "https://public.example" {
		t.Fatalf("json region[1] = %#v", regions[1])
	}
}

func TestRegionModeLabel(t *testing.T) {
	cases := []struct {
		mode string
		want string
	}{
		{mode: RegionModeAnonymous, want: "Anonymous"},
		{mode: RegionModeStarterLegacy, want: "Anonymous"},
		{mode: RegionModeTiDBCloudNative, want: "TiDBCloud"},
		{mode: "custom", want: "custom"},
	}
	for _, tc := range cases {
		if got := regionModeLabel(tc.mode); got != tc.want {
			t.Fatalf("regionModeLabel(%q) = %q, want %q", tc.mode, got, tc.want)
		}
	}
}

func TestRegionListRequiresManifest(t *testing.T) {
	t.Setenv(EnvRegionManifestURL, "")
	if err := Region([]string{"list"}); err == nil || !strings.Contains(err.Error(), EnvRegionManifestURL) {
		t.Fatalf("missing manifest error = %v", err)
	}
}

func TestRegionListReportsUnavailableManifest(t *testing.T) {
	server := httptest.NewServer(http.NotFoundHandler())
	defer server.Close()
	t.Setenv(EnvRegionManifestURL, server.URL)
	if err := Region([]string{"list", "--json"}); err == nil || !strings.Contains(err.Error(), "HTTP 404") {
		t.Fatalf("unavailable manifest error = %v", err)
	}
}

func TestValidateRegionManifestAllowsSameRegionDifferentModes(t *testing.T) {
	err := validateRegionManifest(&RegionManifest{
		Service: "agent-drive",
		Default: &RegionManifestDefault{
			RegionCode: "aws-us-east-1",
			Mode:       RegionModeAnonymous,
		},
		Regions: []RegionManifestEntry{
			{RegionCode: "aws-us-east-1", Mode: RegionModeAnonymous, ServerURL: "https://public.example"},
			{RegionCode: "aws-us-east-1", Mode: RegionModeTiDBCloudNative, ServerURL: "https://native.example"},
		},
	})
	if err != nil {
		t.Fatalf("validateRegionManifest: %v", err)
	}
}

func TestValidateRegionManifestAcceptsLegacyAnonymousDefault(t *testing.T) {
	err := validateRegionManifest(&RegionManifest{
		Service: "agent-drive",
		Default: &RegionManifestDefault{
			RegionCode: "aws-us-east-1",
			Mode:       RegionModeStarterLegacy,
		},
		Regions: []RegionManifestEntry{
			{RegionCode: "aws-us-east-1", Mode: RegionModeStarterLegacy, ServerURL: "https://public.example"},
			{RegionCode: "aws-us-east-1", Mode: RegionModeTiDBCloudNative, ServerURL: "https://native.example"},
		},
	})
	if err != nil {
		t.Fatalf("validateRegionManifest: %v", err)
	}
}

func TestValidateRegionManifestRejectsMissingDefaultEntry(t *testing.T) {
	err := validateRegionManifest(&RegionManifest{
		Service: "agent-drive",
		Default: &RegionManifestDefault{
			RegionCode: "aws-us-east-1",
			Mode:       RegionModeTiDBCloudNative,
		},
		Regions: []RegionManifestEntry{
			{RegionCode: "aws-us-east-1", Mode: RegionModeAnonymous, ServerURL: "https://public.example"},
		},
	})
	if err == nil {
		t.Fatal("validateRegionManifest error = nil, want missing default entry error")
	}
	if !strings.Contains(err.Error(), "region manifest default") {
		t.Fatalf("validateRegionManifest error = %q", err)
	}
}

func TestValidateRegionManifestRejectsDuplicateRegionMode(t *testing.T) {
	err := validateRegionManifest(&RegionManifest{
		Service: "agent-drive",
		Regions: []RegionManifestEntry{
			{RegionCode: "aws-us-east-1", Mode: RegionModeAnonymous, ServerURL: "https://anonymous-a.example"},
			{RegionCode: "aws-us-east-1", Mode: RegionModeAnonymous, ServerURL: "https://anonymous-b.example"},
		},
	})
	if err == nil {
		t.Fatal("validateRegionManifest error = nil, want duplicate key error")
	}
	if !strings.Contains(err.Error(), "duplicate region_code") {
		t.Fatalf("validateRegionManifest error = %q", err)
	}
}

func TestValidateRegionManifestRejectsDuplicateLegacyAnonymousMode(t *testing.T) {
	err := validateRegionManifest(&RegionManifest{
		Service: "agent-drive",
		Regions: []RegionManifestEntry{
			{RegionCode: "aws-us-east-1", Mode: RegionModeAnonymous, ServerURL: "https://anonymous-a.example"},
			{RegionCode: "aws-us-east-1", Mode: RegionModeStarterLegacy, ServerURL: "https://anonymous-b.example"},
		},
	})
	if err == nil {
		t.Fatal("validateRegionManifest error = nil, want duplicate key error")
	}
	if !strings.Contains(err.Error(), "duplicate region_code") {
		t.Fatalf("validateRegionManifest error = %q", err)
	}
}

func TestSelectRegionServerMatchesRegionAndExactMode(t *testing.T) {
	entry, err := selectRegionServer([]RegionManifestEntry{
		{RegionCode: "aws-us-east-1", Mode: RegionModeAnonymous, ServerURL: "https://public.example"},
		{RegionCode: "aws-us-east-1", Mode: RegionModeTiDBCloudNative, ServerURL: "https://native.example"},
	}, "aws-us-east-1", RegionModeAnonymous)
	if err != nil {
		t.Fatalf("selectRegionServer: %v", err)
	}
	if entry.ServerURL != "https://public.example" {
		t.Fatalf("server = %q, want anonymous", entry.ServerURL)
	}
}

func TestSelectRegionServerAcceptsLegacyAnonymousMode(t *testing.T) {
	entry, err := selectRegionServer([]RegionManifestEntry{
		{RegionCode: "aws-us-east-1", Mode: RegionModeStarterLegacy, ServerURL: "https://legacy-anonymous.example"},
		{RegionCode: "aws-us-east-1", Mode: RegionModeTiDBCloudNative, ServerURL: "https://native.example"},
	}, "aws-us-east-1", RegionModeAnonymous)
	if err != nil {
		t.Fatalf("selectRegionServer: %v", err)
	}
	if entry.ServerURL != "https://legacy-anonymous.example" {
		t.Fatalf("server = %q, want legacy anonymous", entry.ServerURL)
	}
}

func TestSelectRegionServerPreservesRequestedModeInError(t *testing.T) {
	_, err := selectRegionServer([]RegionManifestEntry{
		{RegionCode: "aws-us-east-1", Mode: RegionModeTiDBCloudNative, ServerURL: "https://native.example"},
	}, "aws-us-east-1", RegionModeStarterLegacy)
	if err == nil {
		t.Fatal("selectRegionServer error = nil, want unsupported mode error")
	}
	if !strings.Contains(err.Error(), `mode "tidb_cloud_starter"`) {
		t.Fatalf("selectRegionServer error = %q", err)
	}
	if strings.Contains(err.Error(), `mode "anonymous"`) {
		t.Fatalf("selectRegionServer error = %q, should preserve requested mode", err)
	}
}

func TestSelectRegionServerDoesNotAcceptLegacyNativeMode(t *testing.T) {
	legacyNativeMode := strings.Replace(RegionModeTiDBCloudNative, "tidb_cloud", "tidbcloud", 1)
	_, err := selectRegionServer([]RegionManifestEntry{
		{RegionCode: "aws-us-east-1", Mode: legacyNativeMode, ServerURL: "https://legacy-native.example"},
	}, "aws-us-east-1", RegionModeTiDBCloudNative)
	if err == nil {
		t.Fatal("selectRegionServer error = nil, want unsupported mode error")
	}
	if !strings.Contains(err.Error(), `does not support mode "tidb_cloud_native"`) {
		t.Fatalf("selectRegionServer error = %q", err)
	}
}

func TestRegionListRejectsInvalidManifest(t *testing.T) {
	manifest := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{"service":"agent-drive","regions":[{"region_code":"aws-us-east-1","mode":"tidb_cloud_native"}]}`))
	}))
	defer manifest.Close()

	_, err := captureStdoutE(t, func() error {
		return Region([]string{"list", "--manifest-url", manifest.URL})
	})
	if err == nil {
		t.Fatal("region list error = nil, want invalid manifest error")
	}
	if !strings.Contains(err.Error(), "missing server_url") {
		t.Fatalf("region list error = %q", err)
	}
}
