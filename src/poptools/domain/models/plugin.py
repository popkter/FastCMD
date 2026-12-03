"""Optional runtime packages and their persisted installation records."""

from dataclasses import dataclass
from enum import StrEnum
from pathlib import PureWindowsPath
from typing import Literal, Self

from pydantic import BaseModel, ConfigDict, field_validator, model_validator


class PluginKind(StrEnum):
    PYTHON = "python"
    ANDROID = "android"
    POWERSHELL = "powershell"


class RuntimeSourceKind(StrEnum):
    MANAGED = "managed"
    CUSTOM = "custom"
    AUTO = "auto"


@dataclass(frozen=True)
class PluginPackage:
    version: str
    url: str
    digest: str
    algorithm: Literal["sha256", "sha512"] = "sha256"
    inner: str = ""


class PluginInstallRecord(BaseModel):
    """Contents of a plugin's installed.json, including the uninstall tombstone."""

    model_config = ConfigDict(frozen=True)

    directory: str | None = None
    package: PluginPackage | None = None
    removed: bool = False

    @field_validator("directory")
    @classmethod
    def single_directory_name(cls, value: str | None) -> str | None:
        if value is not None and (
            not value or value in {".", ".."} or PureWindowsPath(value).name != value
            or ":" in value or "\x00" in value
        ):
            raise ValueError("Expected a single installation directory name")
        return value

    @model_validator(mode="after")
    def validate_installation(self) -> Self:
        if self.removed:
            if self.directory is not None or self.package is not None:
                raise ValueError("A removed plugin cannot have an active installation")
        elif self.directory is None or self.package is None:
            raise ValueError("An installed plugin needs a directory and package")
        return self
