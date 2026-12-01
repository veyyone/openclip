#!/usr/bin/env bash
# install.sh – One-step setup when installing OpenClip from source
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "==> Checking system dependencies..."
APT_PKGS=(
    python3-tk
    python3-pil
    python3-cryptography
    python3-keyring
    xclip
    wl-clipboard
    wtype
)

if command -v apt-get >/dev/null 2>&1; then
    MISSING=()
    for pkg in "${APT_PKGS[@]}"; do
        if ! dpkg -s "$pkg" >/dev/null 2>&1; then
            MISSING+=("$pkg")
        fi
    done
    if [ "${#MISSING[@]}" -gt 0 ]; then
        echo "==> Installing missing packages: ${MISSING[*]}"
        sudo apt-get update
        sudo apt-get install -y "${MISSING[@]}"
    fi
fi

echo "==> Configuring autostart on login..."
mkdir -p "${HOME}/.config/autostart"
cat > "${HOME}/.config/autostart/openclip.desktop" << EOF
[Desktop Entry]
Type=Application
Name=OpenClip Daemon
Comment=Secure clipboard history manager daemon
Exec=python3 ${REPO_DIR}/src/daemon.py
Icon=edit-paste
Terminal=false
NoDisplay=true
Categories=Utility;
X-GNOME-Autostart-enabled=true
EOF

if command -v gsettings >/dev/null 2>&1 && [ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ]; then
    echo "==> Registering Super+V shortcut..."
    SCHEMA="org.gnome.settings-daemon.plugins.media-keys"
    KEY="custom-keybindings"
    NEW_PATH="/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/openclip/"
    CUSTOM_SCHEMA="${SCHEMA}.custom-keybinding:${NEW_PATH}"

    EXISTING=$(gsettings get "$SCHEMA" "$KEY" 2>/dev/null || echo "@as []")
    NEW_LIST=$(python3 -c '
import ast, sys
raw, target = sys.argv[1].strip(), sys.argv[2]
items = [] if raw.startswith("@as") else list(ast.literal_eval(raw))
if target not in items:
    items.append(target)
print(repr(items))
' "$EXISTING" "$NEW_PATH")

    gsettings set "$CUSTOM_SCHEMA" name "OpenClip"
    gsettings set "$CUSTOM_SCHEMA" command "python3 ${REPO_DIR}/src/ui.py"
    gsettings set "$CUSTOM_SCHEMA" binding "<Super>v"
    gsettings set "$SCHEMA" "$KEY" "$NEW_LIST"
fi

echo "==> Starting OpenClip daemon..."
pkill -f "${REPO_DIR}/src/daemon.py" 2>/dev/null || true
nohup python3 "${REPO_DIR}/src/daemon.py" >/dev/null 2>&1 &

echo ""
echo "✅  OpenClip is installed and running!"
echo "    Press Super + V anytime to open your clipboard history."
