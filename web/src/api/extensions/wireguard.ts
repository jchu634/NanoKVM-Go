import { http } from '@/lib/http.ts';

export type WireGuardStatus = {
  state: 'notInstalled' | 'notConfigured' | 'stopped' | 'connected' | 'error';
  installed: boolean;
  configured: boolean;
  running: boolean;
  enabled: boolean;
  busy: boolean;
  interface: string;
  backend: string;
  address: string;
  publicKey: string;
  peerPublicKey: string;
  configuredEndpoint: string;
  resolvedEndpoint: string;
  allowedIps: string;
  latestHandshake: number;
  transferRx: number;
  transferTx: number;
  persistentKeepalive: number;
  ddnsTimerActive: boolean;
  error: string;
};

export type WireGuardAction = 'start' | 'stop' | 'restart' | 'reresolve';

export function getStatus(signal?: AbortSignal) {
  return http.request({ method: 'get', url: '/api/extensions/wireguard/status', signal });
}

export function getConfig(signal?: AbortSignal) {
  return http.request({ method: 'get', url: '/api/extensions/wireguard/config', signal });
}

export function setConfig(config: string, restart = true) {
  return http.post('/api/extensions/wireguard/config', { config, restart }, { timeout: 60_000 });
}

export function runAction(action: WireGuardAction) {
  return http.post(`/api/extensions/wireguard/${action}`, {}, { timeout: 60_000 });
}
