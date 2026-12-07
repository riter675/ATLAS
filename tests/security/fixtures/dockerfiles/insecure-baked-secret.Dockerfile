# DF004: credential baked into a layer
FROM python:3.13-slim-trixie@sha256:168d3a5d10f2152f8e8d77b6843ac82c22a846cfefeef7afdf9aa630404e82a7
ENV DB_PASSWORD=changeme
ARG API_TOKEN=abc123
USER 10001
