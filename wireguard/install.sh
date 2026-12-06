#!/usr/bin/env bash
# Replicable WireGuard (GotaTun) installer for NanoKVM-Go (Debian armhf / kernel 4.19).
# Leaves tailscaled completely untouched so users can keep or disable Tailscale independently.
set -euo pipefail

IFACE="wg0"
BINARY_PATH=""
BINARY_URL=""
CONFIG_PATH=""
UI_DIR=""
BACKUP_DIR="/var/backups/nanokvm-stock"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() {
  cat <<EOF
Usage: $0 [options]

Options:
  --binary <path>   Path to prebuilt ARMv7 gotatun binary (default: ./bin/gotatun-armv7)
  --url <url>       URL to download prebuilt ARMv7 gotatun binary
  --config <path>   Path to an existing WireGuard config file to install as /etc/wireguard/<iface>.conf
  --ui-dir <dir>    Optional directory containing custom NanoKVM-Server, web/, and/or kvm_ui
  --iface <name>    WireGuard interface name (default: wg0)
  -h, --help        Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --binary) BINARY_PATH="$2"; shift 2 ;;
    --url)    BINARY_URL="$2"; shift 2 ;;
    --config) CONFIG_PATH="$2"; shift 2 ;;
    --ui-dir) UI_DIR="$2"; shift 2 ;;
    --iface)  IFACE="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage; exit 1 ;;
  esac
done

if [[ "$(id -u)" -ne 0 ]]; then
  echo "Error: please run as root." >&2
  exit 1
fi

if [[ ! -c /dev/net/tun ]]; then
  echo "Error: /dev/net/tun not found. Userspace WireGuard requires TUN support." >&2
  exit 1
fi

# 1. Install wireguard-tools (wg, wg-quick) if missing
# NanoKVM-Go has only 119 MB RAM, which can cause apt-get to hit "FATAL -> Failed to fork."
# Create a temporary swapfile during apt-get if needed, and clean it up automatically.
TEMP_SWAP=""
cleanup_swap() {
  if [[ -n "${TEMP_SWAP}" && -f "${TEMP_SWAP}" ]]; then
    swapoff "${TEMP_SWAP}" 2>/dev/null || true
    rm -f "${TEMP_SWAP}"
  fi
}
trap cleanup_swap EXIT

if ! command -v wg >/dev/null 2>&1 || ! command -v wg-quick >/dev/null 2>&1; then
  MEM_KB="$(awk '/MemTotal:/ { print $2 }' /proc/meminfo 2>/dev/null || echo 0)"
  if (( MEM_KB > 0 && MEM_KB < 262144 )); then
    TEMP_SWAP="/var/tmp/.wg-install-swap"
    echo "[*] Low RAM detected ($((MEM_KB / 1024)) MB); adding temporary 128 MB swapfile for apt..."
    dd if=/dev/zero of="${TEMP_SWAP}" bs=1M count=128 status=none
    chmod 600 "${TEMP_SWAP}"
    mkswap "${TEMP_SWAP}" >/dev/null
    swapon "${TEMP_SWAP}"
  fi
  echo "[*] Installing wireguard-tools..."
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -qq
  apt-get install -y -qq --no-install-recommends wireguard-tools
  cleanup_swap
  TEMP_SWAP=""
else
  echo "[*] wireguard-tools already installed."
fi

# 2. Install gotatun binary
if [[ -z "${BINARY_PATH}" && -z "${BINARY_URL}" ]]; then
  if [[ -f "${SCRIPT_DIR}/bin/gotatun-armv7" ]]; then
    BINARY_PATH="${SCRIPT_DIR}/bin/gotatun-armv7"
  elif [[ -f "${SCRIPT_DIR}/gotatun-armv7" ]]; then
    BINARY_PATH="${SCRIPT_DIR}/gotatun-armv7"
  fi
fi

if [[ -n "${BINARY_PATH}" ]]; then
  if [[ ! -f "${BINARY_PATH}" ]]; then
    echo "Error: binary not found at ${BINARY_PATH}" >&2
    exit 1
  fi
  echo "[*] Installing gotatun from ${BINARY_PATH} -> /usr/local/bin/gotatun"
  install -m 0755 "${BINARY_PATH}" /usr/local/bin/gotatun
elif [[ -n "${BINARY_URL}" ]]; then
  echo "[*] Downloading gotatun from ${BINARY_URL} -> /usr/local/bin/gotatun"
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL "${BINARY_URL}" -o /usr/local/bin/gotatun
  elif command -v wget >/dev/null 2>&1; then
    wget -qO /usr/local/bin/gotatun "${BINARY_URL}"
  else
    echo "Error: neither curl nor wget is installed." >&2
    exit 1
  fi
  chmod 0755 /usr/local/bin/gotatun
elif [[ -x /usr/local/bin/gotatun ]]; then
  echo "[*] Using existing /usr/local/bin/gotatun."
