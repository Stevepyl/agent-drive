package cli

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"io"
	"os"
	"path"
	"path/filepath"
	"strings"
	"time"

	"github.com/Stevepyl/agent-drive/pkg/client"
	"github.com/Stevepyl/agent-drive/pkg/objectfs"
)

type fsHandle struct {
	Loc     Location
	Backend Backend
	Client  *client.Client
	Path    string
}

// objectAuthLocal is set for the duration of one fs/mount command when
// --auth=local is passed. Default is server-minted STS.
var objectAuthLocal bool

func withObjectAuthLocal(v bool) func() {
	prev := objectAuthLocal
	objectAuthLocal = v
	return func() { objectAuthLocal = prev }
}

// fsHandleForArg is the chokepoint for ls/cat/rm/mkdir/stat/find/grep/chmod
// and the symlink link path. Bare /path is promoted to the current agent-drive
// context. KindObject never becomes a raw string on pkg/client.
func fsHandleForArg(defaultClient *client.Client, raw string) (fsHandle, error) {
	return fsHandleForArgOpts(defaultClient, raw, false)
}

func peelObjectAuth(args []string) (authLocal bool, rest []string, err error) {
	rest = make([]string, 0, len(args))
	for i := 0; i < len(args); i++ {
		a := args[i]
		switch a {
		case "--auth=local":
			authLocal = true
		case "--auth=server":
			authLocal = false
		case "--auth":
			if i+1 >= len(args) {
				return false, nil, fmt.Errorf("--auth requires local or server")
			}
			i++
			switch args[i] {
			case "local":
				authLocal = true
			case "server":
				authLocal = false
			default:
				return false, nil, fmt.Errorf("invalid --auth %q (want local or server)", args[i])
			}
		default:
			rest = append(rest, a)
		}
	}
	return authLocal, rest, nil
}

func fsHandleForArgOpts(defaultClient *client.Client, raw string, forCopy bool) (fsHandle, error) {
	loc, err := Parse(raw)
	if err != nil {
		return fsHandle{}, err
	}
	if !forCopy {
		loc = promoteBareFSArg(loc)
	}
	switch loc.Kind {
	case KindStdin:
		if !forCopy {
			return fsHandle{}, fmt.Errorf("%q is only valid as an fs cp source or destination", raw)
		}
		return fsHandle{Loc: loc, Path: "-"}, nil
	case KindObject:
		b, err := openObjectAuthenticated(context.Background(), defaultClient, loc, objectAuthLocal)
		if err != nil {
			return fsHandle{}, err
		}
		return fsHandle{Loc: loc, Backend: b, Path: loc.Path}, nil
	case KindAgentDrive:
		c := defaultClient
		if loc.Context != "" {
			c, err = newFSClientForContext(loc.Context)
			if err != nil {
				return fsHandle{}, err
			}
		}
		return fsHandle{
			Loc:     loc,
			Backend: newAgentDriveFS(c),
			Client:  c,
			Path:    loc.Path,
		}, nil
	default: // KindLocal after promote: leftover relative / C:/ → current Client + raw
		if forCopy {
			return fsHandle{Loc: loc, Backend: newLocalFS(), Path: loc.Local}, nil
		}
		loc.Path = raw
		return fsHandle{Loc: loc, Client: defaultClient, Backend: newAgentDriveFS(defaultClient), Path: raw}, nil
	}
}

func requireCapOnHandle(h fsHandle, cap Capability, verb string) error {
	if h.Loc.Kind == KindObject {
		return RequireCap(h.Backend, cap, verb)
	}
	return nil
}

// agentDriveFS wraps an agent-drive HTTP client. Errors from the client are returned
// with %w so client.IsNotFound / StatusError continue to work.
type agentDriveFS struct {
	c        *client.Client
	identity string
}

func newAgentDriveFS(c *client.Client) *agentDriveFS {
	id := ""
	if c != nil {
		sum := sha256.Sum256([]byte(c.APIKey()))
		id = "agent-drive\n" + c.BaseURL() + "\n" + hex.EncodeToString(sum[:])
	}
	return &agentDriveFS{c: c, identity: id}
}

