# ATLAS — Scenario D test image. DELIBERATELY VULNERABLE. NEVER DEPLOY.
#
# Purpose: prove that the vulnerability gate blocks an image with known Critical CVEs.
# Django 2.2.0 (2019) carries publicly documented Critical/High CVEs, for example
# CVE-2022-28346 (SQL injection in QuerySet.annotate/aggregate/extra, CVSS 9.8) and
# CVE-2022-34265 (SQL injection in Trunc/Extract, CVSS 9.8).
# The package is only installed and never imported or served: the image runs nothing
# exploitable. It exists so that Grype finds the vulnerable version in its metadata.
ARG BUILDER_IMAGE=cgr.dev/chainguard/python:latest-dev@sha256:f986be537cd1915982904bb071821cc97b4dedf65e79bfad394c1c2d35dca159
ARG RUNTIME_IMAGE=cgr.dev/chainguard/python:latest@sha256:dbf4eef72b07e2112cc104eec4fed2ddf58d2a7e2e488283371f96bab9b94ae8

FROM ${BUILDER_IMAGE} AS builder
USER root
RUN python -m venv /opt/venv \
 && /opt/venv/bin/pip install --no-cache-dir --no-deps --only-binary=:all: "Django==2.2"

FROM ${RUNTIME_IMAGE}
LABEL org.opencontainers.image.title="atlas-test-vulnerable" \
      org.opencontainers.image.description="ATLAS Scenario D fixture: known-vulnerable dependency. Do not deploy."
COPY --from=builder /opt/venv /opt/venv
USER 65532:65532
ENTRYPOINT ["/opt/venv/bin/python", "-c", "print('ATLAS scenario D fixture - not a service')"]
