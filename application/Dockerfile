# ATLAS demonstration workload: hardened image.
# Build context: application/
#   docker build --build-arg APP_VERSION=... --build-arg GIT_COMMIT=... --build-arg BUILD_DATE=... -t atlas-demo-api application/
#
# Base image pinned by digest (multi-arch index of python:3.13-slim-trixie, resolved 2026-12-08).
# A tag can be re-pointed; a digest cannot. Upgrades are deliberate commits.
ARG PYTHON_IMAGE=python:3.13-slim-trixie@sha256:168d3a5d10f2152f8e8d77b6843ac82c22a846cfefeef7afdf9aa630404e82a7

# ---- builder: resolve dependencies into an isolated virtualenv -------------------------------
FROM ${PYTHON_IMAGE} AS builder
ENV PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1 \
    PYTHONDONTWRITEBYTECODE=1
COPY requirements.txt /tmp/requirements.txt
# --require-hashes: every wheel must match the hash in the lock (fail closed).
# --no-deps: the lock is complete, so nothing unpinned can be pulled in transitively.
RUN python -m venv /opt/venv \
 && /opt/venv/bin/pip install --require-hashes --no-deps --only-binary=:all: -r /tmp/requirements.txt \
 && /opt/venv/bin/python -m pip uninstall -y pip

# ---- runtime -----------------------------------------------------------------------------------
FROM ${PYTHON_IMAGE} AS runtime

ARG APP_VERSION=0.0.0-dev
ARG GIT_COMMIT=unknown
ARG BUILD_DATE=unknown

LABEL org.opencontainers.image.title="atlas-demo-api" \
      org.opencontainers.image.description="ATLAS demonstration workload (FastAPI)" \
      org.opencontainers.image.version="${APP_VERSION}" \
      org.opencontainers.image.revision="${GIT_COMMIT}" \
      org.opencontainers.image.created="${BUILD_DATE}" \
      org.opencontainers.image.licenses="MIT" \
      org.opencontainers.image.base.name="docker.io/library/python:3.13-slim-trixie"

# The runtime needs no package manager for Python: removing pip shrinks the attack surface
# and the SBOM. A fixed UID/GID lets Kubernetes verify runAsNonRoot numerically.
RUN python -m pip uninstall -y pip \
 && groupadd --system --gid 10001 atlas \
 && useradd --system --uid 10001 --gid atlas --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin atlas

COPY --from=builder /opt/venv /opt/venv
# Application code is owned by root and read-only for the runtime user.
COPY app /app/app

WORKDIR /app
ENV PATH=/opt/venv/bin:$PATH \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    ATLAS_ENV=production \
    APP_VERSION=${APP_VERSION} \
    GIT_COMMIT=${GIT_COMMIT} \
    BUILD_DATE=${BUILD_DATE}

USER 10001:10001
EXPOSE 8000

HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
  CMD ["python", "-c", "import urllib.request,sys; sys.exit(0 if urllib.request.urlopen('http://127.0.0.1:8000/health', timeout=2).status == 200 else 1)"]

# Exec form: uvicorn is PID 1 and receives SIGTERM directly.
ENTRYPOINT ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000", "--no-server-header", "--no-access-log"]
