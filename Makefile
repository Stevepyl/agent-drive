SHELL := /bin/bash

GO ?= go
DOCKER ?= docker

HOST_GOOS ?= $(shell $(GO) env GOOS)
HOST_GOARCH ?= $(shell $(GO) env GOARCH)

# Build target defaults to the local environment; callers can override.
GOOS ?= $(HOST_GOOS)
GOARCH ?= $(HOST_GOARCH)

APP_NAME ?= agent-drive-server
CLI_NAME ?= agent-drive
MIGRATION_NAME ?= agent-drive-migration
KUBE_PLUGIN_NAME ?= kubectl-agent_drive-migration

BIN_DIR ?= bin
SERVER_BIN ?= $(BIN_DIR)/$(APP_NAME)
CLI_BIN ?= $(BIN_DIR)/$(CLI_NAME)
MIGRATION_BIN ?= $(BIN_DIR)/$(MIGRATION_NAME)
KUBE_PLUGIN_BIN ?= $(BIN_DIR)/$(KUBE_PLUGIN_NAME)

VERSION ?=
GIT_HASH ?= $(shell git rev-parse --verify HEAD 2>/dev/null || echo unknown)
GIT_BRANCH ?= $(shell git rev-parse --abbrev-ref --verify HEAD 2>/dev/null || echo unknown)
BUILD_TIME ?= $(shell date -u '+%Y-%m-%dT%H:%M:%SZ')

GOLANGCI_LINT ?= golangci-lint
GORELEASER ?= goreleaser

# Go-written dev tools are pinned in tools.mod/tools.sum, apart from go.mod.
GO_TOOL = $(GO) tool -modfile=tools.mod
GITLEAKS ?= $(GO_TOOL) gitleaks
BAKE_ARGS ?=
# Optional `git log` range for the local `gitleaks` target (`main..HEAD`,
# `--all`, ...). Empty scans the current branch.
GITLEAKS_LOG_OPTS ?=
# Range actually traversed, shared by the pre-flight check and the scan.
GITLEAKS_RANGE = $(if $(GITLEAKS_LOG_OPTS),$(GITLEAKS_LOG_OPTS),HEAD)
# Diff options forced on every traversal:
#   --text                      a PR-controlled `.gitattributes` (`-diff`/`binary`)
#                               must not hide a file's content from `git log -p`.
#   --diff-merges=remerge       scan the merge result (so a credential introduced
#                               while resolving a conflict is seen) without
#                               re-reporting content inherited from the base branch,
#                               which plain `-m` does. Needs git >= 2.36; an older
#                               git fails the preflight below rather than passing.
#                               `--diff-merges=remerge` emits no patch at all for merges
#                               with three or more parents, so the preflight refuses to
#                               scan a range containing one instead of reporting a pass.
GITLEAKS_DIFF_OPTS ?= --text --diff-merges=remerge

IMAGE_REPO ?= agent-drive-server
IMAGE_TAG ?= latest
IMAGE ?= $(IMAGE_REPO):$(IMAGE_TAG)
MIGRATION_IMAGE ?= ghcr.io/stevepyl/agent-drive-migration:local
MIGRATION_PLATFORM ?= linux/$(HOST_GOARCH)
MIGRATION_PLATFORMS ?= linux/amd64,linux/arm64
LINT_TIMEOUT ?= 10m
TEST_TIMEOUT ?= 10m
TEST_P ?=
TEST_RUN ?=
TEST_PKGS ?= ./...
FUZZ_TIME ?= 30s

# Trim JuiceFS object-store and meta-engine SDKs we do not use. The agent-drive
# meta driver always compiles (no build tag). Keep this list aligned with
# juicefs Makefile juicefs.lite, plus noredis.
#
# nogs trims JuiceFS's own gs backend, which builds its client from Application
# Default Credentials. pkg/extent still links cloud.google.com/go/storage
# directly for the GCS extent data plane, because the server's downscoped,
# tenant-scoped token cannot be delivered through the ADC-only backend.
GO_TAGS ?= nogspt,noredis,nosqlite,nomysql,nopg,notikv,nobadger,noetcd,nocos,nobos,nohdfs,noibmcos,noobs,nooss,noqingstor,nosftp,noswift,noazure,nogs,noufile,nob2,nonfs,nodragonfly,nocifs,nostorj,noqiniu,notos,noks3,nowebdav,nogateway

