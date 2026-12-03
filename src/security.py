"""
OpenClip Security Module
Handles AES encryption via Fernet, key storage in GNOME Keyring,
file permissions, and password-manager MIME-type filtering.
"""

import os
import stat
import logging
from pathlib import Path

# ---------------------------------------------------------------------------
# Optional imports – fail gracefully so unit tests / CI can still import us
# ---------------------------------------------------------------------------
try:
    from cryptography.fernet import Fernet
except ImportError:
    Fernet = None  # type: ignore

try:
    import keyring
except ImportError:
    keyring = None  # type: ignore

# ---------------------------------------------------------------------------
# Constants
# ---------------------------------------------------------------------------
KEYRING_SERVICE = "openclip"
KEYRING_USERNAME = "fernet-key"
LEGACY_DATA_DIR = Path.home() / ".local" / "share" / "openclip"


def get_runtime_data_dir() -> Path:
    """
    Return the ephemeral per-boot runtime directory for clipboard data.
    Uses $XDG_RUNTIME_DIR/openclip (or /run/user/<uid>/openclip, which is
    tmpfs on Ubuntu — preserved across sleep/suspend and automatically wiped
    on shutdown or reboot). Falls back to /tmp/openclip_<uid>.
    """
    runtime_root = os.environ.get("XDG_RUNTIME_DIR")
    if runtime_root:
        return Path(runtime_root) / "openclip"
    run_user = Path(f"/run/user/{os.getuid()}")
    if run_user.is_dir():
        return run_user / "openclip"
    return Path(f"/tmp/openclip_{os.getuid()}")


DATA_DIR = get_runtime_data_dir()
HISTORY_FILE = DATA_DIR / "history.enc"

# MIME types that indicate a password-manager secret – skip these entries
_PM_MIME_BLOCKLIST = {
    "x-kde-passwordmanagerhint",  # lowercased for comparison
    "application/x-keepassxc-secret",
}

log = logging.getLogger(__name__)


# ---------------------------------------------------------------------------
# Data directory setup & ephemeral boot lifecycle
# ---------------------------------------------------------------------------

def ensure_data_dir() -> Path:
    """
    Create the runtime openclip directory with strict owner-only permissions
    (chmod 700 for directories, chmod 600 for files).
    Returns the data directory path.
    """
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    os.chmod(DATA_DIR, stat.S_IRWXU)  # 700
    return DATA_DIR


def get_boot_id() -> str:
    """Return the current Linux kernel boot UUID, or 'unknown' if unavailable."""
    boot_id_path = Path("/proc/sys/kernel/random/boot_id")
    try:
        return boot_id_path.read_text(encoding="utf-8").strip()
    except OSError:
        return "unknown"


def _wipe_clipboard_artifacts(target_dir: Path) -> None:
    """Remove stored clipboard history, images, and fallback key files in *target_dir*."""
    for pattern in ("history.enc", "*.png", "*.enc", ".key"):
        for item in target_dir.glob(pattern):
            try:
                item.unlink(missing_ok=True)
            except OSError as exc:
                log.warning("Could not remove %s: %s", item, exc)


def ensure_runtime_boot_clean(data_dir: Path | None = None, boot_id: str | None = None) -> None:
    """
    Ensure clipboard history is wiped after a system shutdown/restart while
    preserving it while the machine is on or sleeping/waking within the same boot.
    """
    target_dir = data_dir if data_dir is not None else DATA_DIR
    target_dir.mkdir(parents=True, exist_ok=True)
    os.chmod(target_dir, stat.S_IRWXU)

    current_boot = boot_id if boot_id is not None else get_boot_id()
    boot_file = target_dir / ".boot_id"
    previous_boot = ""
    if boot_file.exists():
        try:
            previous_boot = boot_file.read_text(encoding="utf-8", errors="ignore").strip()
        except OSError:
            previous_boot = ""

    if previous_boot != current_boot:
        _wipe_clipboard_artifacts(target_dir)
        boot_file.write_text(current_boot, encoding="utf-8")
        os.chmod(boot_file, stat.S_IRUSR | stat.S_IWUSR)
        log.info("New boot detected; initialized clean ephemeral clipboard storage.")


def cleanup_legacy_persistent_data(legacy_dir: Path | None = None) -> None:
    """Remove any persistent clipboard files from older versions in ~/.local/share/openclip."""
    old_dir = legacy_dir if legacy_dir is not None else LEGACY_DATA_DIR
    if not old_dir.is_dir():
        return
    try:
        if old_dir.resolve() == DATA_DIR.resolve():
            return
    except OSError:
        pass
    _wipe_clipboard_artifacts(old_dir)
    try:
        (old_dir / "daemon.log").unlink(missing_ok=True)
        old_dir.rmdir()
    except OSError:
        pass


