#!/usr/bin/env bash
###############################################################################
# install_snort.sh – SNORT 2.9.x installation script for Ubuntu/Debian
#
# Usage:
#   sudo bash install_snort.sh [HOME_NET_CIDR]
#   e.g.: sudo bash install_snort.sh 192.168.1.0/24
#
# What this script does:
#   1. Installs build dependencies and runtime libraries
#   2. Downloads and compiles DAQ (Data Acquisition library)
#   3. Downloads and compiles SNORT
#   4. Creates the /etc/snort directory structure
#   5. Copies custom configuration and rules from this repo
#   6. Creates a systemd service unit for SNORT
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
SNORT_VERSION="2.9.20"
DAQ_VERSION="2.0.7"
IFACE="${2:-$(ip -o -4 route show to default 2>/dev/null | awk '{print $5}' | head -n1)}"
IFACE="${IFACE:-eth0}"   # fall back to eth0 if detection fails
SNORT_DIR="/etc/snort"
LOG_DIR="/var/log/snort"
BUILD_DIR="/tmp/snort_build"
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

info "Starting SNORT $SNORT_VERSION installation..."
info "HOME_NET     : $HOME_NET"
info "Interface    : $IFACE"
info "Repo dir     : $REPO_DIR"

# ── 1. System update & dependencies ─────────────────────────────────────────
info "Installing build dependencies..."
apt-get update -qq
apt-get install -y --no-install-recommends \
    build-essential libpcap-dev libpcre3-dev libdumbnet-dev \
    bison flex zlib1g-dev liblzma-dev openssl libssl-dev \
    libnghttp2-dev libluajit-5.1-dev pkg-config \
    wget curl git net-tools iproute2 ethtool \
    libdnet-dev autoconf libtool

# ── 2. Build directory ───────────────────────────────────────────────────────
mkdir -p "$BUILD_DIR"
cd "$BUILD_DIR"

# ── 3. Download & build DAQ ──────────────────────────────────────────────────
info "Building DAQ $DAQ_VERSION..."
if [[ ! -f "daq-${DAQ_VERSION}.tar.gz" ]]; then
    wget -q "https://www.snort.org/downloads/snort/daq-${DAQ_VERSION}.tar.gz"
fi
tar -xzf "daq-${DAQ_VERSION}.tar.gz"
cd "daq-${DAQ_VERSION}"
./configure --quiet
make -j"$(nproc)" --quiet
make install --quiet
ldconfig
cd "$BUILD_DIR"

# ── 4. Download & build SNORT ────────────────────────────────────────────────
info "Building SNORT $SNORT_VERSION..."
if [[ ! -f "snort-${SNORT_VERSION}.tar.gz" ]]; then
    wget -q "https://www.snort.org/downloads/snort/snort-${SNORT_VERSION}.tar.gz"
fi
tar -xzf "snort-${SNORT_VERSION}.tar.gz"
cd "snort-${SNORT_VERSION}"
./configure --quiet --enable-sourcefire
make -j"$(nproc)" --quiet
make install --quiet
ldconfig
ln -sf /usr/local/bin/snort /usr/sbin/snort
cd "$BUILD_DIR"

# ── 5. Directory structure ───────────────────────────────────────────────────
info "Creating SNORT directory structure..."
mkdir -p "$SNORT_DIR"/{rules,preproc_rules,so_rules,lib/snort_dynamicrules}
mkdir -p "$LOG_DIR"

# ── 6. Copy configuration files ─────────────────────────────────────────────
info "Copying configuration files from repo..."

# Copy snort.conf and replace HOME_NET placeholder.
sed "s|192\.168\.1\.0/24|${HOME_NET}|g" \
    "${REPO_DIR}/snort/snort.conf" > "${SNORT_DIR}/snort.conf"

# Copy local rules.
cp "${REPO_DIR}/snort/local.rules" "${SNORT_DIR}/rules/local.rules"

# Create empty rule files to avoid include errors.
for f in preprocessor decoder sensitive-data; do
    touch "${SNORT_DIR}/preproc_rules/${f}.rules"
done

# Download the default classification and reference files if missing.
SNORT_SRC="${BUILD_DIR}/snort-${SNORT_VERSION}/etc"
for f in classification.config reference.config unicode.map threshold.conf; do
    [[ -f "${SNORT_SRC}/${f}" ]] && cp "${SNORT_SRC}/${f}" "${SNORT_DIR}/${f}"
done

# ── 7. Dedicated SNORT user ──────────────────────────────────────────────────
if ! id snort &>/dev/null; then
    info "Creating 'snort' system user..."
    useradd -r -s /sbin/nologin -M -d "$SNORT_DIR" snort
fi
chown -R snort:snort "$LOG_DIR"
chmod -R 5775 "$LOG_DIR"

# ── 8. Disable LRO & GRO on the capture interface ───────────────────────────
info "Disabling LRO/GRO on $IFACE to prevent missed packets..."
ethtool -K "$IFACE" lro off gro off 2>/dev/null || warn "Could not disable LRO/GRO on $IFACE (may not be supported)."

# ── 9. Systemd service ───────────────────────────────────────────────────────
info "Installing systemd service..."
cat > /etc/systemd/system/snort.service <<EOF
[Unit]
Description=SNORT Network Intrusion Detection System
After=network.target
Wants=network.target

[Service]
Type=simple
User=root
ExecStartPre=/usr/sbin/snort -T -c ${SNORT_DIR}/snort.conf -i ${IFACE} -Q
ExecStart=/usr/sbin/snort -c ${SNORT_DIR}/snort.conf -i ${IFACE} -Q \\
          -l ${LOG_DIR} -u snort -g snort -A fast \\
          --daq afpacket --daq-mode inline
ExecReload=/bin/kill -HUP \$MAINPID
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable snort.service

# ── 10. Validate configuration ───────────────────────────────────────────────
info "Validating SNORT configuration..."
snort -T -c "${SNORT_DIR}/snort.conf" -i "$IFACE" -Q && \
    info "Configuration test PASSED." || \
    warn "Configuration test FAILED. Check ${SNORT_DIR}/snort.conf."

info "------------------------------------------------------------"
info "Installation complete!"
info "  Config : ${SNORT_DIR}/snort.conf"
info "  Rules  : ${SNORT_DIR}/rules/local.rules"
info "  Logs   : ${LOG_DIR}/"
info ""
info "Start SNORT with:  sudo systemctl start snort"
info "View alerts with:  sudo tail -f ${LOG_DIR}/alert"
info "------------------------------------------------------------"
