import { createElement } from 'react';
import { ShieldIcon } from 'lucide-react';

import type { RemoteNetworkComponent } from '../../types.ts';
import { wireguardMessages } from './messages.ts';
import { WireGuardStatusBadge } from './status.tsx';
import { WireGuardView } from './view.tsx';

export const wireguardComponent: RemoteNetworkComponent = {
  id: 'wireguard',
  name: 'WireGuard',
  Icon: ({ size }) => createElement(ShieldIcon, { size }),
  Status: WireGuardStatusBadge,
  messages: wireguardMessages,
  View: WireGuardView
};
