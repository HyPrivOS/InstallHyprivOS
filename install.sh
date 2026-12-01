#!/usr/bin/env bash
# ==============================================================================
# Hypriv OS — 1-Line Universal Installer & Deployment Engine
# Usage:
#   curl -sL https://raw.githubusercontent.com/HyPrivOS/InstallHyprivOS/main/install.sh | sudo bash
# ==============================================================================

set -euo pipefail

COLOR_RESET="\033[0m"
COLOR_CYAN="\033[1;36m"
COLOR_GREEN="\033[1;32m"
COLOR_YELLOW="\033[1;33m"
COLOR_RED="\033[1;31m"

echo -e "${COLOR_CYAN}"
cat << "EOF"
  ██╗  ██╗██╗   ██╗██████╗ ██████╗ ██╗██╗   ██╗
  ██║  ██║╚██╗ ██╔╝██╔══██╗██╔══██╗██║██║   ██║
  ███████║ ╚████╔╝ ██████╔╝██████╔╝██║██║   ██║
  ██╔══██║  ╚██╔╝  ██╔═══╝ ██╔══██╗██║╚██╗ ██╔╝
  ██║  ██║   ██║   ██║     ██║  ██║██║ ╚████╔╝ 
  ╚═╝  ╚═╝   ╚═╝   ╚═╝     ╚═╝  ╚═╝╚═╝  ╚═══╝  OS
      Universal Linux Server Management Platform
EOF
echo -e "${COLOR_RESET}"

INSTALL_DIR="/opt/hypriv-os"
SERVICE_NAME="hypriv-os"
REPO_RAW="https://raw.githubusercontent.com/HyPrivOS/InstallHyprivOS/main"
GITHUB_RELEASE_API="https://api.github.com/repos/HyPrivOS/InstallHyprivOS/releases/latest"
DEFAULT_PORT=3456
DEFAULT_USER="admin"
DEFAULT_PASS="admin123"

# 1. Verify root permissions
if [ "$EUID" -ne 0 ]; then
  echo -e "${COLOR_RED}Error: Please run as root or with sudo:${COLOR_RESET}"
  echo "  curl -sL ${REPO_RAW}/install.sh | sudo bash"
  exit 1
fi

# 2. Verify OS & System Architecture
echo -e "${COLOR_GREEN}==> Step 1: Verifying OS, architecture & installing dependencies...${COLOR_RESET}"
if ! command -v apt-get >/dev/null 2>&1 || ! command -v systemctl >/dev/null 2>&1; then
  echo -e "${COLOR_RED}Error: Hypriv OS requires Ubuntu or Debian with systemd and apt-get.${COLOR_RESET}"
  exit 1
fi

ARCH=$(uname -m)
case "$ARCH" in
  x86_64|amd64)
    echo -e "  ✔ Detected architecture: ${ARCH}"
    ;;
  *)
    echo -e "${COLOR_RED}Error: Unsupported architecture '${ARCH}'. Currently Hypriv OS supports AMD64 (x86_64).${COLOR_RESET}"
    exit 1
    ;;
esac

# Check if an interactive TTY is available (works even via curl | sudo bash)
HAS_TTY=0
if (exec 3</dev/tty) 2>/dev/null; then
  HAS_TTY=1
  exec 3<&-
fi

# 3. Interactive Configuration Prompts
CHOSEN_PORT="${HYPRIV_PORT:-}"
ADMIN_USER="${HYPRIV_ADMIN_USER:-}"
ADMIN_PASS="${HYPRIV_ADMIN_PASS:-}"

if [ -z "$CHOSEN_PORT" ] && [ "$HAS_TTY" -eq 1 ]; then
  echo ""
  echo -e "${COLOR_CYAN}==> Configuration Setup (Press Enter to keep defaults)${COLOR_RESET}"
  while true; do
    read -rp "  Web Dashboard Port [${DEFAULT_PORT}]: " INPUT_PORT </dev/tty || INPUT_PORT=""
    INPUT_PORT="${INPUT_PORT:-$DEFAULT_PORT}"
    if [[ "$INPUT_PORT" =~ ^[0-9]+$ ]] && [ "$INPUT_PORT" -ge 1 ] && [ "$INPUT_PORT" -le 65535 ]; then
      CHOSEN_PORT="$INPUT_PORT"
      break
    else
      echo -e "${COLOR_RED}  Invalid port number. Please enter a port between 1 and 65535.${COLOR_RESET}"
    fi
  done
else
  CHOSEN_PORT="${CHOSEN_PORT:-$DEFAULT_PORT}"
fi

