"""Atomic byte writes: the destination is the old bytes or the complete new bytes."""

from __future__ import annotations

from tools.fsutil import atomic_write_bytes


def test_atomic_write_bytes_replaces_the_destination_with_exactly_the_data(tmp_path) -> None:
    target = tmp_path / "nested" / "blob.bin"
    target.parent.mkdir(parents=True)
    target.write_bytes(b"old")

    atomic_write_bytes(target, b"\x00new\xff")

    assert target.read_bytes() == b"\x00new\xff"
    assert not [p for p in target.parent.iterdir() if p.suffix == ".tmp"]


def test_atomic_write_bytes_leaves_no_partial_file_when_the_replace_fails(tmp_path, monkeypatch) -> None:
    """Detects: a failure leaving a truncated destination in place."""
    import tools.fsutil as fsutil

    target = tmp_path / "blob.bin"
    target.write_bytes(b"original")

    def explode(_src: object, _dst: object) -> None:
        raise OSError("disk full")

    monkeypatch.setattr(fsutil, "_replace", explode)
    try:
        fsutil.atomic_write_bytes(target, b"replacement")
    except OSError:
        pass
    assert target.read_bytes() == b"original"
    assert not [p for p in tmp_path.iterdir() if p.suffix == ".tmp"]
