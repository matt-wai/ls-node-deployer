#!/bin/bash
set -euo pipefail

# 🐳 frps installer - auto-detect arch, download pinned frp release (verified SHA-256), servicize

FRPS_PORT="${FRPS_PORT:-6819}"
FRP_VERSION="${FRP_VERSION:-0.72.0}"
FRP_VERSION="${FRP_VERSION#v}"
FRP_SHA256_AMD64="daf719b32ca2778770bb92955e231a07414d754378b9af328aa2642862479804"
FRP_SHA256_ARM64="02180b857480302fd934e9ddbd50fe2f73229f99062f88756abc6de9df5e95cf"
INSTALL_DIR="/opt/frps"
CONFIG_FILE="/etc/frps/frps.toml"

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

log() { echo -e "${GREEN}[frps]${NC} $1"; }
warn() { echo -e "${YELLOW}[frps]${NC} $1"; }
err() { echo -e "${RED}[frps]${NC} $1" >&2; }

# Check for token
if [ -z "${FRPS_TOKEN:-}" ]; then
    read -r -p "Enter frps token: " FRPS_TOKEN
    if [ -z "$FRPS_TOKEN" ]; then
        err "Token is required!"
        exit 1
    fi
fi

# Detect architecture
detect_arch() {
    local arch
    arch=$(uname -m)
    case $arch in
        x86_64|amd64) echo "amd64" ;;
        aarch64|arm64) echo "arm64" ;;
        armv7l|armhf) echo "arm" ;;
        i386|i686) echo "386" ;;
        *) err "Unsupported architecture: $arch"; exit 1 ;;
    esac
}

ARCH=$(detect_arch)
log "Detected architecture: $ARCH"

# Resolve expected archive SHA-256 (fail closed on unknown version/arch unless FRP_SHA256 is explicitly provided)
if [ -n "${FRP_SHA256:-}" ]; then
    EXPECTED_SHA256="$FRP_SHA256"
elif [ "$FRP_VERSION" = "0.72.0" ]; then
    case "$ARCH" in
        amd64) EXPECTED_SHA256="$FRP_SHA256_AMD64" ;;
        arm64) EXPECTED_SHA256="$FRP_SHA256_ARM64" ;;
        *)
            err "No pinned SHA-256 for frp v${FRP_VERSION} on architecture '$ARCH'; set FRP_SHA256 explicitly."
            exit 1
            ;;
    esac
else
    err "FRP_SHA256 is required when overriding FRP_VERSION (pinned default is 0.72.0)."
    exit 1
fi

VERSION="v${FRP_VERSION}"
log "Using pinned frp version: $VERSION"

# Download & verify SHA-256
DOWNLOAD_URL="https://github.com/fatedier/frp/releases/download/${VERSION}/frp_${FRP_VERSION}_linux_${ARCH}.tar.gz"
log "Downloading from: $DOWNLOAD_URL"

TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT
cd "$TMP_DIR"
curl -fsSL "$DOWNLOAD_URL" -o frp.tar.gz
log "Verifying SHA-256 checksum..."
echo "${EXPECTED_SHA256}  frp.tar.gz" | sha256sum -c -
tar -xzf frp.tar.gz

# Install
log "Installing frps..."
sudo mkdir -p "$INSTALL_DIR" /etc/frps
sudo cp "frp_${FRP_VERSION}_linux_${ARCH}/frps" "$INSTALL_DIR/"
sudo chmod +x "$INSTALL_DIR/frps"

# Create config
log "Creating config at $CONFIG_FILE..."
sudo tee "$CONFIG_FILE" > /dev/null <<EOF
bindPort = $FRPS_PORT
auth.method = "token"
auth.token = "$FRPS_TOKEN"

# Dashboard (optional, uncomment to enable)
# webServer.addr = "0.0.0.0"
# webServer.port = 7500
# webServer.user = "admin"
# webServer.password = "admin"

log.to = "/var/log/frps.log"
log.level = "info"
EOF

# Create systemd service
log "Creating systemd service..."
sudo tee /etc/systemd/system/frps.service > /dev/null <<EOF
[Unit]
Description=frps server
After=network.target

[Service]
Type=simple
ExecStart=$INSTALL_DIR/frps -c $CONFIG_FILE
Restart=on-failure
RestartSec=5s
LimitNOFILE=1048576

[Install]
WantedBy=multi-user.target
EOF

# Enable and start
sudo systemctl daemon-reload
sudo systemctl enable frps
sudo systemctl start frps

# Cleanup
rm -rf "$TMP_DIR"

log "✅ frps installed and running on port $FRPS_PORT"
log "Check status: sudo systemctl status frps"

