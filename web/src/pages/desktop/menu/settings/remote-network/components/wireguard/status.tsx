import { useEffect, useState } from 'react';

import { getStatus, type WireGuardStatus } from '@/api/extensions/wireguard.ts';

import { RemoteNetworkStatusBadge } from '../../status-badge.tsx';
import type { RemoteNetworkStatus } from '../../types.ts';

export function toWireGuardBadgeStatus(status: WireGuardStatus): RemoteNetworkStatus {
  if (status.busy) return 'busy';
  if (status.running || status.state === 'connected') return 'on';
  if (status.state === 'error') return 'bad';
  return 'off';
}

export const WireGuardStatusBadge = () => {
  const [status, setStatus] = useState<RemoteNetworkStatus>();

  useEffect(() => {
    const controller = new AbortController();
    void getStatus(controller.signal)
      .then((rsp) => {
        if (!controller.signal.aborted) {
          setStatus(rsp.code === 0 ? toWireGuardBadgeStatus(rsp.data as WireGuardStatus) : 'off');
        }
      })
      .catch(() => {
        if (!controller.signal.aborted) setStatus('off');
      });
    return () => controller.abort();
  }, []);

  return status ? <RemoteNetworkStatusBadge status={status} /> : null;
};
