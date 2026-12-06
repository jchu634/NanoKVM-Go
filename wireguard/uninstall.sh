#!/usr/bin/env bash
# Uninstall GotaTun WireGuard setup from NanoKVM-Go without touching tailscaled.
set -euo pipefail

IFACE="wg0"
PURGE=0
RESTORE_UI=0
BACKUP_DIR="/var/backups/nanokvm-stock"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --iface)      IFACE="$2"; shift 2 ;;
    --purge)      PURGE=1; shift ;;
    --restore-ui) RESTORE_UI=1; shift ;;
    -h|--help)
      echo "Usage: $0 [--iface wg0] [--purge] [--restore-ui]"
      echo "  --purge       Also remove /etc/wireguard/<iface>.conf"
      echo "  --restore-ui  Restore stock NanoKVM-Server, web, and kvm_ui from ${BACKUP_DIR}"
      exit 0
      ;;
    *) echo "Unknown option: $1" >&2; exit 1 ;;
  esac
done

if [[ "$(id -u)" -ne 0 ]]; then
  echo "Error: please run as root." >&2
  exit 1
fi

echo "[*] Stopping and disabling WireGuard services for ${IFACE}..."
systemctl disable --now "wg-reresolve-dns@${IFACE}.timer" 2>/dev/null || true
systemctl disable --now "wg-quick@${IFACE}.service" 2>/dev/null || true

rm -f /etc/systemd/system/wg-reresolve-dns@.service
rm -f /etc/systemd/system/wg-reresolve-dns@.timer
rm -f /etc/systemd/system/wg-quick@.service.d/gotatun.conf
rmdir /etc/systemd/system/wg-quick@.service.d 2>/dev/null || true
rm -f /usr/local/bin/wg-reresolve-dns.sh
rm -f /usr/local/bin/gotatun

if [[ "${PURGE}" -eq 1 ]]; then
  echo "[*] Removing /etc/wireguard/${IFACE}.conf..."
  rm -f "/etc/wireguard/${IFACE}.conf"
else
  echo "[*] Kept /etc/wireguard/${IFACE}.conf (pass --purge to remove)."
fi

if [[ "${RESTORE_UI}" -eq 1 ]]; then
  if [[ -f "${BACKUP_DIR}/NanoKVM-Server" ]]; then
    echo "[*] Restoring stock NanoKVM-Server..."
    cp -a "${BACKUP_DIR}/NanoKVM-Server" /kvmapp/server/NanoKVM-Server
  fi
  if [[ -d "${BACKUP_DIR}/web" ]]; then
    echo "[*] Restoring stock web bundle..."
    rm -rf /kvmapp/server/web
    cp -a "${BACKUP_DIR}/web" /kvmapp/server/web
  fi
  if [[ -f "${BACKUP_DIR}/kvm_ui" ]]; then
    echo "[*] Restoring stock kvm_ui..."
    cp -a "${BACKUP_DIR}/kvm_ui" /kvmcomm/ui/kvm_ui
  fi
  systemctl restart nanokvm-go.service 2>/dev/null || true
  systemctl restart kvmcomm.service 2>/dev/null || true
fi

systemctl daemon-reload
echo "[+] Uninstall complete. tailscaled was not modified."