BUILDINFO_LDFLAGS = -X github.com/Stevepyl/agent-drive/pkg/buildinfo.Version=$(if $(VERSION),$(VERSION),dev) \
	-X github.com/Stevepyl/agent-drive/pkg/buildinfo.GitHash=$(GIT_HASH) \
	-X github.com/Stevepyl/agent-drive/pkg/buildinfo.GitBranch=$(GIT_BRANCH) \
	-X github.com/Stevepyl/agent-drive/pkg/buildinfo.BuildTime=$(BUILD_TIME)

.PHONY: mod test fuzz test-race test-failpoint test-podman test-object-store-bootstrap test-minio-bootstrap fmt lint lint-js vulncheck gitleaks test-gitleaks-fail-closed test-gitleaks-scan-coverage build build-server build-cli build-migration build-migration-kube-plugin release run-server-local e2e-local sdk-integration-tests docker-build docker-build-migration docker-push-migration-multi

mod:
	$(GO) mod tidy
	$(GO) mod download

# Run tests. TiDB-backed suites reuse AGENT_DRIVE_TEST_TIDB_DSN when provided. When
# it is unset and podman is available locally, automatically configure the
# podman-backed testcontainers environment before running go test.
# - TEST_P to pass `-p <value>` to `go test`
# - TEST_RUN to pass `-run <regex>` to `go test`
# - TEST_PKGS to choose the packages under test (defaults to `./...`).
test:
	@set -euo pipefail; \
	test_p_flag=""; \
	test_run_flag=""; \
	if [ -n "$(TEST_P)" ]; then \
		test_p_flag="-p $(TEST_P)"; \
	fi; \
	if [ -n "$(TEST_RUN)" ]; then \
		test_run_flag="-run $(TEST_RUN)"; \
	fi; \
	if [ -z "$${AGENT_DRIVE_TEST_TIDB_DSN:-}" ] && command -v podman >/dev/null 2>&1; then \
		if podman_env="$$(bash -lc 'source ./scripts/test-podman.sh && env | grep -E "^(DOCKER_HOST|TESTCONTAINERS_RYUK_DISABLED)="')"; then \
			while IFS= read -r line; do \
				export "$$line"; \
			done <<< "$$podman_env"; \
		else \
			echo "make test: Podman testcontainers setup unavailable, falling back to default runtime" >&2; \
		fi; \
	fi; \
	$(GO) test $$test_p_flag $$test_run_flag -tags "$(GO_TAGS)" -v -timeout $(TEST_TIMEOUT) $(TEST_PKGS)

fuzz:
	$(GO) test -tags "$(GO_TAGS)" -run '^$$' -fuzz='^FuzzCanonicalize$$' -fuzztime=$(FUZZ_TIME) ./pkg/pathutil

# Race-detector run over the concurrency-heavy packages that need no TiDB.
# pkg/fuse is scoped to the extent tests because it has pre-existing races
# elsewhere (kernel_cache_bypass).
RACE_PKGS = ./pkg/extent/... ./pkg/extensions/writeback/... ./pkg/fusecomp/staging/... \
	./pkg/extensions/cache/... ./pkg/extensions/appendlog/... ./pkg/extensions/layer/... \
	./pkg/extensions/extent/... ./pkg/extensions/core/... ./pkg/objectfs/... \
	./pkg/fusecomp/singleflight/... ./pkg/fusecomp/debounce/... ./internal/migration/...

test-race:
	$(GO) test -race -count=1 -tags "$(GO_TAGS)" -timeout $(TEST_TIMEOUT) $(RACE_PKGS)
	$(GO) test -race -count=1 -tags "$(GO_TAGS)" -timeout $(TEST_TIMEOUT) ./pkg/fuse/ -run 'TestExtent|TestEnsureExtent|TestCloseExtentRuntime'

# Run only failpoint-tagged tests through repository-wide instrumentation.
# Do not run this concurrently with the normal test target because failpoint-ctl
# rewrites the source tree while the tests are running.
test-failpoint:
	GO_TAGS="$(GO_TAGS)" uv run scripts/run_failpoint_tests.py

# Hermetic object store bootstrap regression (fake container runtime + real local
# health probes); no docker/podman required.
test-object-store-bootstrap:
	bash scripts/test-object-store-bootstrap.sh

# Deprecated compatibility alias.
test-minio-bootstrap: test-object-store-bootstrap

fmt:
	$(GOLANGCI_LINT) fmt ./...