func (a *agentDriveFS) Scheme() Scheme { return SchemeAgentDrive }

func (a *agentDriveFS) Caps() Capability {
	return CapStat | CapList | CapRead | CapRangeRead |
		CapWrite | CapDelete | CapMkdir | CapRenameSame |
		CapCopySame | CapAppend | CapChmod | CapSymlink |
		CapHardlink | CapTags | CapDescription | CapSearch |
		CapLayer | CapMultipart
}

func (a *agentDriveFS) Close() error     { return nil }
func (a *agentDriveFS) Identity() string { return a.identity }
func (a *agentDriveFS) Client() *client.Client {
	return a.c
}

func (a *agentDriveFS) Stat(ctx context.Context, loc Location) (*FileInfo, error) {
	st, err := a.c.StatCtx(ctx, loc.Path)
	if err != nil {
		if client.IsNotFound(err) {
			return nil, fmt.Errorf("stat %s: %w", loc.Raw, ErrNotFound)
		}
		return nil, fmt.Errorf("stat %s: %w", loc.Raw, err)
	}
	name := path.Base(strings.TrimSuffix(loc.Path, "/"))
	if name == "" || name == "." {
		name = "/"
	}
	return &FileInfo{
		Name:    name,
		Path:    loc.Path,
		Size:    st.Size,
		IsDir:   st.IsDir,
		Mtime:   st.Mtime,
		Mode:    st.Mode,
		HasMode: st.HasMode,
	}, nil
}

func (a *agentDriveFS) List(ctx context.Context, loc Location, opts ListOpts) (ListPage, error) {
	if opts.Cursor != "" {
		return ListPage{}, fmt.Errorf("list %s: cursor pagination is not supported", loc.Raw)
	}
	if opts.Recursive {
		var out []FileInfo
		err := walkRemoteTreeBFS(ctx, a.c, loc.Path, func(rel string, e client.FileInfo) error {
			out = append(out, agentDriveEntryInfo(loc.Path, rel, e))
			return nil
		})
		if err != nil {
			return ListPage{}, fmt.Errorf("list %s: %w", loc.Raw, err)
		}
		return ListPage{Entries: out}, nil
	}
	entries, err := a.c.ListCtx(ctx, loc.Path)
	if err != nil {
		return ListPage{}, fmt.Errorf("list %s: %w", loc.Raw, err)
	}
	out := make([]FileInfo, 0, len(entries))
	for _, e := range entries {
		out = append(out, agentDriveEntryInfo(loc.Path, e.Name, e))
	}
	return ListPage{Entries: out}, nil
}

func agentDriveEntryInfo(root, rel string, e client.FileInfo) FileInfo {
	info := FileInfo{
		Name:    e.Name,
		Path:    path.Join(strings.TrimSuffix(root, "/"), rel),
		Size:    e.Size,
		IsDir:   e.IsDir,
		Mode:    e.Mode,
		HasMode: e.HasMode,
	}
	if e.Mtime != 0 {
		info.Mtime = time.Unix(e.Mtime, 0)
	}
	if e.IsDir && !strings.HasSuffix(info.Path, "/") {
		info.Path += "/"
	}
	return info
}

func (a *agentDriveFS) OpenRead(ctx context.Context, loc Location) (io.ReadCloser, error) {
	rc, err := a.c.ReadStream(ctx, loc.Path)
	if err != nil {
		return nil, fmt.Errorf("read %s: %w", loc.Raw, err)
	}
	return rc, nil
}

func (a *agentDriveFS) OpenReadRange(ctx context.Context, loc Location, offset, length int64) (io.ReadCloser, error) {
	rc, err := a.c.ReadStreamRange(ctx, loc.Path, offset, length)
	if err != nil {
		return nil, fmt.Errorf("read %s: %w", loc.Raw, err)
	}
	return rc, nil
}

