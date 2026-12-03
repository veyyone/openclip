# 📋 OpenClip

[![CI](https://github.com/veyyone/openclip/actions/workflows/ci.yml/badge.svg)](https://github.com/veyyone/openclip/actions/workflows/ci.yml)
[![Latest Release](https://img.shields.io/github/v/release/veyyone/openclip?color=89b4fa)](https://github.com/veyyone/openclip/releases/latest)
[![License: MIT](https://img.shields.io/github/license/veyyone/openclip?color=a6e3a1)](LICENSE)
[![Platform](https://img.shields.io/badge/Ubuntu-22.04%2B%20(X11%20%26%20Wayland)-E95420?logo=ubuntu&logoColor=white)](#-system-requirements)
[![Python](https://img.shields.io/badge/Python-3.10%2B-3776AB?logo=python&logoColor=white)](#-system-requirements)

**A secure, open-source, Windows-style (`Super + V`) clipboard manager for Ubuntu Linux.**

OpenClip records every piece of text and every screenshot you copy into **ephemeral RAM-backed session storage** (`tmpfs`, encrypted with Fernet AES for text) — kept while your laptop is awake or asleep, and **automatically wiped when you shut down or restart** — with single-click auto-paste.

---

## ⚡ Quick Workflow

1. Copy any text or screenshot as usual (`Ctrl + C` / PrintScreen).
2. Press **`Super + V`** anywhere — the dark clipboard popup appears in under 10 ms.
3. **Click any item** — OpenClip copies it, closes the popup, refocuses your previous app, and auto-pastes (`Ctrl + V`) right at your cursor.

## 📸 Screenshots

| Clipboard Popup (Text & Image Thumbnails) | Single-Click Auto-Paste in Action |
|---|---|
| ![OpenClip Popup](assets/openclip-popup.png) | ![OpenClip Auto-Paste](assets/openclip-autopaste.png) |

---

## ✨ Features

| Feature | Detail |
|---|---|
| **Windows-style popup** | Press `Super + V` to toggle the clipboard history panel instantly |
| **Text + Screenshot history** | Captures `text/plain` and `image/png` with live thumbnail previews |
| **Single-click auto-paste** | Copies the selected item, closes the popup, and pastes into your active window (`Ctrl + V`) |
| **AES encryption at rest** | Text clipboard history encrypted with Fernet (AES-128-CBC + HMAC-SHA256) |
| **GNOME Keyring integration** | Encryption key stored in the system keyring (never on disk in plaintext) |
| **Password-manager safe** | Skips KeePassXC and KDE Wallet clipboard entries |
| **Wayland & X11** | Works on both display servers |
| **100% offline** | Zero telemetry, zero network calls |
| **Zero disk clutter** | Stored in ephemeral `tmpfs` (`$XDG_RUNTIME_DIR/openclip`); stays across sleep, clears on shutdown/restart |

---

## 📦 How to Download & Install (For Users)

### Option 1: Install via `apt` (Recommended — Automatic Updates)

Run these **3 commands** once in your terminal to add the signed OpenClip APT repository and install OpenClip:

```bash
curl -fsSL https://veyyone.github.io/openclip/KEY.gpg | sudo gpg --dearmor -o /usr/share/keyrings/openclip.gpg
echo "deb [signed-by=/usr/share/keyrings/openclip.gpg] https://veyyone.github.io/openclip ./" | sudo tee /etc/apt/sources.list.d/openclip.list
sudo apt update && sudo apt install openclip
```

- **Start using immediately:** The installer registers **`Super + V`** and starts OpenClip in the background right away (and auto-starts on every login).
- **Update to future versions:**
  ```bash
  sudo apt update && sudo apt upgrade
  ```
- **Uninstall:**
  ```bash
  sudo apt remove openclip
  ```

---

### Option 2: Download & Install the `.deb` File Manually

1. Download the latest `.deb` from the **[Releases page](https://github.com/veyyone/openclip/releases/latest)** or via terminal:
   ```bash
   cd ~/Downloads
   wget https://github.com/veyyone/openclip/releases/latest/download/openclip_1.0.0_all.deb
   ```
2. *(Optional)* Verify the SHA-256 checksum:
   ```bash
   wget https://github.com/veyyone/openclip/releases/latest/download/SHA256SUMS.txt
   sha256sum -c SHA256SUMS.txt
   ```
3. Install it (make sure you run `apt install` inside the folder where the `.deb` was downloaded):
   ```bash
   sudo apt install ./openclip_1.0.0_all.deb
   ```

---

### Option 3: Install From Source (Developers)

```bash
git clone https://github.com/veyyone/openclip.git
cd openclip
./install.sh
```

`install.sh` installs required dependencies, configures login autostart, binds `Super + V`, and starts the background daemon immediately.

---

## 🔧 Usage

| Action | How |
|---|---|
| Open / close clipboard history | Press `Super + V` |
| Auto-paste an item at cursor | Click it |
| Scroll through history | Mouse wheel or touchpad |
| Close without pasting | Press `Escape` or click outside |

> **Tip:** If you are on a fresh desktop session and `Super + V` doesn't open immediately after your first install, log out and log back in once so GNOME picks up the shortcut and autostart entry.

---

## 🏗️ Architecture

```
$XDG_RUNTIME_DIR/openclip/   ← Ephemeral tmpfs (RAM-backed; wiped on shutdown/reboot)
├── history.enc              ← Fernet-encrypted JSON clipboard history
├── img_*.png                ← Clipboard PNG screenshots (chmod 600)
├── .boot_id                 ← Kernel boot ID marker
└── daemon.log               ← Background daemon log

/usr/lib/openclip/
├── daemon.py                ← Background clipboard monitor & IPC server
├── ui.py                    ← Tkinter popup UI
├── x11_helper.py            ← Native X11/Wayland focus & auto-paste helper
└── security.py              ← Encryption, permissions & key management
```

### Display-server detection

| Environment variable | Tool used |
|---|---|
| `WAYLAND_DISPLAY` set | `wl-paste` / `wl-copy` / `wtype` |
| (X11 fallback) | `xclip` / native `libX11` & `libXtst` |

---

## 🔐 Security

See [SECURITY.md](SECURITY.md) for the full security model.

**TL;DR:**
- Text history encrypted with **Fernet** (AES-128-CBC + HMAC-SHA256)
- Key stored in **GNOME Keyring** (falls back to a `chmod 600` key file)
- Runtime directory: `$XDG_RUNTIME_DIR/openclip/` (`tmpfs`, `700` permissions, files `600`) — preserved across sleep/wake and **automatically cleared on shutdown or restart**
- Password-manager content (`x-kde-passwordManagerHint`, `application/x-keepassxc-secret`) is **never recorded**

---

## 🛠️ Building the `.deb` package

```bash
./build_deb.sh
# → build/openclip_1.0.0_all.deb
```

Requires `dpkg-deb` (available on any Debian/Ubuntu system).

---

## 📋 System Requirements

- Ubuntu 22.04 LTS or later (or any Debian-based distro)
- Python 3.10+
- GNOME desktop (for `Super + V` shortcut auto-registration)
- Wayland or X11

---

## 📜 License

[MIT](LICENSE) © 2024-2026 veyyone / OpenClip Contributors