lint: lint-js
	uv run scripts/run_failpoint_tests.py --check
	ruff check .
	ruff format --check .
	$(GOLANGCI_LINT) run --build-tags "$(GO_TAGS)" --timeout $(LINT_TIMEOUT)

lint-js: clients/agent-drive-js/node_modules
	npm --prefix clients/agent-drive-js run lint

clients/agent-drive-js/node_modules: clients/agent-drive-js/package.json
	npm --prefix clients/agent-drive-js install --no-audit --no-fund
	touch $@

# Report known vulnerabilities in reachable dependency code.
vulncheck:
	$(GO_TOOL) govulncheck -tags "$(GO_TAGS)" ./...

# Scan git history for committed credentials. The default covers the current
# branch; pass GITLEAKS_LOG_OPTS for another range or "--all". Known non-secret
# fixtures are allowlisted in .gitleaks.toml.
# GITLEAKS_RANGE may hold several git-log arguments (gitleaks splits the value
# on spaces, so the preflight does the same rather than quoting it as a
# single revision).
#
# Fail closed: gitleaks exits 0 with "0 commits scanned" when git cannot read the
# requested history (unknown revision, or a partial clone whose promisor remote
# is unreachable), which would be a silent pass. The range is traversed with git
# first, and any failure aborts the target. Regression:
# `make test-gitleaks-fail-closed`.
#
# CI does not run this target: the workflow installs its own pinned scanner and
# reads the allowlist from the pull request's merge base, so a pull request
# cannot excuse the finding it is adding.
gitleaks:
	@set -euo pipefail; \
	if ! git log -p -U0 $(GITLEAKS_RANGE) $(GITLEAKS_DIFF_OPTS) >/dev/null 2>&1; then \
		echo "gitleaks: cannot read the full history of '$(GITLEAKS_RANGE)'" >&2; \
		echo "gitleaks: unknown revision, or a partial clone whose promisor remote is unreachable" >&2; \
		exit 1; \
	fi; \
	octopus="$$(git rev-list --merges --min-parents=3 $(GITLEAKS_RANGE) 2>/dev/null || true)"; \
	if [ -n "$$octopus" ]; then \
		echo "gitleaks: octopus merge(s) in '$(GITLEAKS_RANGE)' cannot be remerge-diffed:" >&2; \
		echo "$$octopus" >&2; \
		echo "gitleaks: re-create the merge with two parents, or review its result manually" >&2; \
		exit 1; \
	fi; \
	$(GITLEAKS) git . --no-banner --redact -v --log-opts="$(GITLEAKS_RANGE) $(GITLEAKS_DIFF_OPTS)"

# Local regression for the fail-closed behaviour of the target above.
test-gitleaks-fail-closed:
	./scripts/test-gitleaks-fail-closed.sh

# Regression for the scan-coverage guards (`--text`, `-m`).
test-gitleaks-scan-coverage:
	./scripts/test-gitleaks-scan-coverage.sh


build: build-server build-cli

build-server:
	mkdir -p $(BIN_DIR)
	CGO_ENABLED=0 GOOS=$(GOOS) GOARCH=$(GOARCH) $(GO) build -tags "$(GO_TAGS)" -ldflags "$(BUILDINFO_LDFLAGS)" -o $(SERVER_BIN) ./cmd/agent-drive-server

# Local server (provider=local). Object store:
#   AGENT_DRIVE_S3_BACKEND=auto (default) — real object store via scripts/local-object-store.sh, else filesystem mock
#   AGENT_DRIVE_S3_BACKEND=s3|mock     — require object store, or force the mock
#   AGENT_DRIVE_S3_BUCKET already set     — skip bootstrap (use that bucket)
#   bash scripts/local-object-store.sh stop — tear down the named local object store
run-server-local: build-server
	@set -euo pipefail; \
	export AGENT_DRIVE_TENANT_PROVIDER="$${AGENT_DRIVE_TENANT_PROVIDER:-local}"; \
	case "$$AGENT_DRIVE_TENANT_PROVIDER:$${AGENT_DRIVE_LISTEN_ADDR:-127.0.0.1:9009}" in \
		local:127.0.0.1:*) export AGENT_DRIVE_GIT_ALLOW_LOCAL_REPOS="$${AGENT_DRIVE_GIT_ALLOW_LOCAL_REPOS:-1}" ;; \
	esac; \
	export AGENT_DRIVE_EXTENT_ALLOW_STATIC_CREDENTIALS="$${AGENT_DRIVE_EXTENT_ALLOW_STATIC_CREDENTIALS:-1}"; \
	s3_env="$$(bash scripts/local-object-store.sh apply)"; \
	eval "$$s3_env"; \
	exec "./$(SERVER_BIN)"

