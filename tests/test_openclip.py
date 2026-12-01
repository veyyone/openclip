"""Unit tests for OpenClip core security and daemon logic."""

import io
import stat
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "src"))

import daemon  # noqa: E402
import security  # noqa: E402


def _make_sample_png(color=(40, 120, 220, 255)) -> bytes:
    img = Image.new("RGBA", (64, 32), color)
    buf = io.BytesIO()
    img.save(buf, format="PNG")
    return buf.getvalue()


class OpenClipSecurityTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp_dir = Path(self._tmp.name)
        self._orig_data_dir = security.DATA_DIR
        self._orig_history_file = security.HISTORY_FILE
        self._orig_keyring = security.keyring
        security.DATA_DIR = self.tmp_dir
        security.HISTORY_FILE = self.tmp_dir / "history.enc"
        security.keyring = None  # Force deterministic local .key file in temp dir
        self.sec = security.SecurityManager()

    def tearDown(self):
        security.DATA_DIR = self._orig_data_dir
        security.HISTORY_FILE = self._orig_history_file
        security.keyring = self._orig_keyring
        self._tmp.cleanup()

    def test_permissions_on_dir_and_files(self):
        data_dir = security.ensure_data_dir()
        self.assertEqual(stat.S_IMODE(data_dir.stat().st_mode), 0o700)

        target = data_dir / "secret.txt"
        security.secure_write(target, b"hello")
        self.assertEqual(stat.S_IMODE(target.stat().st_mode), 0o600)

    def test_text_history_encryption_roundtrip(self):
        sample = [{"type": "text", "preview": "hello world", "timestamp": 1234.5}]
        security.save_history(self.sec, sample)

        raw_on_disk = security.HISTORY_FILE.read_bytes()
        self.assertNotIn(b"hello world", raw_on_disk)
        self.assertEqual(security.load_history(self.sec), sample)

    def test_screenshot_saved_as_plain_png_with_0600_perms(self):
        png_bytes = _make_sample_png()
        saved = self.sec.save_image(png_bytes, "shot_1")

        self.assertEqual(saved.suffix, ".png")
        self.assertEqual(stat.S_IMODE(saved.stat().st_mode), 0o600)
        self.assertEqual(saved.read_bytes(), png_bytes)
        self.assertEqual(self.sec.load_image(saved), png_bytes)

    def test_legacy_encrypted_image_still_readable(self):
        png_bytes = _make_sample_png()
        legacy = self.tmp_dir / "img_old.enc"
        security.secure_write(legacy, self.sec.encrypt_bytes(png_bytes))
        self.assertEqual(self.sec.load_image(legacy), png_bytes)

    def test_password_manager_mime_filtering(self):
        self.assertTrue(security.is_password_manager_content(["text/plain", "x-kde-passwordManagerHint"]))
        self.assertTrue(security.is_password_manager_content(["application/x-keepassxc-secret"]))
        self.assertFalse(security.is_password_manager_content(["text/plain", "UTF8_STRING"]))


class OpenClipDaemonTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp_dir = Path(self._tmp.name)
        self._orig_sec_dir = security.DATA_DIR
        self._orig_sec_hist = security.HISTORY_FILE
        self._orig_daemon_dir = daemon.DATA_DIR
        self._orig_keyring = security.keyring

        security.DATA_DIR = self.tmp_dir
        security.HISTORY_FILE = self.tmp_dir / "history.enc"
        daemon.DATA_DIR = self.tmp_dir
        security.keyring = None

    def tearDown(self):
        security.DATA_DIR = self._orig_sec_dir
        security.HISTORY_FILE = self._orig_sec_hist
        daemon.DATA_DIR = self._orig_daemon_dir
        security.keyring = self._orig_keyring
        self._tmp.cleanup()

    def test_image_deduplication_and_orphan_pruning(self):
        with mock.patch.dict("os.environ", {"DISPLAY": "", "WAYLAND_DISPLAY": ""}), \
             mock.patch.object(daemon, "get_clipboard_mime_types", return_value=[]):
            d = daemon.ClipboardDaemon()
            d._has_display = False

            png1 = _make_sample_png((10, 20, 30, 255))
            png2 = _make_sample_png((200, 50, 50, 255))

            entry1 = d._make_image_entry(png1, "img_a")
            d._add_entry(entry1)
            entry1_dup = d._make_image_entry(png1, "img_a_dup")
            d._add_entry(entry1_dup)
            entry2 = d._make_image_entry(png2, "img_b")
            d._add_entry(entry2)

            # Identical image is deduplicated: only 2 image entries total
            self.assertEqual(len(d.history), 2)

            # Create an orphan .png and orphan img_*.enc; pruning should remove them
            orphan_png = self.tmp_dir / "img_orphan.png"
            orphan_enc = self.tmp_dir / "img_orphan.enc"
            orphan_png.write_bytes(b"stale")
            orphan_enc.write_bytes(b"stale")

            d._prune_orphaned_images()
            self.assertFalse(orphan_png.exists())
            self.assertFalse(orphan_enc.exists())
            self.assertTrue(security.HISTORY_FILE.exists())


if __name__ == "__main__":
    unittest.main()
