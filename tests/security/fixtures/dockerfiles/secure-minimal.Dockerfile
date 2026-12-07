# Compliant multi-stage file: must pass
ARG BASE=python:3.13-slim-trixie@sha256:168d3a5d10f2152f8e8d77b6843ac82c22a846cfefeef7afdf9aa630404e82a7
FROM ${BASE} AS build
RUN echo build
FROM ${BASE}
ARG APP_VERSION=1.0
ENV LOG_LEVEL=INFO
USER 10001:10001
