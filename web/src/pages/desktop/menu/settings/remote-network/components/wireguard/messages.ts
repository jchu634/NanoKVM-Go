import { supportedLanguageKeys } from '@/i18n/locale.ts';

import type { RemoteNetworkComponentMessages, RemoteNetworkMessageBundle } from '../../types.ts';

const en: RemoteNetworkMessageBundle = {
  'wireguard.desc': 'Fast, lightweight WireGuard VPN tunnel (GotaTun).',
  'wireguard.connected': 'Connected',
  'wireguard.disconnected': 'Disconnected',
  'wireguard.notInstalled': 'WireGuard tools / GotaTun not installed on device.',
  'wireguard.notConfigured': 'Not configured',
  'wireguard.enable': 'Enable WireGuard Tunnel',
  'wireguard.importEdit': 'Import/edit',
  'wireguard.importConf': 'Import .conf',
  'wireguard.editRaw': 'Edit Raw',
  'wireguard.interfaceIp': 'Interface / Tunnel IP',
  'wireguard.latestHandshake': 'Latest Handshake',
  'wireguard.endpoint': 'Endpoint (DDNS → Resolved)',
  'wireguard.transfer': 'Transfer (RX / TX)',
  'wireguard.publicKey': 'Device Public Key',
  'wireguard.copy': 'Copy',
  'wireguard.copied': 'Copied',
  'wireguard.ddnsEndpoint': 'DDNS Endpoint',
  'wireguard.reresolve': 'Re-resolve DNS',
  'wireguard.cancel': 'Cancel',
  'wireguard.saveApply': 'Save & Apply',
  'wireguard.saved': 'Saved /etc/wireguard/wg0.conf',
  'wireguard.reresolved': 'Re-resolved DDNS endpoint',
  'wireguard.loadedFile': 'Loaded config file — review and click Save & Apply',
  'wireguard.failed': 'WireGuard operation failed'
};

export const wireguardMessages = Object.fromEntries(
  supportedLanguageKeys.map((lang) => [lang, en])
) as RemoteNetworkComponentMessages;
