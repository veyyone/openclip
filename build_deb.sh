#!/usr/bin/env bash
# build_deb.sh – Build the OpenClip .deb package
# Usage: ./build_deb.sh
set -euo pipefail

PACKAGE="openclip"
RAW_VERSION="${1:-${VERSION:-$(cat VERSION 2>/dev/null || echo 1.0.0)}}"
VERSION="${RAW_VERSION#v}"
ARCH="all"
BUILD_DIR="$(pwd)/build/${PACKAGE}_${VERSION}_${ARCH}"

echo "==> Cleaning previous build..."
rm -rf "$(pwd)/build"

# ---------------------------------------------------------------------------
# 1. Directory layout
# ---------------------------------------------------------------------------
echo "==> Creating package directory layout..."

# Application library
install -d "${BUILD_DIR}/usr/lib/openclip"

# Executables
install -d "${BUILD_DIR}/usr/bin"

# XDG autostart
install -d "${BUILD_DIR}/etc/xdg/autostart"

# Desktop application entry
install -d "${BUILD_DIR}/usr/share/applications"

# Man page directory
install -d "${BUILD_DIR}/usr/share/man/man1"

# DEBIAN control directory
install -d "${BUILD_DIR}/DEBIAN"

# ---------------------------------------------------------------------------
# 2. Install application source
# ---------------------------------------------------------------------------
echo "==> Installing application files..."
install -m 644 src/daemon.py      "${BUILD_DIR}/usr/lib/openclip/daemon.py"
install -m 644 src/ui.py          "${BUILD_DIR}/usr/lib/openclip/ui.py"
install -m 644 src/security.py    "${BUILD_DIR}/usr/lib/openclip/security.py"
install -m 644 src/x11_helper.py  "${BUILD_DIR}/usr/lib/openclip/x11_helper.py"

# ---------------------------------------------------------------------------
# 3. Launcher scripts (wrapping the Python modules)
# ---------------------------------------------------------------------------
echo "==> Creating launcher scripts..."

cat > "${BUILD_DIR}/usr/bin/openclip" << 'SCRIPT'
#!/bin/sh
exec python3 /usr/lib/openclip/ui.py "$@"
SCRIPT
chmod 755 "${BUILD_DIR}/usr/bin/openclip"

cat > "${BUILD_DIR}/usr/bin/openclip-daemon" << 'SCRIPT'
#!/bin/sh
exec python3 /usr/lib/openclip/daemon.py "$@"
SCRIPT
chmod 755 "${BUILD_DIR}/usr/bin/openclip-daemon"

# ---------------------------------------------------------------------------
# 4. XDG Autostart entry (starts daemon on login)
# ---------------------------------------------------------------------------
echo "==> Installing autostart entry..."
cat > "${BUILD_DIR}/etc/xdg/autostart/openclip.desktop" << 'DESKTOP'
[Desktop Entry]
Type=Application
Name=OpenClip Daemon
Comment=Secure clipboard history manager daemon
Exec=openclip-daemon
Icon=edit-paste
Terminal=false
NoDisplay=true
Categories=Utility;
X-GNOME-Autostart-enabled=true
DESKTOP

# ---------------------------------------------------------------------------
# 5. .desktop application entry (for launcher / Alt+F2)
# ---------------------------------------------------------------------------
cat > "${BUILD_DIR}/usr/share/applications/openclip.desktop" << 'DESKTOP'
[Desktop Entry]
Version=1.0
Type=Application
Name=OpenClip
GenericName=Clipboard Manager
Comment=Secure Windows-style clipboard history (Super+V)
Exec=openclip
Icon=edit-paste
Terminal=false
StartupNotify=false
Categories=Utility;GTK;
Keywords=clipboard;history;copy;paste;
DESKTOP

# ---------------------------------------------------------------------------
# 6. DEBIAN/control
# ---------------------------------------------------------------------------
echo "==> Writing DEBIAN/control..."
cat > "${BUILD_DIR}/DEBIAN/control" << CONTROL
Package: ${PACKAGE}
Version: ${VERSION}
Section: utils
Priority: optional
Architecture: ${ARCH}
Depends: python3 (>= 3.10),
 python3-tk,
 python3-pil,
 python3-cryptography,
 python3-keyring,
 xclip,
 wl-clipboard,
 xdotool,
 wtype
