# DF006: world-writable application directory
FROM python:3.13-slim-trixie@sha256:168d3a5d10f2152f8e8d77b6843ac82c22a846cfefeef7afdf9aa630404e82a7
RUN mkdir /app && chmod -R 777 /app
USER 10001
