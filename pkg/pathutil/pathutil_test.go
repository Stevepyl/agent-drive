package pathutil

import (
	"strings"
	"testing"
	"unicode/utf8"

	"golang.org/x/text/unicode/norm"
)

var canonicalizeCases = []struct {
	in   string
	want string
	err  bool
}{
	{"", "/", false},
	{"/", "/", false},
	{"/data/file.txt", "/data/file.txt", false},
	{"data/file.txt", "/data/file.txt", false},
	{"/cafe\u0301", "/café", false},
	{"/bad\xff", "", true},
	{"/data//file.txt", "/data/file.txt", false},
	{"/data/../file.txt", "", true},
	{"/data/./file.txt", "", true},
	{"/data/file\x00.txt", "", true},
	{"/data/file\x01.txt", "", true},
	{"/data/file\nname.txt", "/data/file\nname.txt", false},
	{"/data/file\r\nname.txt", "/data/file\r\nname.txt", false},
	{"/data/file\rname.txt", "/data/file\rname.txt", false},
	{"/data/file\tname.txt", "/data/file\tname.txt", false},
	{"/data/ leading.txt", "/data/ leading.txt", false},
	{"/data/trailing.txt ", "/data/trailing.txt ", false},
	{"  ", "/  ", false},
	{"/data/file\x02name.txt", "", true},
	{"/data/file\x1fname.txt", "", true},
	{"/data/file\x7fname.txt", "/data/file\x7fname.txt", false},
	{"/data\\file.txt", "", true},
	{"/data/file.txt/", "/data/file.txt", false},
}

func TestCanonicalize(t *testing.T) {
	for _, tt := range canonicalizeCases {
		got, err := Canonicalize(tt.in)
		if tt.err && err == nil {
			t.Errorf("Canonicalize(%q) expected error", tt.in)
		}
		if !tt.err && err != nil {
			t.Errorf("Canonicalize(%q) unexpected error: %v", tt.in, err)
		}
		if got != tt.want {
			t.Errorf("Canonicalize(%q) = %q, want %q", tt.in, got, tt.want)
		}
	}
}

var canonicalizeDirCases = []struct {
	in   string
	want string
}{
	{"/", "/"},
	{"/data", "/data/"},
	{"/data/", "/data/"},
	{"/data/sub", "/data/sub/"},
}

func TestCanonicalizeDir(t *testing.T) {
	for _, tt := range canonicalizeDirCases {
		got, err := CanonicalizeDir(tt.in)
		if err != nil {
			t.Errorf("CanonicalizeDir(%q) error: %v", tt.in, err)
		}
		if got != tt.want {
			t.Errorf("CanonicalizeDir(%q) = %q, want %q", tt.in, got, tt.want)
		}
	}
}

func FuzzCanonicalize(f *testing.F) {
	for _, tt := range canonicalizeCases {
		f.Add(tt.in)
	}
	for _, tt := range canonicalizeDirCases {
		f.Add(tt.in)
	}
	f.Fuzz(func(t *testing.T, raw string) {
		file, fileErr := Canonicalize(raw)
		dir, dirErr := CanonicalizeDir(raw)
		if (fileErr == nil) != (dirErr == nil) {
			t.Fatalf("Canonicalize(%q) error = %v, CanonicalizeDir error = %v", raw, fileErr, dirErr)
		}
		if fileErr != nil {
			return
		}

		if !strings.HasPrefix(file, "/") || strings.Contains(file, "//") {
			t.Fatalf("invalid separators in %q", file)
		}
		if !utf8.ValidString(file) || !norm.NFC.IsNormalString(file) {
			t.Fatalf("expected NFC UTF-8, got %q", file)
		}
		for segment := range strings.SplitSeq(file, "/") {
			if segment == "." || segment == ".." {
				t.Fatalf("unexpected %q segment in %q", segment, file)
			}
		}
		for _, r := range file {
			if r == '\\' || (r < ' ' && r != '\n' && r != '\t' && r != '\r') {
				t.Fatalf("unexpected %q in %q", r, file)
			}
		}

		wantDir := file
		if file != "/" {
			if strings.HasSuffix(file, "/") {
				t.Fatalf("unexpected trailing slash in %q", file)
			}
			wantDir += "/"
		}
		if dir != wantDir {
			t.Fatalf("CanonicalizeDir(%q) = %q, want %q", raw, dir, wantDir)
		}
		if got, err := Canonicalize(file); err != nil || got != file {
			t.Fatalf("Canonicalize(%q) = %q, %v", file, got, err)
		}
		if got, err := CanonicalizeDir(dir); err != nil || got != dir {
			t.Fatalf("CanonicalizeDir(%q) = %q, %v", dir, got, err)
		}
	})
}

func TestParentPath(t *testing.T) {
	tests := []struct {
		in   string
		want string
	}{
		{"/", "/"},
		{"/data/file.txt", "/data/"},
		{"/data/", "/"},
		{"/a/b/c/", "/a/b/"},
		{"/a", "/"},
	}
	for _, tt := range tests {
		got := ParentPath(tt.in)
		if got != tt.want {
			t.Errorf("ParentPath(%q) = %q, want %q", tt.in, got, tt.want)
		}
	}
}

func TestBaseName(t *testing.T) {
	tests := []struct {
		in   string
		want string
	}{
		{"/data/file.txt", "file.txt"},
		{"/data/", "data"},
		{"/", "/"},
	}
	for _, tt := range tests {
		got := BaseName(tt.in)
		if got != tt.want {
			t.Errorf("BaseName(%q) = %q, want %q", tt.in, got, tt.want)
		}
	}
}

func TestIsDir(t *testing.T) {
	tests := []struct {
		in   string
		want bool
	}{
		{"/", true},
		{"/data/", true},
		{"/data/file.txt", false},
	}
	for _, tt := range tests {
		got := IsDir(tt.in)
		if got != tt.want {
			t.Errorf("IsDir(%q) = %v, want %v", tt.in, got, tt.want)
		}
	}
}

func TestExt(t *testing.T) {
	tests := []struct {
		in   string
		want string
	}{
		{"/data/file.txt", ".txt"},
		{"/data/file", ""},
		{"/data/file.tar.gz", ".gz"},
	}
	for _, tt := range tests {
		got := Ext(tt.in)
		if got != tt.want {
			t.Errorf("Ext(%q) = %q, want %q", tt.in, got, tt.want)
		}
	}
}
