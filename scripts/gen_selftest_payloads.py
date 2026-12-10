#!/usr/bin/env python3
"""Generate the ZIP fixtures used by the Velvet self-test app.

Creates, next to the harness sources:

  SelfTest/Resources/sample.zip  valid .simruntime with deflate + stored
                                 entries, a 1 MiB blob, an executable file,
                                 a symlink and a non-ASCII name
  SelfTest/Resources/evil.zip    archive with a "../" path traversal entry

Run after changing the fixture layout: python3 scripts/gen_selftest_payloads.py
"""

from __future__ import annotations

import hashlib
import json
import random
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "SelfTest" / "Resources"
BLOB_SIZE = 1024 * 1024
STREAM_SIZE = 8 * 1024 * 1024


def write_entry(zf: zipfile.ZipFile, name: str, data: bytes, *, mode: int, compress: bool) -> None:
    info = zipfile.ZipInfo(name)
    info.create_system = 3  # Unix, so external_attr carries the mode
    info.external_attr = (mode & 0xFFFF) << 16
    info.compress_type = zipfile.ZIP_DEFLATED if compress else zipfile.ZIP_STORED
    info.date_time = (2026, 1, 1, 0, 0, 0)
    zf.writestr(info, data)


def write_symlink(zf: zipfile.ZipFile, name: str, target: str) -> None:
    info = zipfile.ZipInfo(name)
    info.create_system = 3
    info.external_attr = (0o120777 & 0xFFFF) << 16
    info.compress_type = zipfile.ZIP_STORED
    info.date_time = (2026, 1, 1, 0, 0, 0)
    zf.writestr(info, target.encode("utf-8"))


def build() -> dict[str, object]:
    OUT.mkdir(parents=True, exist_ok=True)
    blob = bytes((index * 37 + 11) % 251 for index in range(BLOB_SIZE))
    library = b"velvet self-test dylib\n" * 8
    plist = (
        b'<?xml version="1.0" encoding="UTF-8"?>\n'
        b'<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" '
        b'"http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n'
        b'<plist version="1.0">\n<dict>\n'
        b"\t<key>CFBundleIdentifier</key>\n"
        b"\t<string>com.apple.CoreSimulator.SimRuntime.iOS-26-0</string>\n"
        b"\t<key>CFBundleName</key>\n\t<string>Sample</string>\n"
        b"\t<key>CFBundlePackageType</key>\n\t<string>SIFR</string>\n"
        b"\t<key>DTPlatformVersion</key>\n\t<string>26.0</string>\n"
        b"</dict>\n</plist>\n"
    )
    root = "Sample.simruntime/Contents"
    sample = OUT / "sample.zip"
    with zipfile.ZipFile(sample, "w", allowZip64=True) as zf:
        write_entry(zf, f"{root}/Info.plist", plist, mode=0o644, compress=True)
        write_entry(zf, f"{root}/Resources/RuntimeRoot/System/Library/blob.bin", blob,
                    mode=0o644, compress=True)
        write_entry(zf, f"{root}/Resources/RuntimeRoot/usr/lib/libtest.dylib", library,
                    mode=0o755, compress=False)
        write_symlink(zf, f"{root}/Resources/RuntimeRoot/usr/lib/link.dylib", "libtest.dylib")
        write_entry(zf, f"{root}/Resources/RuntimeRoot/System/Library/café.txt",
                    "unicode name\n".encode("utf-8"), mode=0o644, compress=False)

    evil = OUT / "evil.zip"
    with zipfile.ZipFile(evil, "w") as zf:
        write_entry(zf, "../escaped.txt", b"should never be written\n", mode=0o644, compress=False)
        write_entry(zf, "Safe.simruntime/Contents/Info.plist", plist, mode=0o644, compress=True)

    # A larger, incompressible stream fixture: download, resume and checksum
    # tests need a transfer long enough to cancel part way through.
    stream = OUT / "stream.bin"
    stream.write_bytes(random.Random(1337).randbytes(STREAM_SIZE))

    manifest = {
        "streamSize": STREAM_SIZE,
        "streamSHA256": hashlib.sha256(stream.read_bytes()).hexdigest(),
        "blobSize": BLOB_SIZE,
        "blobSHA256": hashlib.sha256(blob).hexdigest(),
        "librarySize": len(library),
        "librarySHA256": hashlib.sha256(library).hexdigest(),
        "sampleSize": sample.stat().st_size,
        "sampleSHA256": hashlib.sha256(sample.read_bytes()).hexdigest(),
        "evilSize": evil.stat().st_size,
    }
    (OUT / "fixtures.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(manifest, indent=2))
    return manifest


if __name__ == "__main__":
    build()
