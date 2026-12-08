# ATLAS demonstration workload: hardened image.
# Build context: application/
#   docker build --build-arg APP_VERSION=... --build-arg GIT_COMMIT=... --build-arg BUILD_DATE=... -t atlas-demo-api application/
#
# Base images: Chainguard (Wolfi) Python, pinned by digest (resolved 2026-12-08).
# Chosen from scan data: the Debian slim base carried 82 High CVEs (55 marked "won't fix"),
# while this base had 0 Critical / 0 High (docs/decisions/ADR-0001-base-image.md).
# A tag can be re-pointed; a digest cannot. scripts/build/build-image.sh also verifies the
# vendor's cosign signature on both digests before building.
ARG BUILDER_IMAGE=cgr.dev/chainguard/python:latest-dev@sha256:f986be537cd1915982904bb071821cc97b4dedf65e79bfad394c1c2d35dca159
ARG RUNTIME_IMAGE=cgr.dev/chainguard/python:latest@sha256:dbf4eef72b07e2112cc104eec4fed2ddf58d2a7e2e488283371f96bab9b94ae8

# ---- builder: has a shell and pip; never shipped -----------------------------------------------
FROM ${BUILDER_IMAGE} AS builder
USER root
ENV PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1 \
    PYTHONDONTWRITEBYTECODE=1
COPY requirements.txt /tmp/requirements.txt
# --require-hashes: every wheel must match the hash in the lock (fail closed).
# --no-deps: the lock is complete, so nothing unpinned can be pulled in transitively.
RUN python -m venv /opt/venv \
 && /opt/venv/bin/pip install --require-hashes --no-deps --only-binary=:all: -r /tmp/requirements.txt \
 && /opt/venv/bin/python -m pip uninstall -y pip

# ---- runtime: no shell, no package manager, no pip ---------------------------------------------
FROM ${RUNTIME_IMAGE} AS runtime

ARG APP_VERSION=0.0.0-dev
ARG GIT_COMMIT=unknown
ARG BUILD_DATE=unknown
ARG SOURCE_URL=unknown

LABEL org.opencontainers.image.title="atlas-demo-api" \
      org.opencontainers.image.description="ATLAS demonstration workload (FastAPI)" \
      org.opencontainers.image.version="${APP_VERSION}" \
      org.opencontainers.image.revision="${GIT_COMMIT}" \
      org.opencontainers.image.created="${BUILD_DATE}" \
      org.opencontainers.image.source="${SOURCE_URL}" \
      org.opencontainers.image.licenses="MIT" \
      org.opencontainers.image.base.name="cgr.dev/chainguard/python:latest"

# Root-owned and therefore read-only for the runtime user.
COPY --from=builder /opt/venv /opt/venv
COPY app /app/app

WORKDIR /app
ENV PATH=/opt/venv/bin:/usr/bin \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    ATLAS_ENV=production \
    APP_VERSION=${APP_VERSION} \
    GIT_COMMIT=${GIT_COMMIT} \
    BUILD_DATE=${BUILD_DATE}

# The base image's built-in unprivileged account. Numeric, so Kubernetes can verify runAsNonRoot.
USER 65532:65532
EXPOSE 8000

HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
  CMD ["/opt/venv/bin/python", "-c", "import urllib.request,sys; sys.exit(0 if urllib.request.urlopen('http://127.0.0.1:8000/health', timeout=2).status == 200 else 1)"]

# Exec form: uvicorn is PID 1 and receives SIGTERM directly.
ENTRYPOINT ["/opt/venv/bin/uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000", "--no-server-header", "--no-access-log"]