IS_UPGRADE=0
if [ -f "${INSTALL_DIR}/data/users.json" ]; then
  IS_UPGRADE=1
fi

if [ -z "$ADMIN_USER" ] && [ "$HAS_TTY" -eq 1 ]; then
  read -rp "  Admin Username [${DEFAULT_USER}]: " INPUT_USER </dev/tty || INPUT_USER=""
  ADMIN_USER="${INPUT_USER:-$DEFAULT_USER}"
else
  ADMIN_USER="${ADMIN_USER:-$DEFAULT_USER}"
fi

PASSWORD_PROVIDED=0
if [ -n "$ADMIN_PASS" ]; then
  PASSWORD_PROVIDED=1
elif [ "$HAS_TTY" -eq 1 ]; then
  if [ "$IS_UPGRADE" -eq 1 ]; then
    read -rsp "  Admin Password (leave empty to keep existing): " INPUT_PASS </dev/tty || INPUT_PASS=""
    echo ""
    if [ -n "$INPUT_PASS" ]; then
      ADMIN_PASS="$INPUT_PASS"
      PASSWORD_PROVIDED=1
    fi
  else
    read -rsp "  Admin Password [default: ${DEFAULT_PASS}]: " INPUT_PASS </dev/tty || INPUT_PASS=""
    echo ""
    ADMIN_PASS="${INPUT_PASS:-$DEFAULT_PASS}"
    PASSWORD_PROVIDED=1
  fi
else
  if [ "$IS_UPGRADE" -eq 0 ]; then
    ADMIN_PASS="${DEFAULT_PASS}"
    PASSWORD_PROVIDED=1
  fi
fi

echo ""
echo -e "${COLOR_GREEN}==> Step 2: Installing system packages...${COLOR_RESET}"
apt-get update -y
DEBIAN_FRONTEND=noninteractive apt-get install -y \
  curl \
  wget \
  tar \
  gzip \
  unzip \
  zip \
  ufw \
  nginx \
  certbot \
  python3-certbot-nginx \
  iproute2 \
  net-tools \
  openssl \
  ca-certificates

# Ensure Node.js and PM2 are available for app hosting
if ! command -v node >/dev/null 2>&1; then
  echo -e "${COLOR_YELLOW}==> Installing Node.js 20 LTS runtime...${COLOR_RESET}"
  curl -fsSL https://deb.nodesource.com/setup_20.x | bash -
  apt-get install -y nodejs
fi

if ! command -v pm2 >/dev/null 2>&1; then
  echo -e "${COLOR_YELLOW}==> Setting up PM2 process manager...${COLOR_RESET}"
  npm install -g pm2
  ln -sf "$(which pm2)" /usr/bin/pm2 || true
fi

echo -e "${COLOR_GREEN}==> Step 3: Deploying Hypriv OS binary to ${INSTALL_DIR}...${COLOR_RESET}"
mkdir -p "${INSTALL_DIR}/data/nginx" "${INSTALL_DIR}/data/users" "${INSTALL_DIR}/data/backups"
mkdir -p /var/www

# Remove any legacy raw public folder so no frontend files remain exposed on disk
rm -rf "${INSTALL_DIR}/public"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd || echo "")"
TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT

if [ -n "$SCRIPT_DIR" ] && [ -f "${SCRIPT_DIR}/hypriv-os" ]; then
  echo -e "${COLOR_CYAN}==> Installing from local binary...${COLOR_RESET}"
  cp -f "${SCRIPT_DIR}/hypriv-os" "${INSTALL_DIR}/hypriv-os"
elif [ -n "$SCRIPT_DIR" ] && [ -f "${SCRIPT_DIR}/hypriv-os-linux-x86_64.tar.gz" ]; then
  echo -e "${COLOR_CYAN}==> Extracting local release archive...${COLOR_RESET}"
  tar -xzf "${SCRIPT_DIR}/hypriv-os-linux-x86_64.tar.gz" -C "${TMP_DIR}"
  cp -f "${TMP_DIR}/hypriv-os" "${INSTALL_DIR}/hypriv-os"
