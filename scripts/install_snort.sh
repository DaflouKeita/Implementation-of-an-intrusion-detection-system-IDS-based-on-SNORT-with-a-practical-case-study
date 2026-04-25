#!/usr/bin/env bash
###############################################################################
# install_snort.sh – SNORT 3 installation script for Ubuntu 22.04 / Debian 12
#
# Usage:
#   sudo bash install_snort.sh [HOME_NET_CIDR] [INTERFACE]
#   e.g.: sudo bash install_snort.sh 192.168.1.0/24 ens33
#
# What this script does:
#   1.  Installs build dependencies and runtime libraries
#   2.  Downloads and compiles libdaq 3.x (Data Acquisition library)
#   3.  Downloads and compiles Snort 3 from source
#   4.  Creates the /etc/snort directory structure
#   5.  Copies custom Lua configuration and rules from this repo
#   6.  Creates a systemd service unit (IDS mode by default)
#
# NOTE: Check https://github.com/snort3/snort3/releases for the latest
#       stable release tag and update SNORT_VERSION below if needed.
###############################################################################
set -euo pipefail

# ── Colour helpers ─────────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; NC='\033[0m'
info()  { echo -e "${GREEN}[INFO]${NC}  $*"; }
warn()  { echo -e "${YELLOW}[WARN]${NC}  $*"; }
error() { echo -e "${RED}[ERROR]${NC} $*" >&2; exit 1; }

# ── Root check ──────────────────────────────────────────────────────────────
[[ $EUID -ne 0 ]] && error "This script must be run as root (sudo)."

# ── Variables ───────────────────────────────────────────────────────────────
HOME_NET="${1:-192.168.1.0/24}"
# Latest stable Snort 3 – update if a newer release is available:
#   https://github.com/snort3/snort3/releases
SNORT_VERSION="3.3.4.0"
DAQ_VERSION="3.0.15"
IFACE="${2:-$(ip -o -4 route show to default 2>/dev/null | awk '{print $5}' | head -n1)}"
IFACE="${IFACE:-ens33}"
SNORT_DIR="/etc/snort"
LOG_DIR="/var/log/snort"
BUILD_DIR="/tmp/snort3_build"
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

info "Starting Snort ${SNORT_VERSION} installation..."
info "HOME_NET     : $HOME_NET"
info "Interface    : $IFACE"
info "Repo dir     : $REPO_DIR"

# ── 1. System update & build dependencies ───────────────────────────────────
info "Updating package lists and installing build dependencies..."
apt-get update -qq
apt-get install -y --no-install-recommends \
    build-essential cmake pkg-config \
    libpcap-dev libpcre3-dev libdumbnet-dev libdnet-dev \
    bison flex zlib1g-dev liblzma-dev \
    openssl libssl-dev \
    libhwloc-dev libluajit-5.1-dev \
    libunwind-dev uuid-dev libmnl-dev \
    libnetfilter-queue-dev \
    ethtool wget curl git net-tools iproute2

# ── 2. Build directory ───────────────────────────────────────────────────────
mkdir -p "$BUILD_DIR"
cd "$BUILD_DIR"

# ── 3. Download & build libdaq 3.x ──────────────────────────────────────────
info "Building libdaq ${DAQ_VERSION}..."
DAQ_TARBALL="libdaq-${DAQ_VERSION}.tar.gz"
if [[ ! -f "$DAQ_TARBALL" ]]; then
    wget -q "https://github.com/snort3/libdaq/releases/download/v${DAQ_VERSION}/${DAQ_TARBALL}"
fi
tar -xzf "$DAQ_TARBALL"
cd "libdaq-${DAQ_VERSION}"
./bootstrap
./configure --quiet
make -j"$(nproc)" --quiet
make install --quiet
ldconfig
cd "$BUILD_DIR"

# ── 4. Download & build Snort 3 ─────────────────────────────────────────────
info "Building Snort ${SNORT_VERSION} (this may take several minutes)..."
SNORT_TARBALL="snort3-${SNORT_VERSION}.tar.gz"
if [[ ! -f "$SNORT_TARBALL" ]]; then
    wget -q "https://github.com/snort3/snort3/releases/download/v${SNORT_VERSION}/${SNORT_TARBALL}"
fi
tar -xzf "$SNORT_TARBALL"
cd "snort3-${SNORT_VERSION}"
# Enable Lua, LuaJIT and NFQ modules for IPS support
./configure_cmake.sh \
    --prefix=/usr/local \
    --enable-tcmalloc=no