Maintainer: veyyone <veyyonemuruganantham@gmail.com>
Homepage: https://github.com/veyyone/openclip
Description: Secure Windows-style clipboard manager for Ubuntu
 OpenClip records clipboard history (text and screenshots) locally and lets you
 browse and paste any recent entry with a single click using Super+V.
 .
 Supports both Wayland (wl-paste / wl-copy / wtype) and X11 (libXtst / xclip).
 Text history is encrypted with Fernet (AES-128-CBC + HMAC-SHA256) with the key
 stored in the GNOME Keyring, while screenshots are saved as owner-only PNGs.
 .
 100% offline. No telemetry. Password-manager content is never recorded.
CONTROL

# ---------------------------------------------------------------------------
# 7. DEBIAN/postinst – bind Super+V shortcut & start daemon for desktop user
# ---------------------------------------------------------------------------
echo "==> Writing DEBIAN/postinst..."
cat > "${BUILD_DIR}/DEBIAN/postinst" << 'POSTINST'
#!/bin/sh
set -e

if [ "$1" != "configure" ]; then
    exit 0
fi

# Detect the real desktop user (especially when installed via sudo apt install)
TARGET_USER="${SUDO_USER:-}"
if [ -z "$TARGET_USER" ] || [ "$TARGET_USER" = "root" ]; then
    TARGET_USER=$(who 2>/dev/null | awk 'NR==1 {print $1}')
fi

STARTED_LIVE=0
SHORTCUT_SET=0