else
  echo -e "${COLOR_CYAN}==> Downloading latest Hypriv OS build from GitHub...${COLOR_RESET}"
  TAR_URL=""
  RELEASE_TAR=$(curl -sL "${GITHUB_RELEASE_API}" 2>/dev/null | grep -o 'https://[^"]*hypriv-os-linux-x86_64\.tar\.gz' | head -n 1 || true)
  if [ -n "$RELEASE_TAR" ]; then
    TAR_URL="$RELEASE_TAR"
  else
    TAR_URL="${REPO_RAW}/hypriv-os-linux-x86_64.tar.gz"
  fi

  if ! curl -fSL --retry 3 -o "${TMP_DIR}/hypriv-os.tar.gz" "$TAR_URL"; then
    # Fallback directly to raw main branch tarball if release URL failed
    curl -fSL --retry 3 -o "${TMP_DIR}/hypriv-os.tar.gz" "${REPO_RAW}/hypriv-os-linux-x86_64.tar.gz"
  fi

  tar -xzf "${TMP_DIR}/hypriv-os.tar.gz" -C "${TMP_DIR}"
  BIN_FOUND=$(find "${TMP_DIR}" -maxdepth 2 -type f -name "hypriv-os" | head -n 1)
  if [ -z "$BIN_FOUND" ]; then
    echo -e "${COLOR_RED}Error: Failed to locate hypriv-os binary inside release package.${COLOR_RESET}"
    exit 1
  fi
  cp -f "$BIN_FOUND" "${INSTALL_DIR}/hypriv-os"
fi

chmod 755 "${INSTALL_DIR}/hypriv-os"
chmod 755 "${INSTALL_DIR}"
chmod -R 700 "${INSTALL_DIR}/data"
chmod 755 /var/www

# Generate or preserve .env with secure JWT_SECRET
if [ ! -f "${INSTALL_DIR}/.env" ]; then
  JWT_SECRET=$(openssl rand -hex 32)
  cat << EOF > "${INSTALL_DIR}/.env"
PORT=${CHOSEN_PORT}
NODE_ENV=production
JWT_SECRET=${JWT_SECRET}
EOF
  chmod 600 "${INSTALL_DIR}/.env"
else
  if grep -q '^PORT=' "${INSTALL_DIR}/.env"; then
    sed -i "s/^PORT=.*/PORT=${CHOSEN_PORT}/" "${INSTALL_DIR}/.env"
  else
    echo "PORT=${CHOSEN_PORT}" >> "${INSTALL_DIR}/.env"
  fi
fi

# Configure Admin Credentials using binary CLI
if [ "$PASSWORD_PROVIDED" -eq 1 ]; then
  echo -e "${COLOR_GREEN}==> Step 4: Configuring Admin credentials (${ADMIN_USER})...${COLOR_RESET}"
  (cd "${INSTALL_DIR}" && "${INSTALL_DIR}/hypriv-os" set-admin "${ADMIN_USER}" "${ADMIN_PASS}")
else
  echo -e "${COLOR_GREEN}==> Step 4: Preserving existing user credentials...${COLOR_RESET}"
fi

# Install dedicated hypriv CLI tool (/usr/local/bin/hypriv)
cat << 'EOF' > /usr/local/bin/hypriv
#!/usr/bin/env bash
set -euo pipefail

INSTALL_DIR="/opt/hypriv-os"
SERVICE_NAME="hypriv-os"
CMD="${1:-help}"

case "$CMD" in
  status)
    systemctl status "${SERVICE_NAME}"
    ;;
  start)
    systemctl start "${SERVICE_NAME}"
    echo "Hypriv OS started."
    ;;
  stop)
    systemctl stop "${SERVICE_NAME}"
    echo "Hypriv OS stopped."
    ;;
  restart)
    systemctl restart "${SERVICE_NAME}"
    echo "Hypriv OS restarted."
    ;;
  logs)
    journalctl -u "${SERVICE_NAME}" -f
    ;;
  version|-v|--version)
    "${INSTALL_DIR}/hypriv-os" --version
    ;;
  reset-password)
    if [ "$EUID" -ne 0 ]; then
      echo "Please run with sudo: sudo hypriv reset-password"
      exit 1
    fi
    TARGET_USER="${2:-}"
    read -rsp "Enter New Admin Password: " NEW_PASS </dev/tty
    echo ""
    if [ -z "$NEW_PASS" ]; then
      echo "Error: Password cannot be empty."
      exit 1
    fi
    read -rsp "Confirm New Password: " CONFIRM_PASS </dev/tty
    echo ""
    if [ "$NEW_PASS" != "$CONFIRM_PASS" ]; then
      echo "Error: Passwords do not match."
      exit 1
    fi
    cd "${INSTALL_DIR}"
    if [ -n "$TARGET_USER" ]; then
      "${INSTALL_DIR}/hypriv-os" reset-password "$NEW_PASS" "$TARGET_USER"
    else
      "${INSTALL_DIR}/hypriv-os" reset-password "$NEW_PASS"
    fi
    systemctl restart "${SERVICE_NAME}"
    echo "Service restarted with updated credentials."
    ;;
  *)
    echo "Hypriv OS CLI Tool"
    echo "Usage: sudo hypriv <command>"
    echo ""
    echo "Commands:"
    echo "  status          - Check systemd service status"
    echo "  start           - Start Hypriv OS service"
    echo "  stop            - Stop Hypriv OS service"
    echo "  restart         - Restart Hypriv OS service"
    echo "  logs            - Follow live server logs"
    echo "  reset-password  - Reset admin password"
    echo "  version         - Show installed Hypriv OS version"
    ;;