else
  echo "Error: no gotatun binary found. Pass --binary <path> or --url <url>." >&2
  exit 1
fi

# Verify binary runs
echo "[*] Verifying gotatun binary..."
/usr/local/bin/gotatun --version

# 3. Configure wg-quick@.service to use gotatun via a systemd drop-in
echo "[*] Configuring wg-quick@.service drop-in for gotatun..."
mkdir -p /etc/systemd/system/wg-quick@.service.d
cat >/etc/systemd/system/wg-quick@.service.d/gotatun.conf <<'EOF'
[Service]
Environment=WG_QUICK_USERSPACE_IMPLEMENTATION=gotatun
Environment=WG_SUDO=1
EOF

# 4. Install DDNS endpoint re-resolver script + systemd timer
echo "[*] Installing DDNS re-resolver (/usr/local/bin/wg-reresolve-dns.sh)..."
cat >/usr/local/bin/wg-reresolve-dns.sh <<'EOF'
#!/usr/bin/env bash
# Re-resolve WireGuard peer DNS endpoints when a handshake is stale (>135s).
set -euo pipefail

CONFIG_FILE="${1:-/etc/wireguard/wg0.conf}"
IFACE="$(basename "${CONFIG_FILE}" .conf)"
STALE_SECONDS=135

[[ -f "${CONFIG_FILE}" ]] || exit 0
ip link show "${IFACE}" >/dev/null 2>&1 || exit 0

NOW="$(date +%s)"
CURRENT_PUBKEY=""
CURRENT_ENDPOINT=""

