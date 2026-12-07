"""Environment-based configuration.

Kept dependency-free on purpose: every extra package enlarges the SBOM and the attack
surface of the workload that the ATLAS pipeline protects.
"""

from __future__ import annotations

import os
from dataclasses import dataclass

_ALLOWED_ENVIRONMENTS = frozenset({"development", "test", "production"})
_ALLOWED_LOG_LEVELS = frozenset({"DEBUG", "INFO", "WARNING", "ERROR", "CRITICAL"})


class ConfigError(ValueError):
    """Raised when an environment variable holds an invalid value."""


@dataclass(frozen=True)
class Settings:
    app_name: str
    environment: str
    log_level: str
    version: str
    git_commit: str
    build_date: str

    @property
    def docs_enabled(self) -> bool:
        # Interactive API docs are an unnecessary surface in production.
        return self.environment != "production"

    @classmethod
    def from_env(cls, env: dict[str, str] | None = None) -> Settings:
        source = os.environ if env is None else env

        environment = source.get("ATLAS_ENV", "production").strip().lower()
        if environment not in _ALLOWED_ENVIRONMENTS:
            raise ConfigError(
                f"ATLAS_ENV must be one of {sorted(_ALLOWED_ENVIRONMENTS)}, got {environment!r}"
            )

        log_level = source.get("ATLAS_LOG_LEVEL", "INFO").strip().upper()
        if log_level not in _ALLOWED_LOG_LEVELS:
            raise ConfigError(
                f"ATLAS_LOG_LEVEL must be one of {sorted(_ALLOWED_LOG_LEVELS)}, got {log_level!r}"
            )

        return cls(
            app_name="atlas-demo-api",
            environment=environment,
            log_level=log_level,
            # Build metadata is injected at image build time (Dockerfile ARG -> ENV).
            version=source.get("APP_VERSION", "0.0.0-dev"),
            git_commit=source.get("GIT_COMMIT", "unknown"),
            build_date=source.get("BUILD_DATE", "unknown"),
        )