esac
EOF
chmod +x /usr/local/bin/hypriv
ln -sf /usr/local/bin/hypriv /usr/bin/hypriv 2>/dev/null || true

echo -e "${COLOR_GREEN}==> Step 5: Configuring Firewall (UFW) rules...${COLOR_RESET}"
ufw status >/dev/null 2>&1 || true
ufw allow 22/tcp comment 'SSH' >/dev/null 2>&1 || true
ufw allow 80/tcp comment 'Web HTTP' >/dev/null 2>&1 || true
ufw allow 443/tcp comment 'Web HTTPS' >/dev/null 2>&1 || true
ufw allow "${CHOSEN_PORT}/tcp" comment 'Hypriv OS Panel' >/dev/null 2>&1 || true
ufw allow 25/tcp comment 'Mail SMTP' >/dev/null 2>&1 || true
ufw allow 587/tcp comment 'Mail Submission' >/dev/null 2>&1 || true
ufw allow 465/tcp comment 'Mail SMTPS' >/dev/null 2>&1 || true
ufw allow 5053/tcp comment 'LiteMail' >/dev/null 2>&1 || true
ufw allow from 192.168.0.0/16 comment 'LAN 192.168' >/dev/null 2>&1 || true
ufw allow from 10.0.0.0/8 comment 'LAN 10' >/dev/null 2>&1 || true
ufw allow from 172.16.0.0/12 comment 'LAN 172.16' >/dev/null 2>&1 || true

echo -e "${COLOR_GREEN}==> Step 6: Configuring Native SystemD Service (${SERVICE_NAME})...${COLOR_RESET}"
cat << EOF > /etc/systemd/system/${SERVICE_NAME}.service
[Unit]
Description=Hypriv OS — Universal Linux Server Management Platform
After=network.target

[Service]
Type=simple
User=root
WorkingDirectory=${INSTALL_DIR}
EnvironmentFile=-${INSTALL_DIR}/.env
ExecStart=${INSTALL_DIR}/hypriv-os
Restart=always
RestartSec=3
Environment=PORT=${CHOSEN_PORT}
Environment=NODE_ENV=production

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable "${SERVICE_NAME}"
systemctl restart "${SERVICE_NAME}"

# Detect Server IPv4 & IPv6
SERVER_IPV4=$(curl -s -4 --connect-timeout 2 https://api.ipify.org 2>/dev/null || ip -4 route get 8.8.8.8 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src") print $(i+1)}' || echo "YOUR_SERVER_IP")
SERVER_IPV6=$(ip -6 addr show scope global 2>/dev/null | awk '/inet6/ {split($2,a,"/"); print a[1]; exit}' || true)

echo ""
echo -e "${COLOR_CYAN}================================================================${COLOR_RESET}"
echo -e "${COLOR_GREEN}✔ Hypriv OS has been successfully installed & is running!${COLOR_RESET}"
echo -e "${COLOR_CYAN}================================================================${COLOR_RESET}"
echo ""
echo -e "  🌐 Dashboard (IPv4):  ${COLOR_YELLOW}http://${SERVER_IPV4}:${CHOSEN_PORT}${COLOR_RESET}"
if [ -n "$SERVER_IPV6" ]; then
  echo -e "  🌐 Dashboard (IPv6):  ${COLOR_YELLOW}http://[${SERVER_IPV6}]:${CHOSEN_PORT}${COLOR_RESET}"
fi
echo -e "  👤 Admin Username:    ${COLOR_GREEN}${ADMIN_USER}${COLOR_RESET}"
if [ "$PASSWORD_PROVIDED" -eq 1 ]; then
  if [ "${ADMIN_PASS}" = "${DEFAULT_PASS}" ]; then
    echo -e "  🔑 Admin Password:    ${COLOR_GREEN}${ADMIN_PASS}${COLOR_RESET} (change after login!)"
  else
    echo -e "  🔑 Admin Password:    ${COLOR_GREEN}(set as configured)${COLOR_RESET}"
  fi
fi
echo ""
echo -e "  ⚙️  Native SystemD & CLI Management:"
echo -e "     sudo systemctl status hypriv-os"
echo -e "     sudo hypriv status | restart | stop | logs | reset-password"
echo ""
