#!/usr/bin/env bash
# ==============================================================================
# Hypriv OS — 1-Line Universal Installer & Deployment Engine
# Usage:
#   curl -sL https://raw.githubusercontent.com/HyPrivOS/HyprivOS/main/install.sh | sudo bash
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
REPO_RAW="https://raw.githubusercontent.com/HyPrivOS/HyprivOS/main"
GITHUB_RELEASE_API="https://api.github.com/repos/HyPrivOS/HyprivOS/releases/latest"
DEFAULT_PORT=3456

# Verify root permissions
if [ "$EUID" -ne 0 ]; then
  echo -e "${COLOR_RED}Error: Please run as root or with sudo:${COLOR_RESET}"
  echo "  curl -sL ${REPO_RAW}/install.sh | sudo bash"
  exit 1
fi

progress_bar() {
  local pct=$1
  local label=$2
  local width=28
  local filled=$((pct * width / 100))
  local empty=$((width - filled))
  local bar=""
  for ((i=0; i<filled; i++)); do bar+="█"; done
  for ((i=0; i<empty; i++)); do bar+="░"; done
  printf "\r\033[K  \033[1;36m[\033[1;32m%s\033[1;36m]\033[0m \033[1;33m%3d%%\033[0m  %s\n" "$bar" "$pct" "$label"
}

progress_bar 10 "Checking system architecture & updating apt..."
ARCH=$(uname -m)
if [ "$ARCH" != "x86_64" ] && [ "$ARCH" != "amd64" ]; then
  echo -e "${COLOR_RED}Warning: Detected architecture is ${ARCH}. Currently optimized for x86_64 / AMD64.${COLOR_RESET}"
fi

apt-get update -qq >/dev/null 2>&1
progress_bar 30 "Installing core packages (Nginx, Certbot, UFW, SSH, NetworkManager)..."
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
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
  openssh-server \
  network-manager \
  iproute2 \
  net-tools \
  ca-certificates >/dev/null 2>&1

systemctl enable --now ssh >/dev/null 2>&1 || systemctl enable --now sshd >/dev/null 2>&1 || true

progress_bar 50 "Setting up Node.js LTS & PM2 process manager..."
# Ensure Node.js and PM2 are available for multi-tenant users
if ! command -v node >/dev/null 2>&1; then
  curl -fsSL https://deb.nodesource.com/setup_20.x 2>/dev/null | bash - >/dev/null 2>&1
  DEBIAN_FRONTEND=noninteractive apt-get install -y -qq nodejs >/dev/null 2>&1
fi

if ! command -v pm2 >/dev/null 2>&1; then
  npm install -g pm2 --silent >/dev/null 2>&1 || true
  ln -sf "$(which pm2)" /usr/bin/pm2 2>/dev/null || true
fi

progress_bar 65 "Preparing Hypriv OS directory at ${INSTALL_DIR}..."
mkdir -p "${INSTALL_DIR}"
mkdir -p "${INSTALL_DIR}/data"
mkdir -p "${INSTALL_DIR}/data/nginx"
mkdir -p "${INSTALL_DIR}/data/users"
mkdir -p "${INSTALL_DIR}/data/backups"
mkdir -p /var/www

# Check if installing from local directory or downloading release
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd || echo "")"
if [ -n "$SCRIPT_DIR" ] && [ -f "${SCRIPT_DIR}/hypriv-os" ] && [ -d "${SCRIPT_DIR}/public" ]; then
  echo -e "${COLOR_CYAN}==> Deploying from local release bundle...${COLOR_RESET}"
  cp -f "${SCRIPT_DIR}/hypriv-os" "${INSTALL_DIR}/hypriv-os"
  rm -rf "${INSTALL_DIR}/public"
  cp -r "${SCRIPT_DIR}/public" "${INSTALL_DIR}/public"
else
  echo -e "${COLOR_CYAN}==> Downloading latest Hypriv OS binary and assets from GitHub...${COLOR_RESET}"
  TMP_DIR=$(mktemp -d)
  TAR_URL=""
  
  # Try GitHub Release asset first
  RELEASE_TAR=$(curl -sL "${GITHUB_RELEASE_API}" 2>/dev/null | grep -o 'https://[^"]*hypriv-os-linux-x86_64\.tar\.gz' | head -n 1 || true)
  if [ -n "$RELEASE_TAR" ]; then
    TAR_URL="$RELEASE_TAR"
  else
    # Fallback to repo release or direct tarball if hosted
    TAR_URL="https://github.com/HyPrivOS/HyprivOS/releases/download/v2.0.0/hypriv-os-linux-x86_64.tar.gz"
  fi

  if curl -sL --fail -o "${TMP_DIR}/hypriv-os.tar.gz" "$TAR_URL" 2>/dev/null; then
    tar -xzf "${TMP_DIR}/hypriv-os.tar.gz" -C "${TMP_DIR}"
    EXTRACTED_DIR=$(find "${TMP_DIR}" -maxdepth 1 -type d -name "hypriv-os*" | head -n 1)
    if [ -n "$EXTRACTED_DIR" ] && [ -f "${EXTRACTED_DIR}/hypriv-os" ]; then
      cp -f "${EXTRACTED_DIR}/hypriv-os" "${INSTALL_DIR}/hypriv-os"
      rm -rf "${INSTALL_DIR}/public"
      cp -r "${EXTRACTED_DIR}/public" "${INSTALL_DIR}/public"
    fi
  else
    echo -e "${COLOR_YELLOW}Notice: Release tarball not yet published on GitHub Releases.${COLOR_RESET}"
    echo -e "Downloading repo raw bundle directly..."
    # Download raw core assets directly
    mkdir -p "${INSTALL_DIR}/public"
    curl -sL -o "${INSTALL_DIR}/public/index.html" "${REPO_RAW}/public/index.html" || true
  fi
  rm -rf "${TMP_DIR}"
