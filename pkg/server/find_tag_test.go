package server

import (
	"net/http/httptest"
	"net/url"
	"slices"
	"testing"

	"github.com/Stevepyl/agent-drive/pkg/client"
)

func TestFindByTag(t *testing.T) {
	server := httptest.NewServer(newTestServer(t))
	t.Cleanup(server.Close)
	c := client.New(server.URL, "")
	for path, tags := range map[string]map[string]string{
		"/prod":     {"env": "prod"},
		"/dev":      {"env": "dev"},
		"/untagged": nil,
	} {
		if err := c.WriteCtxConditionalWithTags(t.Context(), path, []byte("data"), -1, tags); err != nil {
			t.Fatalf("upload %s: %v", path, err)
		}
	}

	for tag, want := range map[string][]string{
		"env=prod": {"/prod"},
		"env":      {"/dev", "/prod"},
		"env=pro":  nil,
		"env=":     {"/dev", "/prod"},
	} {
		results, err := c.Find("/", url.Values{"tag": {tag}})
		if err != nil {
			t.Fatalf("find tag %q: %v", tag, err)
		}
		var paths []string
		for _, result := range results {
			paths = append(paths, result.Path)
		}
		slices.Sort(paths)
		if !slices.Equal(paths, want) {
			t.Errorf("find tag %q = %v, want %v", tag, paths, want)
		}
	}
}