def secure_write(path: Path, data: bytes) -> None:
    """Write *data* to *path* then set permissions to 600 (owner r/w only)."""
    ensure_data_dir()
    path.write_bytes(data)
    os.chmod(path, stat.S_IRUSR | stat.S_IWUSR)  # 600


# ---------------------------------------------------------------------------
# Key management via GNOME Keyring
# ---------------------------------------------------------------------------

def _load_or_create_key() -> bytes:
    """
    Load the Fernet key from the GNOME Keyring.
    If no key is stored yet, generate one and persist it.
    Falls back to a local key file when the keyring is unavailable.
    """
    if keyring is not None:
        try:
            stored = keyring.get_password(KEYRING_SERVICE, KEYRING_USERNAME)
            if stored:
                return stored.encode()
            key = Fernet.generate_key()
            keyring.set_password(KEYRING_SERVICE, KEYRING_USERNAME, key.decode())
            log.info("Generated and stored new Fernet key in GNOME Keyring.")
            return key
        except Exception as exc:
            log.warning("GNOME Keyring unavailable (%s); falling back to key file.", exc)

    # Fallback: store key in a 600-permission file inside the data dir
    key_file = DATA_DIR / ".key"
    ensure_data_dir()
    if key_file.exists():
        return key_file.read_bytes().strip()
    key = Fernet.generate_key()
    secure_write(key_file, key)
    log.info("Generated and stored new Fernet key in key file.")
    return key


# ---------------------------------------------------------------------------
# Encryption / decryption helpers
# ---------------------------------------------------------------------------

class SecurityManager:
    """Central security facade used by daemon and UI."""

    def __init__(self):
        ensure_data_dir()
        if Fernet is None:
            raise RuntimeError(
                "The 'cryptography' package is not installed. "
                "Install it with: pip3 install cryptography"
            )
        key = _load_or_create_key()
        self._fernet = Fernet(key)

    # --- text ---

    def encrypt_text(self, plaintext: str) -> bytes:
        """Encrypt a UTF-8 string and return the ciphertext bytes."""
        return self._fernet.encrypt(plaintext.encode("utf-8"))

    def decrypt_text(self, ciphertext: bytes) -> str:
        """Decrypt ciphertext bytes to a UTF-8 string."""
        return self._fernet.decrypt(ciphertext).decode("utf-8")

    # --- binary (images) ---

    def encrypt_bytes(self, data: bytes) -> bytes:
        """Encrypt raw bytes (e.g. PNG image data)."""
        return self._fernet.encrypt(data)

    def decrypt_bytes(self, ciphertext: bytes) -> bytes:
        """Decrypt ciphertext bytes back to raw bytes."""
        return self._fernet.decrypt(ciphertext)

    # --- image files (unencrypted PNG with strict 600 permissions) ---

    def save_image(self, image_data: bytes, filename: str) -> Path:
        """
        Save *image_data* (PNG bytes) directly to DATA_DIR/<filename>.png
        with owner-only (chmod 600) permissions.
        """
        stem = filename[:-4] if filename.endswith(".png") else filename
        img_path = DATA_DIR / f"{stem}.png"
        secure_write(img_path, image_data)
        return img_path

    def load_image(self, image_path: Path) -> bytes:
        """Load raw image bytes from a PNG file (or decrypt legacy .enc files)."""
        raw = image_path.read_bytes()
        if image_path.suffix == ".enc":
            return self.decrypt_bytes(raw)
        return raw

    def delete_image(self, image_path: Path) -> None:
        """Remove an image file if it exists."""
        try:
            image_path.unlink(missing_ok=True)
        except Exception as exc:
            log.warning("Could not delete image %s: %s", image_path, exc)


# ---------------------------------------------------------------------------
# History persistence (JSON encrypted)
# ---------------------------------------------------------------------------

def load_history(sec: SecurityManager) -> list:
    """
    Load and decrypt the clipboard history from HISTORY_FILE.
    Returns an empty list if the file does not exist or cannot be decrypted.
    """
    import json
    if not HISTORY_FILE.exists():
        return []
    try:
        raw = HISTORY_FILE.read_bytes()
        plaintext = sec.decrypt_text(raw)
        return json.loads(plaintext)
    except Exception as exc:
        log.error("Failed to load history: %s", exc)
        return []


def save_history(sec: SecurityManager, history: list) -> None:
    """Encrypt and persist the clipboard history list to HISTORY_FILE."""
    import json
    plaintext = json.dumps(history, ensure_ascii=False)
    ciphertext = sec.encrypt_text(plaintext)
    secure_write(HISTORY_FILE, ciphertext)


# ---------------------------------------------------------------------------
# Password-manager filtering
# ---------------------------------------------------------------------------

def is_password_manager_content(mime_types: list[str]) -> bool:
    """
    Return True if *mime_types* contains any MIME type that indicates
    the clipboard content originates from a password manager and should
    not be recorded.
    """
    lowered = {m.lower() for m in mime_types}
    return bool(lowered & _PM_MIME_BLOCKLIST)