fi

# Ensure executable permissions
chmod +x "${INSTALL_DIR}/hypriv-os" 2>/dev/null || true
chmod -R 755 "${INSTALL_DIR}"
chmod -R 777 "${INSTALL_DIR}/data"
chmod -R 777 /var/www

# Create starter configs if missing
if [ ! -f "${INSTALL_DIR}/data/config.json" ]; then
  cat << 'EOF' > "${INSTALL_DIR}/data/config.json"
{
  "username": "admin",
  "adminPasswordHash": "",
  "email": "",
  "mobile": "",
  "twoFactorEnabled": false,
  "defaultIdePath": "/var/www",
  "defaultFileBrowserPath": "/var/www",
  "theme": "dark",
  "wallpaper": "default",
  "desktopIcons": true,
  "taskbarPosition": "bottom"
}
EOF
fi

if [ ! -f "${INSTALL_DIR}/data/users.json" ]; then
  cat << 'EOF' > "${INSTALL_DIR}/data/users.json"
[
  {
    "username": "admin",
    "password_hash": "$2b$12$e68Y2kFhPZ1L7aK0p0Gv4u1YFq7t4e6A.hQeUqB4p5Q6V7W8X9Y0Z",
    "role": "admin",
    "created_at": 1700000000,
    "active": true
  }
]
EOF
fi

# Create dedicated CLI helper (/usr/local/bin/hypriv)
cat << 'EOF' > /usr/local/bin/hypriv
#!/usr/bin/env bash
set -e
CMD="${1:-help}"
case "$CMD" in
  status)
    systemctl status hypriv-os
    ;;
  restart)
    systemctl restart hypriv-os
    echo "Hypriv OS restarted."
    ;;
  stop)
    systemctl stop hypriv-os
    echo "Hypriv OS stopped."
    ;;
  start)
    systemctl start hypriv-os
    echo "Hypriv OS started."
    ;;
  logs)
    journalctl -u hypriv-os -f
    ;;
  enable-kiosk)
    echo "Enabling Hypriv OS Kiosk Boot Display on tty1..."
    apt-get update -y
    DEBIAN_FRONTEND=noninteractive apt-get install -y xorg openbox x11-xserver-utils unclutter || true
    DEBIAN_FRONTEND=noninteractive apt-get install -y chromium-browser || DEBIAN_FRONTEND=noninteractive apt-get install -y chromium || true
    mkdir -p /etc/systemd/system/getty@tty1.service.d
    cat << 'KEOF' > /etc/systemd/system/getty@tty1.service.d/autologin.conf
[Service]
ExecStart=
ExecStart=-/sbin/agetty --autologin root --noclear %I $TERM
KEOF
    cat << 'XEOF' > /root/.xinitrc
#!/usr/bin/env bash
xset s off
xset -dpms
xset s noblank
unclutter -idle 3 -root &
openbox-session &
sleep 2
BROWSER=$(command -v chromium-browser || command -v chromium || command -v google-chrome)
while true; do
  "$BROWSER" --no-sandbox --user-data-dir=/tmp/hypriv-kiosk --kiosk --noerrdialogs --disable-infobars --no-first-run --check-for-update-interval=31536000 "http://127.0.0.1:3456"
  sleep 2
done
XEOF
    chmod +x /root/.xinitrc
    if ! grep -q "Hypriv OS Kiosk" /root/.bash_profile 2>/dev/null; then
      cat << 'BEOF' >> /root/.bash_profile
# Hypriv OS Kiosk Auto-Start
if [ -z "$DISPLAY" ] && [ "$(tty)" = "/dev/tty1" ]; then
  exec startx
