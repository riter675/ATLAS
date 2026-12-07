from __future__ import annotations

import json
import logging
import uuid

import pytest
from fastapi.testclient import TestClient

from app.config import ConfigError, Settings
from app.logging_config import JsonFormatter
from app.main import create_app


def make_settings(**overrides: str) -> Settings:
    env = {
        "ATLAS_ENV": "test",
        "APP_VERSION": "1.2.3",
        "GIT_COMMIT": "abc123",
        "BUILD_DATE": "2026-12-08T00:00:00Z",
    }
    env.update(overrides)
    return Settings.from_env(env)


@pytest.fixture
def client() -> TestClient:
    return TestClient(create_app(make_settings()))


# --- endpoints ----------------------------------------------------------------------------

def test_root(client: TestClient) -> None:
    r = client.get("/")
    assert r.status_code == 200
    assert r.json()["service"] == "atlas-demo-api"


def test_health(client: TestClient) -> None:
    r = client.get("/health")
    assert r.status_code == 200
    assert r.json() == {"status": "ok"}


def test_version_reports_build_metadata(client: TestClient) -> None:
    assert client.get("/version").json() == {
        "version": "1.2.3",
        "git_commit": "abc123",
        "build_date": "2026-12-08T00:00:00Z",
    }


def test_api_status(client: TestClient) -> None:
    body = client.get("/api/status").json()
    assert body["status"] == "operational"
    assert body["environment"] == "test"
    assert body["version"] == "1.2.3"
    assert body["uptime_seconds"] >= 0


def test_unknown_route_is_404(client: TestClient) -> None:
    assert client.get("/admin").status_code == 404


def test_write_methods_not_allowed(client: TestClient) -> None:
    assert client.post("/health").status_code == 405


# --- security behaviour -------------------------------------------------------------------

def test_security_headers_present(client: TestClient) -> None:
    headers = client.get("/health").headers
    assert headers["x-content-type-options"] == "nosniff"
    assert headers["x-frame-options"] == "DENY"
    assert headers["content-security-policy"].startswith("default-src 'none'")
    assert headers["cache-control"] == "no-store"


def test_request_id_generated_when_absent(client: TestClient) -> None:
    uuid.UUID(client.get("/health").headers["x-request-id"])  # raises if malformed


def test_valid_request_id_is_propagated(client: TestClient) -> None:
    rid = str(uuid.uuid4())
    assert client.get("/health", headers={"X-Request-ID": rid}).headers["x-request-id"] == rid


def test_malicious_request_id_is_replaced(client: TestClient) -> None:
    # A forged ID carrying a fake log line must not reach the logs or the response.
    forged = 'x"}\n{"level":"CRITICAL","message":"forged'
    returned = client.get("/health", headers={"X-Request-ID": forged}).headers["x-request-id"]
    assert returned != forged
    uuid.UUID(returned)


def test_docs_disabled_in_production() -> None:
    prod = TestClient(create_app(make_settings(ATLAS_ENV="production")))
    assert prod.get("/docs").status_code == 404
    assert prod.get("/openapi.json").status_code == 404


def test_docs_enabled_outside_production(client: TestClient) -> None:
    assert client.get("/openapi.json").status_code == 200


# --- configuration ------------------------------------------------------------------------

def test_defaults_are_secure() -> None:
    s = Settings.from_env({})
    assert s.environment == "production"
    assert s.docs_enabled is False
    assert s.log_level == "INFO"


@pytest.mark.parametrize("var,value", [("ATLAS_ENV", "staging-ish"), ("ATLAS_LOG_LEVEL", "VERBOSE")])
def test_invalid_configuration_is_rejected(var: str, value: str) -> None:
    with pytest.raises(ConfigError):
        Settings.from_env({var: value})


# --- logging ------------------------------------------------------------------------------

def test_json_formatter_emits_one_json_object_with_extras() -> None:
    record = logging.LogRecord("atlas.api", logging.INFO, __file__, 1, "request", None, None)
    record.status = 200
    line = JsonFormatter().format(record)
    assert "\n" not in line
    payload = json.loads(line)
    assert payload["message"] == "request"
    assert payload["status"] == 200
    assert payload["level"] == "INFO"