if [ -n "$TARGET_USER" ] && [ "$TARGET_USER" != "root" ] && id "$TARGET_USER" >/dev/null 2>&1; then
    TARGET_UID=$(id -u "$TARGET_USER")
    BUS_ADDR="unix:path=/run/user/${TARGET_UID}/bus"

    if [ -S "/run/user/${TARGET_UID}/bus" ]; then
        # Helper to run commands inside the user's desktop D-Bus session
        run_as_user() {
            if command -v runuser >/dev/null 2>&1; then
                runuser -u "$TARGET_USER" -- env DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" "$@"
            else
                su -s /bin/sh "$TARGET_USER" -c "DBUS_SESSION_BUS_ADDRESS='$BUS_ADDR' $*"
            fi
        }

        # 1. Register Super+V shortcut via gsettings
        if command -v gsettings >/dev/null 2>&1; then
            SCHEMA="org.gnome.settings-daemon.plugins.media-keys"
            KEY="custom-keybindings"
            NEW_PATH="/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/openclip/"
            CUSTOM_SCHEMA="${SCHEMA}.custom-keybinding:${NEW_PATH}"

            EXISTING=$(run_as_user gsettings get "$SCHEMA" "$KEY" 2>/dev/null || echo "@as []")
            NEW_LIST=$(python3 -c '
import ast, sys
raw, target = sys.argv[1].strip(), sys.argv[2]
items = [] if raw.startswith("@as") else list(ast.literal_eval(raw))
if target not in items:
    items.append(target)
print(repr(items))
' "$EXISTING" "$NEW_PATH" 2>/dev/null || echo "")

            if [ -n "$NEW_LIST" ]; then
                run_as_user gsettings set "$CUSTOM_SCHEMA" name "OpenClip" 2>/dev/null || true
                run_as_user gsettings set "$CUSTOM_SCHEMA" command "/usr/bin/openclip" 2>/dev/null || true
                run_as_user gsettings set "$CUSTOM_SCHEMA" binding "<Super>v" 2>/dev/null || true
                run_as_user gsettings set "$SCHEMA" "$KEY" "$NEW_LIST" 2>/dev/null && SHORTCUT_SET=1 || true
            fi
        fi

        # 2. Start (or restart) openclip-daemon immediately in active desktop session
        USER_ENV=$(run_as_user systemctl --user show-environment 2>/dev/null || true)
        USER_DISPLAY=$(printf '%s\n' "$USER_ENV" | sed -n 's/^DISPLAY=//p' | head -n1)
        USER_WAYLAND=$(printf '%s\n' "$USER_ENV" | sed -n 's/^WAYLAND_DISPLAY=//p' | head -n1)
        USER_XAUTH=$(printf '%s\n' "$USER_ENV" | sed -n 's/^XAUTHORITY=//p' | head -n1)

        if [ -n "$USER_DISPLAY" ] || [ -n "$USER_WAYLAND" ]; then
            pkill -u "$TARGET_USER" -f "/usr/lib/openclip/daemon.py" 2>/dev/null || true
            runuser -u "$TARGET_USER" -- env \
                DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" \
                ${USER_DISPLAY:+DISPLAY="$USER_DISPLAY"} \
                ${USER_WAYLAND:+WAYLAND_DISPLAY="$USER_WAYLAND"} \
                ${USER_XAUTH:+XAUTHORITY="$USER_XAUTH"} \
                python3 -c '
import subprocess
subprocess.Popen(
    ["/usr/bin/openclip-daemon"],
    stdin=subprocess.DEVNULL,
    stdout=subprocess.DEVNULL,
    stderr=subprocess.DEVNULL,
    start_new_session=True,
    close_fds=True,
)
' >/dev/null 2>&1 && STARTED_LIVE=1 || true
        fi
    fi
fi

if [ "$SHORTCUT_SET" = "1" ]; then
    echo "OpenClip: Super+V shortcut registered for $TARGET_USER."
fi
if [ "$STARTED_LIVE" = "1" ]; then
    echo "OpenClip: Daemon started in background. Press Super+V anytime!"
else
    echo "OpenClip installed. Log out and back in, then press Super+V."
fi
exit 0
POSTINST
chmod 755 "${BUILD_DIR}/DEBIAN/postinst"

# ---------------------------------------------------------------------------
# 8. DEBIAN/prerm – stop daemon and remove Super+V shortcut on uninstall
# ---------------------------------------------------------------------------
cat > "${BUILD_DIR}/DEBIAN/prerm" << 'PRERM'
#!/bin/sh
set -e

# Stop any running openclip daemon instances
pkill -f "/usr/lib/openclip/daemon.py" 2>/dev/null || true

TARGET_USER="${SUDO_USER:-}"
if [ -z "$TARGET_USER" ] || [ "$TARGET_USER" = "root" ]; then
    TARGET_USER=$(who 2>/dev/null | awk 'NR==1 {print $1}')
fi

if [ -n "$TARGET_USER" ] && [ "$TARGET_USER" != "root" ] && id "$TARGET_USER" >/dev/null 2>&1; then
    TARGET_UID=$(id -u "$TARGET_USER")
    BUS_ADDR="unix:path=/run/user/${TARGET_UID}/bus"
    if [ -S "/run/user/${TARGET_UID}/bus" ] && command -v gsettings >/dev/null 2>&1 && command -v runuser >/dev/null 2>&1; then
        SCHEMA="org.gnome.settings-daemon.plugins.media-keys"
        NEW_PATH="/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/openclip/"
        EXISTING=$(runuser -u "$TARGET_USER" -- env DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" gsettings get "$SCHEMA" custom-keybindings 2>/dev/null || echo "@as []")
        NEW_LIST=$(python3 -c '
import ast, sys
raw, target = sys.argv[1].strip(), sys.argv[2]
items = [] if raw.startswith("@as") else list(ast.literal_eval(raw))
items = [x for x in items if x != target]
print("@as []" if not items else repr(items))
' "$EXISTING" "$NEW_PATH" 2>/dev/null || echo "")
        if [ -n "$NEW_LIST" ]; then
            runuser -u "$TARGET_USER" -- env DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" gsettings set "$SCHEMA" custom-keybindings "$NEW_LIST" 2>/dev/null || true
        fi
    fi
fi

exit 0
PRERM
chmod 755 "${BUILD_DIR}/DEBIAN/prerm"

# ---------------------------------------------------------------------------
# 9. DEBIAN/copyright (brief)
# ---------------------------------------------------------------------------
cat > "${BUILD_DIR}/DEBIAN/copyright" << 'COPYRIGHT'
Format: https://www.debian.org/doc/packaging-manuals/copyright-format/1.0/
Upstream-Name: openclip
Source: https://github.com/veyyone/openclip

Files: *
Copyright: 2024-2026 veyyone / OpenClip Contributors
License: MIT
COPYRIGHT

# ---------------------------------------------------------------------------
# 10. Build the package
# ---------------------------------------------------------------------------
echo "==> Building .deb package..."
dpkg-deb --build --root-owner-group "${BUILD_DIR}"

DEB_FILE="$(pwd)/build/${PACKAGE}_${VERSION}_${ARCH}.deb"
echo ""
echo "✅  Package built successfully: ${DEB_FILE}"
echo ""
echo "Install with:"
echo "  sudo apt install ./build/${PACKAGE}_${VERSION}_${ARCH}.deb"
echo ""
echo "Or inspect with:"
echo "  dpkg-deb -I ./build/${PACKAGE}_${VERSION}_${ARCH}.deb"