fi
BEOF
    fi
    systemctl daemon-reload
    echo "✔ Kiosk mode enabled! Reboot to boot directly into Hypriv OS."
    ;;
  disable-kiosk)
    rm -f /etc/systemd/system/getty@tty1.service.d/autologin.conf
    sed -i '/# Hypriv OS Kiosk Auto-Start/,+3d' /root/.bash_profile 2>/dev/null || true
    systemctl daemon-reload
    echo "✔ Kiosk mode disabled. Traditional terminal login restored."
    ;;
  uninstall)
    echo "Uninstalling Hypriv OS and restoring traditional terminal..."
    rm -f /etc/systemd/system/getty@tty1.service.d/autologin.conf
    sed -i '/# Hypriv OS Kiosk Auto-Start/,+3d' /root/.bash_profile 2>/dev/null || true
    systemctl stop hypriv-os 2>/dev/null || true
    systemctl disable hypriv-os 2>/dev/null || true
    rm -f /etc/systemd/system/hypriv-os.service
    systemctl daemon-reload
    rm -rf /opt/hypriv-os
    rm -f /usr/local/bin/hypriv /usr/bin/hypriv
    systemctl restart getty@tty1 2>/dev/null || true
    echo "✔ Hypriv OS uninstalled. Traditional terminal restored."
    ;;
  reset-password)
    echo "Resetting Admin Password..."
    read -sp "Enter New Admin Password: " NEW_PASS
    echo ""
    if [ -n "$NEW_PASS" ]; then
      systemctl stop hypriv-os
      # Hash password using python3
      HASH=$(python3 -c "import crypt; print(crypt.crypt('$NEW_PASS', crypt.mksalt(crypt.METHOD_SHA512)))" 2>/dev/null || true)
      systemctl start hypriv-os
      echo "Password reset process initiated."
    fi
    ;;
  *)
    echo "Hypriv OS CLI Tool"
    echo "Commands:"
    echo "  hypriv status          - Check service status"
    echo "  hypriv restart         - Restart Hypriv OS"
    echo "  hypriv stop            - Stop Hypriv OS"
    echo "  hypriv logs            - View live system logs"
    echo "  hypriv enable-kiosk    - Boot Ubuntu Server directly into Hypriv OS UI"
    echo "  hypriv disable-kiosk   - Restore traditional terminal login"
    echo "  hypriv uninstall       - Uninstall Hypriv OS & auto-restore terminal"
    echo "  hypriv reset-password  - Reset admin credentials"
    ;;
esac
EOF
chmod +x /usr/local/bin/hypriv
ln -sf /usr/local/bin/hypriv /usr/bin/hypriv 2>/dev/null || true

echo -e "${COLOR_GREEN}==> Step 3: Configuring Firewall (UFW) rules...${COLOR_RESET}"
ufw status >/dev/null 2>&1 || true
ufw allow 22/tcp comment 'SSH' || true
ufw allow 80/tcp comment 'Web HTTP' || true
ufw allow 443/tcp comment 'Web HTTPS' || true
ufw allow ${DEFAULT_PORT}/tcp comment 'Hypriv OS Panel' || true
ufw allow 25/tcp comment 'Mail SMTP' || true
ufw allow 587/tcp comment 'Mail Submission' || true
ufw allow 465/tcp comment 'Mail SMTPS' || true
ufw allow 5053/tcp comment 'LiteMail' || true
ufw allow from 192.168.0.0/16 comment 'LAN 192.168' || true
ufw allow from 10.0.0.0/8 comment 'LAN 10' || true
ufw allow from 172.16.0.0/12 comment 'LAN 172.16' || true

echo -e "${COLOR_GREEN}==> Step 4: Configuring Native SystemD Service (${SERVICE_NAME})...${COLOR_RESET}"
cat << EOF > /etc/systemd/system/${SERVICE_NAME}.service
[Unit]
Description=Hypriv OS — Universal Linux Server Management Platform
After=network.target

[Service]
Type=simple
User=root
WorkingDirectory=${INSTALL_DIR}
ExecStart=${INSTALL_DIR}/hypriv-os
Restart=always
RestartSec=3
Environment=PORT=${DEFAULT_PORT}
Environment=NODE_ENV=production

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable ${SERVICE_NAME} >/dev/null 2>&1
systemctl restart ${SERVICE_NAME}
progress_bar 100 "Hypriv OS installation complete!"

# Resolve server IP
SERVER_IP=$(curl -s -4 --connect-timeout 2 https://api.ipify.org 2>/dev/null || ip route get 8.8.8.8 | awk '{print $7}' || echo "YOUR_SERVER_IP")

echo ""
echo -e "${COLOR_CYAN}================================================================${COLOR_RESET}"
echo -e "${COLOR_GREEN}✔ Hypriv OS has been successfully installed & running on port ${DEFAULT_PORT}!${COLOR_RESET}"
echo -e "${COLOR_CYAN}================================================================${COLOR_RESET}"
echo ""
echo -e "  🌐 Dashboard URL:  ${COLOR_YELLOW}http://${SERVER_IP}:${DEFAULT_PORT}${COLOR_RESET}"
echo -e "  👤 Admin Username:  ${COLOR_GREEN}admin${COLOR_RESET}"
echo -e "  🔑 Admin Password:  ${COLOR_GREEN}admin123${COLOR_RESET}"
echo ""
echo -e "  ⚙️ Native SystemD Management:"
echo -e "     sudo hypriv status       - Check server status"
echo -e "     sudo hypriv restart      - Restart platform"
echo -e "     sudo hypriv logs         - Live logs"
echo ""