func (a *agentDriveFS) OpenWrite(ctx context.Context, loc Location, opts WriteOpts) (WriteHandle, error) {
	// WriteStreamWithSummary needs a seekable ReaderAt for large files, so
	// spool to a tempfile instead of buffering the whole object in RAM.
	f, err := os.CreateTemp("", "agent-drive-cp-*")
	if err != nil {
		return nil, fmt.Errorf("write %s: %w", loc.Raw, err)
	}
	return &agentDriveWrite{ctx: ctx, a: a, loc: loc, opts: opts, f: f}, nil
}

func (a *agentDriveFS) Remove(ctx context.Context, loc Location, recursive bool) error {
	if recursive {
		if err := a.c.RemoveAllCtx(ctx, loc.Path); err != nil {
			return fmt.Errorf("rm %s: %w", loc.Raw, err)
		}
		return nil
	}
	if err := a.c.DeleteCtx(ctx, loc.Path); err != nil {
		return fmt.Errorf("rm %s: %w", loc.Raw, err)
	}
	return nil
}

func (a *agentDriveFS) Mkdir(ctx context.Context, loc Location) error {
	if err := a.c.Mkdir(loc.Path); err != nil {
		return fmt.Errorf("mkdir %s: %w", loc.Raw, err)
	}
	return nil
}

func (a *agentDriveFS) Rename(ctx context.Context, old, new Location) error {
	if err := a.c.RenameCtx(ctx, old.Path, new.Path); err != nil {
		return fmt.Errorf("mv %s: %w", old.Raw, err)
	}
	return nil
}

func (a *agentDriveFS) Copy(ctx context.Context, src, dst Location) error {
	if err := a.c.CopyCtx(ctx, src.Path, dst.Path); err != nil {
		return fmt.Errorf("cp %s: %w", src.Raw, err)
	}
	return nil
}

type agentDriveWrite struct {
	ctx  context.Context
	a    *agentDriveFS
	loc  Location
	opts WriteOpts
	f    *os.File
}

func (w *agentDriveWrite) Write(p []byte) (int, error) {
	return w.f.Write(p)
}

func (w *agentDriveWrite) Close() error {
	name := w.f.Name()
	defer func() {
		_ = w.f.Close()
		_ = os.Remove(name)
	}()
	if _, err := w.f.Seek(0, io.SeekStart); err != nil {
		return fmt.Errorf("write %s: %w", w.loc.Raw, err)
	}
	fi, err := w.f.Stat()
	if err != nil {
		return fmt.Errorf("write %s: %w", w.loc.Raw, err)
	}
	w.a.c.Warm(w.ctx)
	var opts []client.WriteOption
	if w.opts.Tags != nil {
		opts = append(opts, client.WithTags(w.opts.Tags))
	}
	if w.opts.Description != "" {
		opts = append(opts, client.WithDescription(w.opts.Description))
	}
	_, err = w.a.c.WriteStreamWithSummary(w.ctx, w.loc.Path, w.f, fi.Size(), nil, opts...)
	if err != nil {
		return fmt.Errorf("write %s: %w", w.loc.Raw, err)
	}
	return nil
}

func (w *agentDriveWrite) Abort(context.Context) error {
	name := w.f.Name()
	_ = w.f.Close()
	return os.Remove(name)
}

// localFS reads and writes local files. Identity is process-global.
type localFS struct{}

func newLocalFS() *localFS { return &localFS{} }

func (a *localFS) Scheme() Scheme { return SchemeFile }
func (a *localFS) Caps() Capability {
	return CapStat | CapList | CapRead | CapRangeRead |
		CapWrite | CapDelete | CapMkdir
}
func (a *localFS) Close() error     { return nil }
func (a *localFS) Identity() string { return "file://localhost" }

func (a *localFS) path(loc Location) string {
	// Walk sets Path to each child while leaving Local as the walk root.
	if loc.Path != "" {
		return loc.Path
	}
	if loc.Local != "" {
		return loc.Local
	}
	return loc.Path
}

func (a *localFS) Stat(_ context.Context, loc Location) (*FileInfo, error) {
	fi, err := os.Stat(a.path(loc))
	if err != nil {
		if os.IsNotExist(err) {
			return nil, fmt.Errorf("stat %s: %w", loc.Raw, ErrNotFound)
		}
		return nil, err
	}
	return &FileInfo{
		Name:    fi.Name(),
		Path:    a.path(loc),
		Size:    fi.Size(),
		IsDir:   fi.IsDir(),
		Mtime:   fi.ModTime(),
		Mode:    uint32(fi.Mode().Perm()),
		HasMode: true,
	}, nil
}

