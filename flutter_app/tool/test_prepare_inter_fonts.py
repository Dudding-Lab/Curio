import hashlib
import io
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import prepare_inter_fonts as fontprep


class InterContract(unittest.TestCase):
    def test_pinned_import_and_offline_reuse(self):
        data = b"synthetic test fixture"
        sha = hashlib.sha1(f"blob {len(data)}\0".encode() + data).hexdigest()
        with tempfile.TemporaryDirectory() as folder, patch.object(
            fontprep, "FILES", (("Inter[opsz,wght].ttf", "Inter-Regular.ttf", len(data), sha),)
        ):
            path = Path(folder)
            seen = []
            def fetch(url, timeout):
                seen.append(url)
                return io.BytesIO(data)
            fontprep.prepare(path, fetch)
            self.assertEqual((path / "Inter-Regular.ttf").read_bytes(), data)
            self.assertIn("%5Bopsz%2Cwght%5D", seen[0])
            fontprep.prepare(path, lambda *a, **k: self.fail("Unexpected network request"))
            (path / "Inter-Regular.ttf").write_bytes(b"modified")
            with self.assertRaises(ValueError):
                fontprep.prepare(path, fetch)

    def test_invalid_download_never_installed(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(
            fontprep, "FILES", (("test.ttf", "Inter-Regular.ttf", 4, "0" * 40),)
        ):
            with self.assertRaises(ValueError):
                fontprep.prepare(Path(folder), lambda *a, **k: io.BytesIO(b"fake"))
            self.assertFalse((Path(folder) / "Inter-Regular.ttf").exists())