# One-shot local e2e: start TiDB if needed, start agent-drive-server (provider=local),
# run e2e/smoke-all.sh (including FUSE). Extra flags:
#   make e2e-local
#   make e2e-local E2E_LOCAL_ARGS="--keep-server"
#   RUN_API_ONLY=1 make e2e-local
#   RUN_FUSE_SMOKE=0 make e2e-local
#   FUSE_PROFILE=coding-agent-extent make e2e-local
#   AGENT_DRIVE_S3_BACKEND=s3 make e2e-local
#   AGENT_DRIVE_S3_BACKEND=mock make e2e-local
e2e-local:
	bash scripts/e2e-local.sh $(E2E_LOCAL_ARGS)

# Run the cross-SDK live-server integration suites for the Go, TypeScript,
# Rust, and Python SDKs. Expects TiDB on
# AGENT_DRIVE_LOCAL_DSN (default 127.0.0.1:4000), starts agent-drive-server (provider=local),
# points each SDK at it via
# AGENT_DRIVE_SERVER/AGENT_DRIVE_API_KEY, runs every suite, and tears it all down.
# Pass extra args through to the runner via SDK_INTEGRATION_ARGS, e.g.:
#   make sdk-integration-tests
#   make sdk-integration-tests SDK_INTEGRATION_ARGS="--only go,ts"
#   make sdk-integration-tests SDK_INTEGRATION_ARGS="--keep-server"
# (GNU make treats tokens after `--` as goals, so forward args through the
#  SDK_INTEGRATION_ARGS variable rather than `make ... -- ...`.)
sdk-integration-tests:
	bash scripts/sdk-integration-tests.sh $(SDK_INTEGRATION_ARGS)

build-cli:
	mkdir -p $(BIN_DIR)
	CGO_ENABLED=0 GOOS=$(GOOS) GOARCH=$(GOARCH) $(GO) build -tags "$(GO_TAGS)" -ldflags "$(BUILDINFO_LDFLAGS)" -o $(CLI_BIN) ./cmd/agent-drive

build-migration:
	mkdir -p $(dir $(MIGRATION_BIN))
	CGO_ENABLED=0 GOOS=$(GOOS) GOARCH=$(GOARCH) $(GO) build -tags "$(GO_TAGS)" -ldflags "$(BUILDINFO_LDFLAGS)" -o $(MIGRATION_BIN) ./cmd/agent-drive-migration

build-migration-kube-plugin:
	mkdir -p $(dir $(KUBE_PLUGIN_BIN))
	CGO_ENABLED=0 GOOS=$(GOOS) GOARCH=$(GOARCH) $(GO) build -ldflags "$(BUILDINFO_LDFLAGS)" -o $(KUBE_PLUGIN_BIN) ./cmd/kubectl-agent-drive-migration

# Release binaries and checksums.txt for the CLI, migration worker and kubectl
# plugin, written to dist/ by GoReleaser.
release:
	GO_TAGS="$(GO_TAGS)" VERSION="$(VERSION)" $(GORELEASER) release --snapshot --clean
	printf '%s\n' "$(VERSION)" > dist/version

BAKE = VERSION="$(if $(VERSION),$(VERSION),dev)" GIT_HASH="$(GIT_HASH)" GIT_BRANCH="$(GIT_BRANCH)" \
	BUILD_TIME="$(BUILD_TIME)" IMAGE="$(IMAGE)" MIGRATION_IMAGE="$(MIGRATION_IMAGE)" \
	MIGRATION_PLATFORMS="$(MIGRATION_PLATFORMS)" $(DOCKER) buildx bake $(BAKE_ARGS)

docker-build:
	$(BAKE) --load server

docker-build-migration:
	$(BAKE) --load --set migration.platform=$(MIGRATION_PLATFORM) migration

docker-push-migration-multi:
	@image="$(MIGRATION_IMAGE)"; \
	if [[ ! "$$image" =~ :[^/:]+$$ ]] || \
		[[ "$$image" == *:local ]] || \
		[[ "$$image" == *:latest ]] || \
		[[ "$$image" == *@* ]]; then \
		echo "MIGRATION_IMAGE must use an explicit non-local, non-latest tag" >&2; \
		exit 1; \
	fi
	$(BAKE) --push migration-multi
