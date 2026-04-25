#!/usr/bin/env bash
###############################################################################
# install_wazuh_agent.sh – Wazuh agent installation on the IDS VM
#
# Usage:
#   sudo bash install_wazuh_agent.sh <WAZUH_MANAGER_IP>
#
# This script:
#   1. Adds the Wazuh repository
#   2. Installs wazuh-agent
#   3. Registers the agent with the Wazuh manager
#   4. Copies the custom ossec.conf from this repo
#   5. Starts the agent
###############################################################################
set -euo pipefail

MANAGER_IP="${1:?Usage: $0 <WAZUH_MANAGER_IP>}"
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

RED='\033[0;31m'; GREEN='\033[0;32m'; NC='\033[0m'
info()  { echo -e "${GREEN}[INFO]${NC}  $*"; }
error() { echo -e "${RED}[ERROR]${NC} $*" >&2; exit 1; }

[[ $EUID -ne 0 ]] && error "Run as root: sudo bash $0 <WAZUH_MANAGER_IP>"

# ── Add Wazuh GPG key and repository ─────────────────────────────────────────
info "Adding Wazuh repository..."
curl -s https://packages.wazuh.com/key/GPG-KEY-WAZUH | gpg --dearmor \
    -o /usr/share/keyrings/wazuh.gpg

echo "deb [signed-by=/usr/share/keyrings/wazuh.gpg] \
https://packages.wazuh.com/4.x/apt/ stable main" \
    > /etc/apt/sources.list.d/wazuh.list

apt-get update -qq

# ── Install agent ─────────────────────────────────────────────────────────────
info "Installing wazuh-agent..."
WAZUH_MANAGER="$MANAGER_IP" apt-get install -y wazuh-agent

# ── Copy custom ossec.conf ────────────────────────────────────────────────────
info "Installing custom ossec.conf..."
cp "${REPO_DIR}/dashboard/wazuh/ossec.conf" /var/ossec/etc/ossec.conf
# Replace placeholder manager IP with the real one.
sed -i "s|192\.168\.1\.0/24|${MANAGER_IP}/32|g" /var/ossec/etc/ossec.conf

# ── Enable & start agent ──────────────────────────────────────────────────────
info "Starting Wazuh agent..."
systemctl daemon-reload
systemctl enable --now wazuh-agent

info "------------------------------------------------------------"
info "Wazuh agent installed and running."
info "Manager  : $MANAGER_IP"
info "Config   : /var/ossec/etc/ossec.conf"
info ""
info "To verify connection, run on the manager:"
info "  sudo /var/ossec/bin/manage_agents -l"
info "------------------------------------------------------------"
