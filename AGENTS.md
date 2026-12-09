# drive9 agent notes

drive9 is a Go network filesystem for agents. Metadata lives in TiDB/MySQL,
large files in S3, and small files plus embeddings in db9. No CI runs lint or tests.
Run `make lint` and `make test` before you finish. `mise install` points `core.hooksPath` at `.githooks`, so `git push` runs both (`git push --no-verify` skips them).

## Tests

- Run Go tests through `make test` (`TEST_PKGS=./pkg/x/...`,
  `TEST_RUN=Name`), not bare `go test`. The target applies `GO_TAGS` and the
  Podman testcontainers setup. A package with `testmain_test.go` starts TiDB,
  so it needs a container runtime or `DRIVE9_TEST_TIDB_DSN`.
- Use failpoints only at concurrency and failure-path boundaries, such as
  lease expiry, ownership handoff, and ack/retry. Inject at state
  transitions. Run them with `make test-failpoint`, and never in parallel with
  `go test` or `make lint`, because `failpoint-ctl` rewrites source files
  while it runs.
- Scripts in `e2e/` need a live server. Read `e2e/AGENTS.md` before you touch
  them.

## Rules no check covers

- Canonicalize drive9 paths from requests at the boundary with
  `pathutil.Canonicalize` / `CanonicalizeDir`. Directories end with `/`.
- `drive9-server schema dump-init-sql` is the tenant schema contract that
  systems outside this repo consume. If the golden output checked by
  `cmd/drive9-server/schema_test.go` changes, tell the user that those
  external definitions need updating.
- Never allowlist a real credential in `.gitleaks.toml`. Rotate it instead,
  and run `make gitleaks` before pushing.
- New GitHub issues follow `.github/ISSUE_TEMPLATE/`. The frontend lives in
  `github.com/mem9-ai/drive9-fe`.