process_peer() {
  local pubkey="$1"
  local endpoint="$2"
  [[ -n "${pubkey}" && -n "${endpoint}" ]] || return 0

  # Skip raw IPv4/IPv6 endpoints
  local host="${endpoint%:*}"
  if [[ "${host}" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || [[ "${host}" == \[*\] ]]; then
    return 0
  fi

  local last_hs
  last_hs="$(wg show "${IFACE}" latest-handshakes | awk -v k="${pubkey}" '$1 == k { print $2 }')"
  last_hs="${last_hs:-0}"

  if (( NOW - last_hs > STALE_SECONDS )); then
    wg set "${IFACE}" peer "${pubkey}" endpoint "${endpoint}" || true
  fi
}

while IFS= read -r line || [[ -n "${line}" ]]; do
  line="${line%%#*}"
  line="$(echo "${line}" | xargs)"
  [[ -n "${line}" ]] || continue

  if [[ "${line}" == "[Peer]" ]]; then
    process_peer "${CURRENT_PUBKEY}" "${CURRENT_ENDPOINT}"
    CURRENT_PUBKEY=""
    CURRENT_ENDPOINT=""
  elif [[ "${line}" =~ ^PublicKey[[:space:]]*=[[:space:]]*(.+)$ ]]; then
    CURRENT_PUBKEY="${BASH_REMATCH[1]}"
  elif [[ "${line}" =~ ^Endpoint[[:space:]]*=[[:space:]]*(.+)$ ]]; then
    CURRENT_ENDPOINT="${BASH_REMATCH[1]}"
  fi
done < "${CONFIG_FILE}"

process_peer "${CURRENT_PUBKEY}" "${CURRENT_ENDPOINT}"
EOF
chmod 0755 /usr/local/bin/wg-reresolve-dns.sh

cat >/etc/systemd/system/wg-reresolve-dns@.service <<'EOF'
[Unit]
Description=Re-resolve WireGuard DDNS endpoints for %i
After=network-online.target wg-quick@%i.service
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/wg-reresolve-dns.sh /etc/wireguard/%i.conf
EOF

cat >/etc/systemd/system/wg-reresolve-dns@.timer <<'EOF'
[Unit]
Description=Periodically re-resolve WireGuard DDNS endpoints for %i

[Timer]
OnBootSec=2min
OnUnitActiveSec=5min
AccuracySec=30s

[Install]
WantedBy=timers.target
EOF

# 5. Install or generate /etc/wireguard/<iface>.conf
mkdir -p /etc/wireguard
chmod 0700 /etc/wireguard
TARGET_CONF="/etc/wireguard/${IFACE}.conf"

if [[ -n "${CONFIG_PATH}" ]]; then
  if [[ ! -f "${CONFIG_PATH}" ]]; then
    echo "Error: config file not found at ${CONFIG_PATH}" >&2
    exit 1
  fi
  echo "[*] Installing WireGuard config -> ${TARGET_CONF}"
  install -m 0600 "${CONFIG_PATH}" "${TARGET_CONF}"
elif [[ ! -f "${TARGET_CONF}" ]]; then
  echo "[*] Generating WireGuard keypair and template config -> ${TARGET_CONF}"
  PRIVKEY="$(wg genkey)"
  PUBKEY="$(printf '%s' "${PRIVKEY}" | wg pubkey)"
  cat >"${TARGET_CONF}" <<EOF
[Interface]
PrivateKey = ${PRIVKEY}

Address = REPLACE_ME_CLIENT_IP/32

[Peer]
PublicKey = REPLACE_ME_SERVER_PUBLIC_KEY
# Your Dynamic DNS domain and port (default 51820)
Endpoint = REPLACE_ME_DDNS_HOST:PORT
# Route only your VPN/LAN subnets (recommended so local LAN access still works)
# Example: 10.66.66.0/24, 192.168.0.0/24
AllowedIPs = REPLACE_ME_ALLOWED_IPS
PersistentKeepalive = 25
EOF
  chmod 0600 "${TARGET_CONF}"
  echo ""
  echo "============================================================"
  echo " Generated NanoKVM-Go WireGuard Public Key:"
  echo "   ${PUBKEY}"
  echo "============================================================"
  echo ""
else
  echo "[*] Keeping existing ${TARGET_CONF}."
fi

# 6. Optional custom NanoKVM-Go UI & Server installation (with stock backup)
if [[ -n "${UI_DIR}" ]]; then
  if [[ ! -d "${UI_DIR}" ]]; then
    echo "Error: --ui-dir not found at ${UI_DIR}" >&2
    exit 1
  fi
  mkdir -p "${BACKUP_DIR}"
  NEED_SERVER_RESTART=0
  NEED_UI_RESTART=0

  if [[ -f "${UI_DIR}/NanoKVM-Server" ]]; then
    if [[ ! -f "${BACKUP_DIR}/NanoKVM-Server" && -f /kvmapp/server/NanoKVM-Server ]]; then
      echo "[*] Backing up stock NanoKVM-Server -> ${BACKUP_DIR}/NanoKVM-Server"
      cp -a /kvmapp/server/NanoKVM-Server "${BACKUP_DIR}/NanoKVM-Server"
    fi
    echo "[*] Installing custom NanoKVM-Server..."
    install -m 0755 "${UI_DIR}/NanoKVM-Server" /kvmapp/server/NanoKVM-Server.new
    mv -f /kvmapp/server/NanoKVM-Server.new /kvmapp/server/NanoKVM-Server
    NEED_SERVER_RESTART=1
  fi

  if [[ -d "${UI_DIR}/web" ]]; then
    if [[ ! -d "${BACKUP_DIR}/web" && -d /kvmapp/server/web ]]; then
      echo "[*] Backing up stock web bundle -> ${BACKUP_DIR}/web"
      cp -a /kvmapp/server/web "${BACKUP_DIR}/web"
    fi
    echo "[*] Installing custom web bundle..."
    rm -rf /kvmapp/server/web.new
    cp -a "${UI_DIR}/web" /kvmapp/server/web.new
    rm -rf /kvmapp/server/web
    mv /kvmapp/server/web.new /kvmapp/server/web
    NEED_SERVER_RESTART=1
  fi

  if [[ -f "${UI_DIR}/kvm_ui" ]]; then
    if [[ ! -f "${BACKUP_DIR}/kvm_ui" && -f /kvmcomm/ui/kvm_ui ]]; then
      echo "[*] Backing up stock kvm_ui -> ${BACKUP_DIR}/kvm_ui"
      cp -a /kvmcomm/ui/kvm_ui "${BACKUP_DIR}/kvm_ui"
    fi
    echo "[*] Installing custom kvm_ui..."
    install -m 0755 "${UI_DIR}/kvm_ui" /kvmcomm/ui/kvm_ui.new
    mv -f /kvmcomm/ui/kvm_ui.new /kvmcomm/ui/kvm_ui
    NEED_UI_RESTART=1
  fi

  if [[ "${NEED_SERVER_RESTART}" -eq 1 ]]; then
    echo "[*] Restarting nanokvm-go.service..."
    systemctl restart nanokvm-go.service
  fi
  if [[ "${NEED_UI_RESTART}" -eq 1 ]]; then
    echo "[*] Restarting kvmcomm.service..."
    systemctl restart kvmcomm.service
  fi
fi

# 7. Reload systemd and enable services if config is ready
systemctl daemon-reload

if grep -q "REPLACE_ME" "${TARGET_CONF}"; then
  echo "[!] ${TARGET_CONF} still contains REPLACE_ME placeholders."
  echo "    Edit ${TARGET_CONF} with your WireGuard server details, then run:"
  echo "      systemctl enable --now wg-quick@${IFACE}.service wg-reresolve-dns@${IFACE}.timer"
else
  echo "[*] Enabling and starting wg-quick@${IFACE}.service and wg-reresolve-dns@${IFACE}.timer..."
  systemctl enable --now "wg-quick@${IFACE}.service"
  systemctl enable --now "wg-reresolve-dns@${IFACE}.timer"
  echo "[+] WireGuard status:"
  wg show "${IFACE}"
fi
