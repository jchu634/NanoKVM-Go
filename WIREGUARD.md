# NanoKVM-Go WireGuard (GotaTun) Fork

This fork of [`sipeed/NanoKVM-Go`](https://github.com/sipeed/NanoKVM-Go) adds native **WireGuard** support powered by Mullvad's **[GotaTun](https://github.com/mullvad/gotatun)** (Rust userspace WireGuard) across the entire NanoKVM-Go stack:

- **Backend (`server/service/extensions/wireguard/`):** `/api/extensions/wireguard/*` endpoints (`status`, `config`, `start`, `stop`, `restart`, `reresolve`) with server-side config validation and atomic `0600` writes.
- **Web UI (`web/.../remote-network/components/wireguard/`):** Registered in **Settings → Remote Network → WireGuard** with tunnel toggle, **Import `.conf`** file upload + raw editor, live tunnel stats, public key copy, and **Re-resolve DNS**.
- **On-Device Touchscreen (`kvm_ui/components/ui/src/wireguard_page.cpp`):** Native LVGL `WireGuardPage` (Status + IP rows, tap `Start`, 2s press-and-hold `Stop`) accessible from a Settings Page 2 tile.
- **Device Installer (`wireguard/`):** Replicable `install.sh` / `uninstall.sh` with `gotatun`, `wireguard-tools`, `wg-quick@.service` drop-in, and a 5-minute DDNS endpoint re-resolver timer. **Tailscale (`tailscaled`) is left untouched.**

## Why GotaTun?
- NanoKVM-Go runs kernel `4.19.125`, which lacks in-tree kernel WireGuard (`CONFIG_WIREGUARD`), but provides `/dev/net/tun`.
- With **119 MB RAM**, a Rust userspace implementation (`gotatun`) keeps memory usage minimal, and building WireGuard directly into `NanoKVM-Server`, `web`, and `kvm_ui` adds zero extra sidecar processes.

## Repository Additions

```text
├── server/proto/wireguard.go
├── server/router/extensions.go
├── server/service/extensions/wireguard/service.go
├── web/src/api/extensions/wireguard.ts
├── web/src/pages/desktop/menu/settings/remote-network/
│   ├── registry.ts
│   └── components/wireguard/
├── kvm_ui/components/ui/
│   ├── include/ui/wireguard_page.hpp
│   ├── src/wireguard_page.cpp
│   └── srcs/settings_wireguard.c
└── wireguard/
    ├── build-gotatun.sh / build-gotatun.ps1
    ├── build-ui.sh      / build-ui.ps1
    ├── install.sh
    └── uninstall.sh
```

## 1. Build Binaries (in Containers on Your PC)

### 1a. Build `gotatun` for ARMv7
```bash
./wireguard/build-gotatun.sh      # Linux / macOS (docker)
```
```powershell
.\wireguard\build-gotatun.ps1     # Windows (wslc / docker)
```
Outputs `bin/gotatun-armv7`.

### 1b. Build Custom `NanoKVM-Server`, Web UI, and `kvm_ui`
Builds directly from this fork's working tree using Sipeed's official ARMv7 CI image:
```bash
./wireguard/build-ui.sh           # Linux / macOS (docker)
```
```powershell
.\wireguard\build-ui.ps1          # Windows (wslc / docker)
```
Outputs `bin/custom-ui/{NanoKVM-Server, kvm_ui, web/}`.

## 2. Deploy to NanoKVM-Go

```bash
scp wireguard/install.sh wireguard/uninstall.sh bin/gotatun-armv7 root@<NANOKVM_IP>:/root/
scp -r bin/custom-ui root@<NANOKVM_IP>:/root/custom-ui
ssh root@<NANOKVM_IP> "chmod +x /root/install.sh /root/uninstall.sh && /root/install.sh --binary /root/gotatun-armv7 --ui-dir /root/custom-ui"
```

- Stock `NanoKVM-Server`, `web/`, and `kvm_ui` are automatically backed up to `/var/backups/nanokvm-stock/` on first install.
- Pass `--config /root/wg0.conf` to install a config immediately, or upload your `.conf` later in the Web UI (**Settings → Remote Network → WireGuard → Import .conf**).

## 3. Configuring a WireGuard Peer (Manual Entry + DDNS)

1. Either import a client `.conf` file directly from **Settings → Remote Network → WireGuard → Import .conf**, **or** copy the generated Device Public Key into your WireGuard server/gateway's peer configuration.
2. Set `Endpoint = <your-endpoint-or-ddns-domain>:<port>` (e.g., `vpn.example.com:51820`), `AllowedIPs` to your desired VPN/LAN subnets (or `0.0.0.0/0` for full-tunnel — `FwMark = 51820` is auto-injected on Web UI import), and `PersistentKeepalive = 25` if behind NAT.
3. `wg-reresolve-dns@wg0.timer` automatically re-resolves your DDNS hostname every 5 minutes if a handshake goes stale (>135s), and you can trigger it manually via **Re-resolve DNS** in the Web UI.

## 4. Syncing with Upstream `sipeed/NanoKVM-Go`

```bash
git fetch upstream
git rebase upstream/main
```

After official OTA firmware/app updates on the device, remove `/var/backups/nanokvm-stock` and re-run `install.sh --binary /root/gotatun-armv7 --ui-dir /root/custom-ui` (rebuild `bin/custom-ui` first if the upstream version changed).

## 5. Uninstall / Rollback

```bash
/root/uninstall.sh              # removes WireGuard services/gotatun, keeps /etc/wireguard/wg0.conf
/root/uninstall.sh --restore-ui # also restores stock NanoKVM-Server, web, and kvm_ui
/root/uninstall.sh --purge      # also removes /etc/wireguard/wg0.conf
```