func (a *localFS) List(_ context.Context, loc Location, opts ListOpts) (ListPage, error) {
	if opts.Cursor != "" {
		return ListPage{}, nil
	}
	root := a.path(loc)
	if opts.Recursive {
		var entries []FileInfo
		err := filepath.Walk(root, func(p string, fi os.FileInfo, err error) error {
			if err != nil {
				return err
			}
			if p == root {
				return nil
			}
			entries = append(entries, FileInfo{
				Name:    fi.Name(),
				Path:    p,
				Size:    fi.Size(),
				IsDir:   fi.IsDir(),
				Mtime:   fi.ModTime(),
				Mode:    uint32(fi.Mode()),
				HasMode: true,
			})
			return nil
		})
		if err != nil {
			return ListPage{}, err
		}
		return ListPage{Entries: entries}, nil
	}
	ents, err := os.ReadDir(root)
	if err != nil {
		return ListPage{}, err
	}
	out := make([]FileInfo, 0, len(ents))
	for _, e := range ents {
		info, err := e.Info()
		if err != nil {
			continue
		}
		out = append(out, FileInfo{
			Name:  e.Name(),
			Path:  filepath.Join(root, e.Name()),
			Size:  info.Size(),
			IsDir: e.IsDir(),
			Mtime: info.ModTime(),
		})
	}
	return ListPage{Entries: out}, nil
}

func (a *localFS) OpenRead(_ context.Context, loc Location) (io.ReadCloser, error) {
	f, err := os.Open(a.path(loc))
	if err != nil {
		if os.IsNotExist(err) {
			return nil, fmt.Errorf("read %s: %w", loc.Raw, ErrNotFound)
		}
		return nil, err
	}
	return f, nil
}

func (a *localFS) OpenReadRange(_ context.Context, loc Location, offset, length int64) (io.ReadCloser, error) {
	f, err := os.Open(a.path(loc))
	if err != nil {
		return nil, err
	}
	if _, err := f.Seek(offset, io.SeekStart); err != nil {
		_ = f.Close()
		return nil, err
	}
	return struct {
		io.Reader
		io.Closer
	}{Reader: io.LimitReader(f, length), Closer: f}, nil
}

func (a *localFS) OpenWrite(_ context.Context, loc Location, _ WriteOpts) (WriteHandle, error) {
	p := a.path(loc)
	dir := filepath.Dir(p)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return nil, err
	}
	mode := os.FileMode(0o644)
	if st, err := os.Stat(p); err == nil {
		mode = st.Mode().Perm()
	}
	tmp, err := os.CreateTemp(dir, ".agent-drive-cp-*")
	if err != nil {
		return nil, err
	}
	return &fileWrite{f: tmp, dest: p, tmp: tmp.Name(), mode: mode}, nil
}

func (a *localFS) Remove(_ context.Context, loc Location, recursive bool) error {
	p := a.path(loc)
	if recursive {
		return os.RemoveAll(p)
	}
	return os.Remove(p)
}

func (a *localFS) Mkdir(_ context.Context, loc Location) error {
	return os.MkdirAll(a.path(loc), 0o755)
}

type fileWrite struct {
	f    *os.File
	dest string
	tmp  string
	mode os.FileMode
}

func (w *fileWrite) Write(p []byte) (int, error) { return w.f.Write(p) }
func (w *fileWrite) Close() error {
	if err := w.f.Sync(); err != nil {
		_ = w.f.Close()
		_ = os.Remove(w.tmp)
		return err
	}
	if err := w.f.Close(); err != nil {
		_ = os.Remove(w.tmp)
		return err
	}
	if w.mode != 0 {
		if err := os.Chmod(w.tmp, w.mode); err != nil {
			_ = os.Remove(w.tmp)
			return err
		}
	}
	if err := os.Rename(w.tmp, w.dest); err != nil {
		_ = os.Remove(w.tmp)
		return err
	}
	return nil
}
func (w *fileWrite) Abort(context.Context) error {
	_ = w.f.Close()
	return os.Remove(w.tmp)
}