cd build
make -j"$(nproc)"
make install
ldconfig
# Convenience symlink
ln -sf /usr/local/bin/snort /usr/sbin/snort
cd "$BUILD_DIR"

# ── 5. Directory structure ───────────────────────────────────────────────────
info "Creating Snort directory structure..."
mkdir -p "${SNORT_DIR}/rules"
mkdir -p "${SNORT_DIR}/builtin_rules"
mkdir -p "${LOG_DIR}"

# ── 6. Copy configuration & rules from repo ─────────────────────────────────
info "Installing configuration files from repository..."

# Install snort.lua and replace HOME_NET placeholder.
sed "s|192\.168\.1\.0/24|${HOME_NET}|g" \
    "${REPO_DIR}/snort/snort.lua" > "${SNORT_DIR}/snort.lua"

# Install custom rules.
cp "${REPO_DIR}/snort/local.rules" "${SNORT_DIR}/rules/local.rules"

# Copy the default config templates supplied with Snort 3 (appid, etc.).
SNORT_SHARE="/usr/local/share/snort"
if [[ -d "$SNORT_SHARE" ]]; then
    for cfg in appid file_magic; do
        [[ -f "${SNORT_SHARE}/${cfg}.lua" ]] && \
            cp "${SNORT_SHARE}/${cfg}.lua" "${SNORT_DIR}/${cfg}.lua"
    done
fi

# Copy builtin rule files if present.
SNORT_RULES_SHARE="/usr/local/share/snort/rules"
if [[ -d "$SNORT_RULES_SHARE" ]]; then
    cp -r "${SNORT_RULES_SHARE}/." "${SNORT_DIR}/builtin_rules/"
fi

# ── 7. Dedicated snort user ──────────────────────────────────────────────────
if ! id snort &>/dev/null; then
    info "Creating 'snort' system user..."
    useradd -r -s /sbin/nologin -M -d "$SNORT_DIR" snort
fi
chown -R snort:snort "$LOG_DIR"
chmod -R 5775 "$LOG_DIR"

# ── 8. Disable LRO/GRO on capture interface ─────────────────────────────────
info "Disabling LRO/GRO on ${IFACE} to prevent missed packets..."
ethtool -K "$IFACE" lro off gro off 2>/dev/null || \
    warn "Could not disable LRO/GRO on ${IFACE} (may not be supported – continue)."

# ── 9. Systemd service (IDS / tap mode) ─────────────────────────────────────
info "Installing systemd service (IDS tap mode)..."
cat > /etc/systemd/system/snort.service <<SERVICE
[Unit]
Description=Snort 3 Network Intrusion Detection System
After=network.target
Wants=network.target

[Service]
Type=simple
User=root
# IDS mode: listen on capture interface in tap (passive) mode.
# To switch to IPS inline mode, change --daq-mode to 'inline' and
# set the interface pair with -i <iface1:iface2>.
ExecStart=/usr/sbin/snort \\
    -c ${SNORT_DIR}/snort.lua \\
    --plugin-path /usr/local/lib/snort \\
    -i ${IFACE} \\
    --daq afpacket \\
    --daq-mode passive \\
    -l ${LOG_DIR} \\
    --warn-all
ExecReload=/bin/kill -HUP \$MAINPID
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
SERVICE
systemctl daemon-reload
systemctl enable snort.service

# ── 10. Validate configuration ───────────────────────────────────────────────
info "Validating Snort configuration..."
if snort -c "${SNORT_DIR}/snort.lua" --plugin-path /usr/local/lib/snort --warn-all 2>&1 | \
        grep -q "Snort successfully validated"; then
    info "Configuration test PASSED."
else
    warn "Configuration test produced warnings – review ${SNORT_DIR}/snort.lua."
fi

# ── 11. Summary ─────────────────────────────────────────────────────────────
info "============================================================"
info "Snort ${SNORT_VERSION} installation complete!"
info ""
info "  Config   : ${SNORT_DIR}/snort.lua"
info "  Rules    : ${SNORT_DIR}/rules/local.rules"
info "  Logs     : ${LOG_DIR}/"
info ""
info "Start Snort (IDS mode):  sudo systemctl start snort"
info "Watch alerts live     :  sudo tail -f ${LOG_DIR}/alert_fast.txt"
info ""
info "To verify:  snort --version"
info "============================================================"
