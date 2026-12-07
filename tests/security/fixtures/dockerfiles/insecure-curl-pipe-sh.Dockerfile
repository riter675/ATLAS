# DF005: remote script piped into a shell (split across a line continuation)
FROM python:3.13-slim-trixie@sha256:168d3a5d10f2152f8e8d77b6843ac82c22a846cfefeef7afdf9aa630404e82a7
RUN apt-get update \
 && curl -fsSL https://example.com/install.sh | bash
USER 10001
