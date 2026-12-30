# Local object-store configuration

Local E2E, SDK integration tests, blackbox and `make run-server-local` use
`scripts/local-object-store.sh`. Native object-store CLI/FUSE smoke uses the
same `AGENT_DRIVE_OBJECT_STORE_*` settings. The default service is RustFS 1.0.3,
pinned by its multi-platform image digest, with no alternate image.

```sh
AGENT_DRIVE_S3_BACKEND=s3 make e2e-local   # require the real S3 service
AGENT_DRIVE_S3_BACKEND=mock make e2e-local # use the local filesystem mock
bash scripts/local-object-store.sh status
bash scripts/local-object-store.sh stop
```

`AGENT_DRIVE_S3_BACKEND=auto` remains the local development default: try the real
object store, then allow the mock. Set `AGENT_DRIVE_S3_BACKEND=s3` to fail on an object-store startup error. An existing `AGENT_DRIVE_S3_BUCKET` keeps the caller's S3 configuration.
Production `AGENT_DRIVE_S3_*` settings are unchanged.

| Setting | Default / purpose |
| --- | --- |
| `AGENT_DRIVE_OBJECT_STORE_IMAGE` | Pinned `rustfs/rustfs:1.0.3` digest |
| `AGENT_DRIVE_OBJECT_STORE_FALLBACK_IMAGE` | Empty; optional alternate compatible image |
| `AGENT_DRIVE_OBJECT_STORE_BINARY` | `rustfs`; executable name or absolute path for native fallback |
| `AGENT_DRIVE_OBJECT_STORE_DOWNLOAD_URL` | Unset; optional direct executable download when the binary is unavailable |
| `AGENT_DRIVE_OBJECT_STORE_PORT` / `BIND` | `19000` / `127.0.0.1` (native smoke always binds loopback) |
| `AGENT_DRIVE_OBJECT_STORE_ACCESS_KEY` / `SECRET_KEY` | `agent-drive-local` / `agent-drive-local`; disposable development values |
| `AGENT_DRIVE_OBJECT_STORE_BUCKET` | `agent-drive-local` for server bootstrap; `agent-drive-e2e` for native smoke |
| `AGENT_DRIVE_OBJECT_STORE_CONTAINER` | `agent-drive-local-object-store` for the reusable server |
| `AGENT_DRIVE_OBJECT_STORE_PID_FILE` / `DATA_DIR` | Temporary-directory paths for native server state |
| `AGENT_DRIVE_OBJECT_STORE_HEALTH_PATH` | `/health/ready`; override for another compatible service |
| `AGENT_DRIVE_OBJECT_STORE_HEALTH_TIMEOUT_S` | `40`, per-candidate readiness budget |
| `AGENT_DRIVE_OBJECT_STORE_HEALTH_CONNECT_TIMEOUT_S` | `2`, connection timeout |
| `AGENT_DRIVE_OBJECT_STORE_HEALTH_PROBE_TIMEOUT_S` | `5`, one-shot reuse/status probe |

The launch command is `server DATA --address HOST:PORT` for native binaries,
or `server /data` for containers. The launchers supply the RustFS credential
environment keys and the MinIO credential keys for compatible alternate
images. Those keys belong to the launched servers; configure this test
harness through `AGENT_DRIVE_OBJECT_STORE_ACCESS_KEY` / `SECRET_KEY`.

## Migration

Use `local-object-store.sh` and `make test-object-store-bootstrap`. The old
script names and `make test-minio-bootstrap` remain deprecated delegates.
`AGENT_DRIVE_S3_BACKEND=minio` remains an alias for `s3`.

The old `AGENT_DRIVE_MINIO_*`, `MINIO_IMAGE`, `MINIO_PORT`, `MINIO_BUCKET`,
`MINIO_ROOT_USER`, `MINIO_ROOT_PASSWORD`, `MINIO_DOWNLOAD_URL` and
`MINIO_HEALTH_*` settings are accepted with warnings. New generic settings
win even when empty; in particular, an empty new fallback image overrides a
legacy nonempty fallback. Legacy callers retain the `minio` binary fallback
and `/minio/health/live` probe, local credential defaults and state paths
unless they explicitly set the new settings.

Stop an old default-named MinIO service before switching its port to RustFS:

```sh
AGENT_DRIVE_OBJECT_STORE_CONTAINER=agent-drive-local-minio \
AGENT_DRIVE_OBJECT_STORE_PID_FILE="${TMPDIR:-/tmp}/agent-drive-local-minio.pid" \
  bash scripts/local-object-store.sh stop
```

This changes local test/development configuration only. It does not convert
an existing object's on-disk storage format.
