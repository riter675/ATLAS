# atlas-demo-api: the workload ATLAS protects

A deliberately small FastAPI service. The engineering focus of ATLAS is the pipeline that builds, scans, signs and admits this image, so the API stays minimal. It still behaves like a production service: structured logs, safe configuration defaults, and a hardened image.

## Endpoints

| Path | Purpose | Response |
|---|---|---|
| `GET /` | service identity | `{"service": "atlas-demo-api", "message": ...}` |
| `GET /health` | liveness (no dependency checks, so it cannot cascade failures) | `{"status": "ok"}` |
| `GET /version` | build metadata injected at image build | `version`, `git_commit`, `build_date` |
| `GET /api/status` | operational status | `status`, `environment`, `version`, `uptime_seconds` |
| `/docs`, `/openapi.json` | interactive docs | **disabled when `ATLAS_ENV=production`** (the image default) |

## Configuration (environment variables)

| Variable | Default | Validation |
|---|---|---|
| `ATLAS_ENV` | `production` | `development` \| `test` \| `production`; otherwise startup fails |
| `ATLAS_LOG_LEVEL` | `INFO` | standard level names; otherwise startup fails |
| `APP_VERSION`, `GIT_COMMIT`, `BUILD_DATE` | set by the Dockerfile from build args | — |

Secure-by-default: when nothing is configured, the result is production mode with the docs off. Invalid values fail fast instead of falling back silently.

## Security behaviour

- **Response headers:** `X-Content-Type-Options: nosniff`, `X-Frame-Options: DENY`, a restrictive `Content-Security-Policy`, `Referrer-Policy: no-referrer` and `Cache-Control: no-store`. No `Server` header (`--no-server-header`).
- **Request IDs:** `X-Request-ID` is accepted only if it is a valid UUID. Anything else is replaced, which prevents log injection through a forged header (covered by a unit test).
- **Logs:** one JSON object per line on stdout. Request logs record method, path, status, duration and request ID, never headers or bodies.

## Dependencies

- `requirements.in` lists the direct dependencies. `requirements.txt` is the **complete, hash-pinned lock** (14 packages), generated with `pip-compile --generate-hashes` in the same `python:3.13-slim-trixie` image as the runtime.
- The image installs with `--require-hashes --no-deps --only-binary=:all:`. A wheel that does not match its hash, or any package outside the lock, fails the build.
- `requirements-dev.txt` holds the test-only dependencies (`pytest`, `httpx2`), constrained to the runtime lock.

## Container image (`Dockerfile`)

| Control | Implementation |
|---|---|
| Base image | `python:3.13-slim-trixie` **pinned by digest** (`sha256:168d3a5d…82a7`) |
| Build isolation | multi-stage. Dependencies resolve in a builder virtualenv and only `/opt/venv` + `app/` reach the runtime stage. |
| Non-root | fixed `USER 10001:10001` (numeric, so Kubernetes can verify `runAsNonRoot`) and shell `nologin` |
| Code integrity | application files owned by `root`, mode 644/755: the runtime user cannot modify them |
| Attack surface | `pip` removed from both the venv and the system interpreter. The build context is an allow-list `.dockerignore` (only `app/` and `requirements.txt`). |
| Secrets | none in the image. A policy check (`DF004`) rejects secret-looking `ENV`/`ARG`. |
| Metadata | OCI labels (`version`, `revision` = commit SHA, `created`, `base.name`) |
| Signals | exec-form `ENTRYPOINT`: uvicorn is PID 1 and handles `SIGTERM` |

Build: `scripts/build/build-image.sh`. It runs the Dockerfile policy check first, and tags the image `<version>-<commit[:12]>`.

### Dockerfile policy check (`scripts/security/check_dockerfile.py`)

A small, dependency-free gate, run before every build. Rules:

| Rule | What it checks |
|---|---|
| DF001 | base image pinned by digest |
| DF002 | final stage runs as non-root |
| DF003 | no `ADD` from a remote URL |
| DF004 | no baked-in secret |
| DF005 | no `curl \| sh` |
| DF006 | no world-writable permissions |

Each rule has a deliberately insecure fixture in `tests/security/fixtures/dockerfiles/`. A test asserts that the fixture is flagged for exactly that rule, and another asserts that the project Dockerfile passes. This gate complements a full linter such as hadolint; it does not replace one.

## Test results (observed 2026-12-08, commit `0a10a42`)

`scripts/build/unit-tests.sh` runs the tests in the pinned runtime base image:

```
application/tests      16 passed
tests/security         12 passed
[PASS] application/Dockerfile
```

Runtime check of `atlas-demo-api:0.1.0-0a10a4241328`, run with `--read-only --cap-drop ALL --security-opt no-new-privileges:true --pids-limit 128 --memory 256m`:

| Check | Result |
|---|---|
| `/`, `/health`, `/version`, `/api/status` | 200. `/version` reports commit `0a10a424…` and the build date. |
| `/docs`, `/openapi.json` | 404 (production default) |
| Process identity | `uid=10001(atlas) gid=10001(atlas)` |
| Effective capabilities / NoNewPrivs | `CapEff: 0000000000000000`, `NoNewPrivs: 1` |
| Read-only root filesystem | writes to `/app` and `/tmp` fail with `Read-only file system`. The app needs no writable path. |
| `pip` | `No module named pip` |
| Docker `HEALTHCHECK` | `healthy` |
| Logs | one JSON object per line, with request ID, status and duration |
| `SIGTERM` | clean stop in 0.36 s, exit code 0 |
| Image size | 207 MB |

## Known limitations

- **The Debian base still contains OS packages the app never uses** (for example `perl-base` and `apt`). Phase 4's Grype scan will quantify the resulting CVEs. A distroless or Chainguard-style base would remove most of them, at the cost of debuggability. That trade-off will be decided with scan data, not assumed.
- **`HEAD` requests return 405**, because FastAPI does not add `HEAD` to `GET` routes. This is harmless for Kubernetes probes, which use `GET`.
- **`pip-tools` was installed unpinned in a throwaway container** to generate the locks. It is a lock-generation tool and does not end up in the image.
