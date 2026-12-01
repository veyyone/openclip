#!/usr/bin/env bash
# scripts/build_apt_repo.sh
# Build and GPG-sign a flat APT repository directory for GitHub Pages.
# Usage: ./scripts/build_apt_repo.sh <path-to-deb> <apt-repo-output-dir>
set -euo pipefail

if [ "$#" -ne 2 ]; then
    echo "Usage: $0 <path-to-deb> <apt-repo-output-dir>" >&2
    exit 1
fi

DEB_FILE="$(realpath "$1")"
REPO_DIR="$(mkdir -p "$2" && realpath "$2")"

if [ ! -f "$DEB_FILE" ]; then
    echo "Error: .deb file not found: $DEB_FILE" >&2
    exit 1
fi

if [ -z "${GPG_PRIVATE_KEY:-}" ]; then
    echo "Error: GPG_PRIVATE_KEY environment variable is not set." >&2
    exit 1
fi

GNUPGHOME="$(mktemp -d)"
chmod 700 "$GNUPGHOME"
export GNUPGHOME
trap 'rm -rf "$GNUPGHOME"' EXIT

printf '%s' "$GPG_PRIVATE_KEY" | gpg --batch --import
KEY_ID="$(gpg --batch --list-secret-keys --with-colons | awk -F: '/^fpr:/ {print $10; exit}')"

if [ -z "$KEY_ID" ]; then
    echo "Error: Failed to locate imported GPG secret key fingerprint." >&2
    exit 1
fi

PASS_FILE="${GNUPGHOME}/pass"
printf '%s' "${GPG_PASSPHRASE:-}" > "$PASS_FILE"
chmod 600 "$PASS_FILE"

mkdir -p "${REPO_DIR}/pool"
cp -f "$DEB_FILE" "${REPO_DIR}/pool/"

(
    cd "$REPO_DIR"
    dpkg-scanpackages --multiversion pool /dev/null > Packages
    gzip -k -f Packages

    apt-ftparchive \
        -o APT::FTPArchive::Release::Origin="OpenClip" \
        -o APT::FTPArchive::Release::Label="OpenClip APT Repository" \
        -o APT::FTPArchive::Release::Suite="stable" \
        -o APT::FTPArchive::Release::Codename="stable" \
        -o APT::FTPArchive::Release::Architectures="all" \
        -o APT::FTPArchive::Release::Components="main" \
        -o APT::FTPArchive::Release::Description="OpenClip APT Repository for Ubuntu and Debian" \
        release . > Release
)

gpg --batch --yes --pinentry-mode loopback --passphrase-file "$PASS_FILE" \
    -u "$KEY_ID" -abs -o "${REPO_DIR}/Release.gpg" "${REPO_DIR}/Release"

gpg --batch --yes --pinentry-mode loopback --passphrase-file "$PASS_FILE" \
    -u "$KEY_ID" --clearsign -o "${REPO_DIR}/InRelease" "${REPO_DIR}/Release"

gpg --batch --yes --armor --export "$KEY_ID" > "${REPO_DIR}/KEY.gpg"
touch "${REPO_DIR}/.nojekyll"

cat > "${REPO_DIR}/index.html" << 'HTML'
<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <title>OpenClip APT Repository</title>
  <style>
    body { font-family: system-ui, sans-serif; max-width: 760px; margin: 3rem auto; padding: 0 1rem; background: #181825; color: #cdd6f4; }
    h1 { color: #89b4fa; }
    pre { background: #11111b; padding: 1rem; border-radius: 8px; overflow-x: auto; border: 1px solid #313244; }
    a { color: #89b4fa; }
  </style>
</head>
<body>
  <h1>OpenClip APT Repository</h1>
  <p>Install <strong>OpenClip</strong> on Ubuntu / Debian with automatic <code>apt</code> updates:</p>
  <pre><code>curl -fsSL https://veyyone.github.io/openclip/KEY.gpg | sudo gpg --dearmor -o /usr/share/keyrings/openclip.gpg
echo "deb [signed-by=/usr/share/keyrings/openclip.gpg] https://veyyone.github.io/openclip ./" | sudo tee /etc/apt/sources.list.d/openclip.list
sudo apt update &amp;&amp; sudo apt install openclip</code></pre>
  <p>Source &amp; releases: <a href="https://github.com/veyyone/openclip">github.com/veyyone/openclip</a></p>
</body>
</html>
HTML

echo "APT repository generated and signed in: ${REPO_DIR}"
