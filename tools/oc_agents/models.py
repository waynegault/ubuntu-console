"""Strict Pydantic v2 boundary models for OpenClaw agent config and auth helpers."""

from __future__ import annotations

from typing import Any

from pydantic import BaseModel, ConfigDict, Field, field_validator


def _reject_bool_int(value: Any) -> Any:
    """Reject booleans where an integer is required."""
    if isinstance(value, bool):
        raise ValueError("boolean values are not valid integers")
    return value


class SecretRefPlan(BaseModel):
    """Planned OpenClaw config SecretRef patch and operator status messages."""

    model_config = ConfigDict(extra="forbid")

    patch: dict[str, Any] = Field(default_factory=dict)
    changed: int = Field(ge=0)
    skipped: int = Field(ge=0)
    changed_paths: list[str] = Field(default_factory=list)
    failed_note: str = ""
    env_msg_ok: str = ""
    env_msg_failed: str = ""

    @field_validator("changed", "skipped", mode="before")
    @classmethod
    def _no_bool(cls, value: Any) -> Any:
        return _reject_bool_int(value)


class PatchVerifyResult(BaseModel):
    """Read-back verification summary for a persisted OpenClaw config patch."""

    model_config = ConfigDict(extra="forbid")

    landed: int = Field(ge=0)
    total: int = Field(ge=0)
    missing: list[str] = Field(default_factory=list)

    @field_validator("landed", "total", mode="before")
    @classmethod
    def _no_bool(cls, value: Any) -> Any:
        return _reject_bool_int(value)


class AuthSyncResult(BaseModel):
    """Per-agent SQLite auth profile SecretRef synchronization summary."""

    model_config = ConfigDict(extra="forbid")

    stores_written: int = Field(ge=0)
    stores_unchanged: int = Field(ge=0)
    skipped: int = Field(ge=0)
    default_agent: str = ""
    config_error: str = ""

    @field_validator("stores_written", "stores_unchanged", "skipped", mode="before")
    @classmethod
    def _no_bool(cls, value: Any) -> Any:
        return _reject_bool_int(value)
