"""Prepare reproducible, locally bundled Inter fonts before Flutter builds."""
from __future__ import annotations

import hashlib
from pathlib import Path
import tempfile
import urllib.parse
import urllib.request

PROJECT = Path(__file__).resolve().parents[1]
SOURCE = "https://raw.githubusercontent.com/google/fonts/e1d6480102fed30739fead0faee463101f892c8f/ofl/inter/"
FILES = (
    ("Inter[opsz,wght].ttf", "Inter-Regular.ttf", 876576, "047c92f6e2212473dc436020afed689527076d44"),
    ("Inter-Italic[opsz,wght].ttf", "Inter-Italic.ttf", 906596, "c177578428248f08eedcc60e292acc6f414c2167"),
    ("OFL.txt", "OFL.txt", 4377, "21f6aff961064c2e429f570995e446bcdd555422"),
)


def verify(data: bytes, size: int, git_sha: str) -> None:
    digest = hashlib.sha1(f"blob {len(data)}\0".encode("ascii") + data).hexdigest()
    if len(data) != size or digest != git_sha:
        raise ValueError("Inter resource integrity mismatch")


def prepare(target: Path, opener=urllib.request.urlopen) -> None:
    target.mkdir(parents=True, exist_ok=True)
    for source, name, size, sha in FILES:
        path = target / name
        if path.exists():
            verify(path.read_bytes(), size, sha)
            continue
        url = SOURCE + urllib.parse.quote(source, safe="")
        with opener(url, timeout=30) as response:
            data = response.read(size + 1)
        verify(data, size, sha)
        # Never write unverified bytes or replace an existing local font.
        with tempfile.NamedTemporaryFile(dir=target, delete=False) as output:
            temp = Path(output.name)
            output.write(data)
        try:
            temp.replace(path)
        finally:
            temp.unlink(missing_ok=True)
    print("Verified pinned Inter font files and OFL license.")


if __name__ == "__main__":
    prepare(PROJECT / "fonts/inter")
