#!/usr/bin/env bash
###############################################################################
# setup_dvwa.sh – Automated DVWA (Damn Vulnerable Web Application) setup
#
# Run this on the TARGET VM (Ubuntu/Debian).
# DVWA is the vulnerable web application used as the attack target.
#
# Usage:
#   sudo bash setup_dvwa.sh
###############################################################################
set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; NC='\033[0m'
info()  { echo -e "${GREEN}[INFO]${NC}  $*"; }
warn()  { echo -e "${YELLOW}[WARN]${NC}  $*"; }
error() { echo -e "${RED}[ERROR]${NC} $*" >&2; exit 1; }

[[ $EUID -ne 0 ]] && error "Run as root: sudo bash $0"

DB_PASS="${1:-dvwapassword}"
WEB_ROOT="/var/www/html"
DVWA_DIR="${WEB_ROOT}/dvwa"

# ── 1. Install LAMP stack ────────────────────────────────────────────────────
info "Installing Apache, PHP, and MariaDB..."
apt-get update -qq
apt-get install -y --no-install-recommends \
    apache2 php php-mysqli php-gd php-xml \
    mariadb-server mariadb-client git

# ── 2. Start services ────────────────────────────────────────────────────────
info "Starting web and database services..."
systemctl enable --now apache2 mariadb

# ── 3. Configure MariaDB ─────────────────────────────────────────────────────
info "Configuring MariaDB for DVWA..."
mysql -uroot <<SQL
CREATE DATABASE IF NOT EXISTS dvwa;
CREATE USER IF NOT EXISTS 'dvwa'@'localhost' IDENTIFIED BY '${DB_PASS}';
GRANT ALL PRIVILEGES ON dvwa.* TO 'dvwa'@'localhost';
FLUSH PRIVILEGES;
SQL

# ── 4. Clone DVWA ────────────────────────────────────────────────────────────
info "Cloning DVWA into ${DVWA_DIR}..."
if [[ -d "$DVWA_DIR" ]]; then
    warn "DVWA directory already exists – pulling latest changes."
    git -C "$DVWA_DIR" pull --quiet
else
    git clone --quiet https://github.com/digininja/DVWA.git "$DVWA_DIR"
fi

# ── 5. Configure DVWA ────────────────────────────────────────────────────────
info "Writing DVWA config.inc.php..."
cp "${DVWA_DIR}/config/config.inc.php.dist" "${DVWA_DIR}/config/config.inc.php"
# Replace the db_password value using a Python one-liner to avoid fragile sed escaping.
python3 - "${DVWA_DIR}/config/config.inc.php" "$DB_PASS" <<'PYEOF'
import sys, re
cfg_file, new_pass = sys.argv[1], sys.argv[2]
with open(cfg_file) as f:
    content = f.read()
content = re.sub(
    r"(\$_DVWA\[\s*'db_password'\s*\]\s*=\s*')[^']*(')",
    r"\g<1>" + new_pass + r"\g<2>",
    content
)
with open(cfg_file, 'w') as f:
    f.write(content)
PYEOF

# ── 6. Permissions ───────────────────────────────────────────────────────────
chown -R www-data:www-data "$DVWA_DIR"
chmod -R 755 "$DVWA_DIR"
chmod 777 "${DVWA_DIR}/hackable/uploads"
chmod 777 "${DVWA_DIR}/config"

# ── 7. PHP config – allow remote file inclusion for tests ────────────────────
PHP_INI=$(php --ini | grep "Loaded Configuration" | awk '{print $NF}')
if [[ -f "$PHP_INI" ]]; then
    sed -i 's/allow_url_fopen = Off/allow_url_fopen = On/' "$PHP_INI"
    sed -i 's/allow_url_include = Off/allow_url_include = On/' "$PHP_INI"
    systemctl restart apache2
fi

info "------------------------------------------------------------"
info "DVWA setup complete!"
info "  URL      : http://$(hostname -I | awk '{print $1}')/dvwa"
info "  DB user  : dvwa"
info "  DB pass  : ${DB_PASS}"
info ""
info "Login to DVWA at the URL above with admin / password,"
info "then click 'Create / Reset Database' to finish setup."
info "Set the Security Level to 'Low' for testing."
info "------------------------------------------------------------"
