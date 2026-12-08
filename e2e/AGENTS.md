# drive9 e2e tests

- **Where to add a test.** Use Go tests and `make test` for behavior that can run without a live server, FUSE mount or object store. Larger Node filesystem suites belong in blackbox `community.node_fs`. POSIX suites belong in `community.pjdfstest`.
- **Choosing a target.** Start with `make e2e-local`. See `bash scripts/e2e-local.sh --help` for options. Use a hosted deployment only when the task names it.
- **Hosted endpoints.** Set `DRIVE9_BASE` to the selected deployment. Production is `https://api.drive9.ai`. The dev endpoints below serve HTTP. A script that sends credentials must use HTTPS.

  | Dev deployment | Endpoint |
  | --- | --- |
  | Default | `http://k8s-dat9-dat9serv-d5e02e7d07-1645488597.ap-southeast-1.elb.amazonaws.com` |
  | TiDB Cloud Native | `http://k8s-drive9ti-drive9se-b6bbe5ba6e-cee81207452d1185.elb.ap-southeast-1.amazonaws.com` |

- **Authorization.** Keep `DRIVE9_GIT_ALLOW_LOCAL_REPOS` disabled on shared deployments. Run manual scripts that use credentials or incur charges only at the user's explicit request. Running or publishing anything in `e2e/microvm/` requires external authorization. Keep keys printed by `drive9 ctx show --reveal` out of logs and screenshots.
- **After a dev release.** Run both `api-smoke-test.sh` and `cli-smoke-test.sh` with `DRIVE9_API_KEY` set for an existing tenant, then unset it and run both again to test fresh provisioning.
- **HTTP 507.** If initiating `limit-1g.bin` fails, inspect the tenant's `uploads` table for stale `INITIATED` or `UPLOADING` multipart reservations.
- **Script coverage.** See `smoke-all.sh` and `fuse-release-gate.sh` for the suites they run. Each script defines its own defaults with `${VAR:-default}`. Wire new suites into a runner or record their prerequisites in the `manualOnly` table in `scripts_test.go`.