// objectBackend adapts pkg/objectfs to the CLI Backend interface.
type objectBackend struct {
	fs        *objectfs.FS
	loc       Location
	client    *client.Client
	authLocal bool
	write     bool
}

const (
	objectOpTimeout   = 5 * time.Minute
	objectCopyTimeout = 30 * time.Minute
)

func withObjectOpTimeout(ctx context.Context) (context.Context, context.CancelFunc) {
	return withDeadlineIfNone(ctx, objectOpTimeout)
}

func withObjectCopyTimeout(ctx context.Context) (context.Context, context.CancelFunc) {
	return withDeadlineIfNone(ctx, objectCopyTimeout)
}

func withDeadlineIfNone(ctx context.Context, d time.Duration) (context.Context, context.CancelFunc) {
	if ctx == nil {
		ctx = context.Background()
	}
	if _, ok := ctx.Deadline(); ok {
		return ctx, func() {}
	}
	return context.WithTimeout(ctx, d)
}

func openObjectAuthenticated(ctx context.Context, c *client.Client, loc Location, authLocal bool) (*objectBackend, error) {
	if _, ok := ctx.Deadline(); !ok {
		var cancel context.CancelFunc
		ctx, cancel = context.WithTimeout(ctx, 30*time.Second)
		defer cancel()
	}
	if authLocal {
		inner, err := objectfs.Open(ctx, toObjectLocation(loc))
		if err != nil {
			return nil, mapObjectErr(err)
		}
		return &objectBackend{fs: inner, loc: loc, authLocal: true, write: true}, nil
	}
	return openObjectMinted(ctx, c, loc, false)
}

func openObjectMinted(ctx context.Context, c *client.Client, loc Location, write bool) (*objectBackend, error) {
	if c == nil {
		return nil, fmt.Errorf("object-store URIs require an agent-drive context unless --auth=local")
	}
	if loc.Query == nil {
		loc.Query = map[string]string{}
	}
	minted, err := c.MintObjectCredentials(ctx, loc.Raw, write)
	if err != nil {
		return nil, err
	}
	if err := applyMintedQuery(loc.Query, minted); err != nil {
		return nil, err
	}
	inner, err := objectfs.OpenWithSession(ctx, toObjectLocation(loc), objectfs.SessionCredentials{
		AccessKeyID:     minted.AccessKeyID,
		SecretAccessKey: minted.SecretAccessKey,
		SessionToken:    minted.SessionToken,
		SASURL:          minted.SASURL,
		AccessToken:     minted.AccessToken,
	})
	if err != nil {
		return nil, mapObjectErr(err)
	}
	return &objectBackend{fs: inner, loc: loc, client: c, write: write}, nil
}

func (a *objectBackend) ensureWrite(ctx context.Context) error {
	if a.authLocal || a.write {
		return nil
	}
	next, err := openObjectMinted(ctx, a.client, a.loc, true)
	if err != nil {
		return err
	}
	_ = a.fs.Close()
	a.fs = next.fs
	a.write = true
	return nil
}

func applyMintedQuery(q map[string]string, minted *client.ObjectCredentials) error {
	if q == nil || minted == nil {
		return nil
	}
	if minted.Endpoint != "" && q[objectfs.QueryEndpoint] == "" {
		if err := objectfs.ValidateEndpoint(minted.Endpoint); err != nil {
			return fmt.Errorf("minted endpoint: %w", err)
		}
		q[objectfs.QueryEndpoint] = minted.Endpoint
	}
	if minted.Region != "" && q[objectfs.QueryRegion] == "" {
		q[objectfs.QueryRegion] = minted.Region
	}
	if minted.ForcePathStyle {
		q[objectfs.QueryForcePathStyle] = "true"
	}
	if minted.Account != "" && q[objectfs.QueryAccount] == "" {
		q[objectfs.QueryAccount] = minted.Account
	}
	return nil
}

