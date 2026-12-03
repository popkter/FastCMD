from dataclasses import asdict

import pytest
from pydantic import ValidationError

from poptools.domain.models.plugin import PluginInstallRecord, PluginKind, PluginPackage


@pytest.mark.parametrize(
    ("plugin", "algorithm", "inner"),
    [
        (PluginKind.PYTHON, "sha512", "tools"),
        (PluginKind.ANDROID, "sha256", "scrcpy-win64-v3.3"),
        (PluginKind.POWERSHELL, "sha256", ""),
    ],
)
def test_installed_json_round_trip(plugin, algorithm, inner):
    package = PluginPackage(
        "3.3", f"https://example.org/{plugin}.zip", "a" * (128 if algorithm == "sha512" else 64),
        algorithm, inner,
    )
    raw = {"directory": "3.3-0123456789ab", "package": asdict(package), "removed": False}
    record = PluginInstallRecord.model_validate(raw)

    assert record.package == package
    assert record.model_dump(mode="json") == raw


def test_uninstall_tombstone_round_trip():
    raw = {"removed": True}
    record = PluginInstallRecord.model_validate(raw)
    assert record.model_dump(exclude_none=True) == raw


@pytest.mark.parametrize("directory", ["", ".", "..", "../other", r"..\other", "C:other", "/root"])
def test_install_record_rejects_invalid_directory(directory):
    package = PluginPackage("3.3", "https://example.org/pkg", "a" * 64)
    with pytest.raises(ValidationError, match="directory"):
        PluginInstallRecord(directory=directory, package=package)


@pytest.mark.parametrize("raw", [{}, {"directory": "3.3"}, {"removed": True, "directory": "3.3"}])
def test_incomplete_or_contradictory_records_fail_validation(raw):
    with pytest.raises(ValidationError):
        PluginInstallRecord.model_validate(raw)