func toObjectLocation(loc Location) objectfs.Location {
	return objectfs.Location{
		Raw:     loc.Raw,
		Scheme:  objectfs.Scheme(loc.Scheme),
		Bucket:  loc.Bucket,
		Path:    loc.Path,
		DirHint: loc.DirHint,
		Query:   loc.Query,
	}
}

func fromObjectInfo(fi objectfs.FileInfo) FileInfo {
	return FileInfo{
		Name:  fi.Name,
		Path:  fi.Path,
		Size:  fi.Size,
		IsDir: fi.IsDir,
		Mtime: fi.Mtime,
	}
}

func (a *objectBackend) Scheme() Scheme { return a.loc.Scheme }
func (a *objectBackend) Caps() Capability {
	return CapStat | CapList | CapRead | CapRangeRead |
		CapWrite | CapDelete | CapMkdir | CapRenameSame |
		CapCopySame | CapMultipart
}
func (a *objectBackend) Close() error     { return a.fs.Close() }
func (a *objectBackend) Identity() string { return a.fs.Identity() }

func (a *objectBackend) Stat(ctx context.Context, loc Location) (*FileInfo, error) {
	fi, err := a.fs.Stat(ctx, toObjectLocation(loc))
	if err != nil {
		return nil, mapObjectErr(err)
	}
	out := fromObjectInfo(*fi)
	return &out, nil
}

func (a *objectBackend) List(ctx context.Context, loc Location, opts ListOpts) (ListPage, error) {
	page, err := a.fs.List(ctx, toObjectLocation(loc), objectfs.ListOpts{
		Recursive: opts.Recursive,
		Cursor:    opts.Cursor,
		Limit:     opts.Limit,
	})
	if err != nil {
		return ListPage{}, mapObjectErr(err)
	}
	out := make([]FileInfo, 0, len(page.Entries))
	for _, e := range page.Entries {
		out = append(out, fromObjectInfo(e))
	}
	return ListPage{Entries: out, NextCursor: page.NextCursor}, nil
}

func (a *objectBackend) OpenRead(ctx context.Context, loc Location) (io.ReadCloser, error) {
	rc, err := a.fs.OpenRead(ctx, toObjectLocation(loc))
	if err != nil {
		return nil, mapObjectErr(err)
	}
	return rc, nil
}

func (a *objectBackend) OpenReadRange(ctx context.Context, loc Location, offset, length int64) (io.ReadCloser, error) {
	rc, err := a.fs.OpenReadRange(ctx, toObjectLocation(loc), offset, length)
	if err != nil {
		return nil, mapObjectErr(err)
	}
	return rc, nil
}

func (a *objectBackend) OpenWrite(ctx context.Context, loc Location, opts WriteOpts) (WriteHandle, error) {
	if err := a.ensureWrite(ctx); err != nil {
		return nil, err
	}
	wh, err := a.fs.OpenWrite(ctx, toObjectLocation(loc), objectfs.WriteOpts{
		Size:      opts.Size,
		Overwrite: opts.Overwrite,
	})
	if err != nil {
		return nil, mapObjectErr(err)
	}
	return wh, nil
}

func (a *objectBackend) Remove(ctx context.Context, loc Location, recursive bool) error {
	if err := a.ensureWrite(ctx); err != nil {
		return err
	}
	return mapObjectErr(a.fs.Remove(ctx, toObjectLocation(loc), recursive))
}

func (a *objectBackend) Mkdir(ctx context.Context, loc Location) error {
	if err := a.ensureWrite(ctx); err != nil {
		return err
	}
	return mapObjectErr(a.fs.Mkdir(ctx, toObjectLocation(loc)))
}

func (a *objectBackend) Copy(ctx context.Context, src, dst Location) error {
	if err := a.ensureWrite(ctx); err != nil {
		return err
	}
	return mapObjectErr(a.fs.Copy(ctx, toObjectLocation(src), toObjectLocation(dst)))
}

func (a *objectBackend) Rename(ctx context.Context, old, new Location) error {
	if err := a.ensureWrite(ctx); err != nil {
		return err
	}
	return mapObjectErr(a.fs.Rename(ctx, toObjectLocation(old), toObjectLocation(new)))
}
