import { useEffect, useRef, useState, type ChangeEvent } from 'react';
import { Alert, Button, Divider, Input, Spin, Switch } from 'antd';
import { ChevronLeftIcon, CopyIcon, CheckIcon, RefreshCwIcon, ShieldIcon, UploadIcon } from 'lucide-react';

import * as api from '@/api/extensions/wireguard.ts';
import { ButtonBase } from '@/components/ui/button-base.tsx';

import { useRemoteNetworkMessages } from '../../messages.ts';
import type { RemoteNetworkViewProps } from '../../types.ts';

function formatBytes(bytes: number): string {
  if (!bytes || bytes <= 0) return '0 B';
  const units = ['B', 'KiB', 'MiB', 'GiB', 'TiB'];
  let idx = 0;
  let value = bytes;
  while (value >= 1024 && idx < units.length - 1) {
    value /= 1024;
    idx++;
  }
  return `${value >= 10 || idx === 0 ? value.toFixed(0) : value.toFixed(1)} ${units[idx]}`;
}

function formatHandshake(ts: number): { label: string; fresh: boolean } {
  if (!ts || ts <= 0) return { label: '—', fresh: false };
  const diff = Math.max(0, Math.floor(Date.now() / 1000) - ts);
  if (diff < 60) return { label: `${diff}s ago`, fresh: true };
  if (diff < 3600) {
    const m = Math.floor(diff / 60);
    const s = diff % 60;
    return { label: `${m}m ${s}s ago`, fresh: diff < 180 };
  }
  const h = Math.floor(diff / 3600);
  return { label: `${h}h ago`, fresh: false };
}

export const WireGuardView = ({ onBack, setLocked }: RemoteNetworkViewProps) => {
  const t = useRemoteNetworkMessages();
  const [status, setStatus] = useState<api.WireGuardStatus>();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [copied, setCopied] = useState(false);
  const [editorOpen, setEditorOpen] = useState(false);
  const [configText, setConfigText] = useState('');
  const [saving, setSaving] = useState(false);
  const fileInputRef = useRef<HTMLInputElement>(null);
  const mounted = useRef(true);

  const isBusy = busy || saving || Boolean(status?.busy);

  useEffect(() => {
    setLocked(isBusy);
    return () => setLocked(false);
  }, [isBusy, setLocked]);

  const refreshStatus = async (signal?: AbortSignal) => {
    try {
      const rsp = await api.getStatus(signal);
      if (signal?.aborted || !mounted.current) return;
      if (rsp.code === 0) {
        setStatus(rsp.data as api.WireGuardStatus);
      } else {
        setError(rsp.msg || t('wireguard.failed'));
      }
    } catch {
      if (!signal?.aborted && mounted.current) {
        setError(t('wireguard.failed'));
      }
    }
  };

  useEffect(() => {
    mounted.current = true;
    const controller = new AbortController();
    let timer: ReturnType<typeof setTimeout>;
    const poll = async () => {
      await refreshStatus(controller.signal);
      if (!controller.signal.aborted) {
        timer = setTimeout(poll, 3000);
      }
    };
    void poll();
    return () => {
      mounted.current = false;
      controller.abort();
      clearTimeout(timer);
    };
  }, []);

  const flashNotice = (msg: string) => {
    setNotice(msg);
    setTimeout(() => {
      if (mounted.current) setNotice((curr) => (curr === msg ? '' : curr));
    }, 3000);
  };

  const handleToggle = async (checked: boolean) => {
    if (isBusy) return;
    setBusy(true);
    setError('');
    setNotice('');
    try {
      const rsp = await api.runAction(checked ? 'start' : 'stop');
      if (!mounted.current) return;
      if (rsp.code !== 0) {
        setError(rsp.msg || t('wireguard.failed'));
      } else {
        await refreshStatus();
      }
    } catch {
      if (mounted.current) setError(t('wireguard.failed'));
    } finally {
      if (mounted.current) setBusy(false);
    }
  };

  const handleReresolve = async () => {
    if (isBusy) return;
    setBusy(true);
    setError('');
    try {
      const rsp = await api.runAction('reresolve');
      if (!mounted.current) return;
      if (rsp.code !== 0) {
        setError(rsp.msg || t('wireguard.failed'));
      } else {
        await refreshStatus();
        flashNotice(t('wireguard.reresolved'));
      }
    } catch {
      if (mounted.current) setError(t('wireguard.failed'));
    } finally {
      if (mounted.current) setBusy(false);
    }
  };

  const openEditor = async () => {
    if (editorOpen) {
      setEditorOpen(false);
      return;
    }
    setError('');
    try {
      const rsp = await api.getConfig();
      if (!mounted.current) return;
      if (rsp.code === 0) {
        setConfigText((rsp.data as { config?: string })?.config ?? '');
        setEditorOpen(true);
      } else {
        setError(rsp.msg || t('wireguard.failed'));
      }
    } catch {
      if (mounted.current) setError(t('wireguard.failed'));
    }
  };

  const handleFileChange = (event: ChangeEvent<HTMLInputElement>) => {
    const file = event.target.files?.[0];
    event.target.value = '';
    if (!file) return;
    const reader = new FileReader();
    reader.onload = () => {
      if (!mounted.current) return;
      setConfigText(String(reader.result ?? ''));
      setEditorOpen(true);
      flashNotice(t('wireguard.loadedFile'));
    };
    reader.readAsText(file);
  };

  const handleSaveConfig = async () => {
    if (saving) return;
    setSaving(true);
    setError('');
    try {
      const rsp = await api.setConfig(configText, true);
      if (!mounted.current) return;
      if (rsp.code !== 0) {
        setError(rsp.msg || t('wireguard.failed'));
      } else {
        setEditorOpen(false);
        await refreshStatus();
        flashNotice(t('wireguard.saved'));
      }
    } catch {
      if (mounted.current) setError(t('wireguard.failed'));
    } finally {
      if (mounted.current) setSaving(false);
    }
  };

  const handleCopyKey = async () => {
    if (!status?.publicKey) return;
    try {
      await navigator.clipboard.writeText(status.publicKey);
      setCopied(true);
      setTimeout(() => {
        if (mounted.current) setCopied(false);
      }, 1800);
    } catch {
      // ignore clipboard errors on non-HTTPS origins
    }
  };

  const handshake = formatHandshake(status?.latestHandshake ?? 0);
  const endpointText = (() => {
    if (!status) return '—';
    const cfg = status.configuredEndpoint;
    const res = status.resolvedEndpoint;
    if (cfg && res && cfg !== res) return `${cfg} (${res.split(':')[0]})`;
    return res || cfg || '—';
  })();

  return (
    <>
      <div className="flex items-center justify-between gap-3">
        <div className="flex min-w-0 items-center gap-2.5">
          <ButtonBase
            aria-label={t('settings.back')}
            disabled={isBusy}
            onClick={onBack}
            className="flex size-6 shrink-0 items-center justify-center rounded-lg text-neutral-400 enabled:hover:bg-neutral-800 enabled:hover:text-neutral-100"
          >
            <ChevronLeftIcon size={18} />
          </ButtonBase>
          <span
            className="hidden size-6 shrink-0 items-center justify-center rounded-lg border border-neutral-700/70 bg-neutral-800/60 text-neutral-200 min-[400px]:flex"
            aria-hidden="true"
          >
            <ShieldIcon size={15} />
          </span>
          <span className="min-w-0 truncate text-base font-bold text-neutral-100">WireGuard</span>
          {status && (
            <span
              className={
                status.running
                  ? 'rounded-full border border-emerald-500/30 bg-emerald-500/15 px-2 py-0.5 text-[11px] font-semibold text-emerald-400'
                  : 'rounded-full border border-neutral-600/40 bg-neutral-700/30 px-2 py-0.5 text-[11px] font-semibold text-neutral-400'
              }
            >
              {status.running ? t('wireguard.connected') : t('wireguard.disconnected')}
            </span>
          )}
        </div>
        {status?.backend && (
          <span className="shrink-0 font-mono text-[11px] text-neutral-500">{status.backend}</span>
        )}
      </div>

      <Divider className="my-3 opacity-50" />

      <div className="space-y-4">
        {error && (
          <Alert type="error" showIcon closable message={error} onClose={() => setError('')} />
        )}
        {notice && (
          <Alert type="success" showIcon closable message={notice} onClose={() => setNotice('')} />
        )}

        {!status ? (
          <div className="flex justify-center py-10">
            <Spin />
          </div>
        ) : !status.installed ? (
          <Alert type="warning" showIcon message={t('wireguard.notInstalled')} />
        ) : (
          <>
            {/* Enable WireGuard Tunnel (no description) */}
            <div className="flex items-center justify-between gap-4">
              <span className="text-sm font-medium text-neutral-100">{t('wireguard.enable')}</span>
              <Switch
                checked={status.running}
                loading={busy}
                disabled={isBusy || (!status.configured && !status.running)}
                onChange={(checked) => void handleToggle(checked)}
              />
            </div>

            {/* Import/edit bar (no description) */}
            <div className="flex flex-wrap items-center justify-between gap-3 rounded-xl border border-dashed border-sky-400/40 bg-sky-500/[0.07] px-3.5 py-2.5">
              <span className="text-sm font-semibold text-neutral-100">
                {t('wireguard.importEdit')}
              </span>
              <div className="flex items-center gap-2">
                <input
                  ref={fileInputRef}
                  type="file"
                  accept=".conf,text/plain"
                  className="hidden"
                  onChange={handleFileChange}
                />
                <Button
                  type="primary"
                  size="small"
                  icon={<UploadIcon size={13} />}
                  disabled={isBusy}
                  onClick={() => fileInputRef.current?.click()}
                >
                  {t('wireguard.importConf')}
                </Button>
                <Button size="small" disabled={isBusy} onClick={() => void openEditor()}>
                  {t('wireguard.editRaw')}
                </Button>
              </div>
            </div>

            {/* Collapsible Config Editor */}
            {editorOpen && (
              <div className="space-y-2.5 rounded-xl border border-neutral-700/60 bg-neutral-900/70 p-3">
                <Input.TextArea
                  rows={8}
                  spellCheck={false}
                  className="font-mono text-xs"
                  value={configText}
                  onChange={(e) => setConfigText(e.target.value)}
                />
                <div className="flex justify-end gap-2">
                  <Button size="small" disabled={saving} onClick={() => setEditorOpen(false)}>
                    {t('wireguard.cancel')}
                  </Button>
                  <Button
                    type="primary"
                    size="small"
                    loading={saving}
                    onClick={() => void handleSaveConfig()}
                  >
                    {t('wireguard.saveApply')}
                  </Button>
                </div>
              </div>
            )}

            {/* Tunnel Info Card */}
            <div className="space-y-3 rounded-xl border border-neutral-700/60 bg-neutral-900/50 p-3.5">
              <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
                <div className="min-w-0">
                  <div className="text-[11px] text-neutral-400">{t('wireguard.interfaceIp')}</div>
                  <div className="truncate font-mono text-xs text-neutral-100">
                    {status.interface} • {status.address || '—'}
                  </div>
                </div>
                <div className="min-w-0">
                  <div className="text-[11px] text-neutral-400">
                    {t('wireguard.latestHandshake')}
                  </div>
                  <div
                    className={`truncate font-mono text-xs ${
                      handshake.fresh ? 'text-emerald-400' : 'text-neutral-300'
                    }`}
                  >
                    {handshake.label}
                  </div>
                </div>
                <div className="min-w-0">
                  <div className="text-[11px] text-neutral-400">{t('wireguard.endpoint')}</div>
                  <div className="truncate font-mono text-xs text-neutral-100" title={endpointText}>
                    {endpointText}
                  </div>
                </div>
                <div className="min-w-0">
                  <div className="text-[11px] text-neutral-400">{t('wireguard.transfer')}</div>
                  <div className="truncate font-mono text-xs text-neutral-100">
                    {formatBytes(status.transferRx)} / {formatBytes(status.transferTx)}
                  </div>
                </div>
              </div>

              {status.publicKey && (
                <div>
                  <div className="mb-1 text-[11px] text-neutral-400">
                    {t('wireguard.publicKey')}
                  </div>
                  <div className="flex items-center gap-2 rounded-lg border border-neutral-700/60 bg-neutral-950/70 px-2.5 py-1.5">
                    <span className="min-w-0 flex-1 truncate font-mono text-xs text-sky-300">
                      {status.publicKey}
                    </span>
                    <Button
                      size="small"
                      icon={copied ? <CheckIcon size={12} /> : <CopyIcon size={12} />}
                      onClick={() => void handleCopyKey()}
                    >
                      {copied ? t('wireguard.copied') : t('wireguard.copy')}
                    </Button>
                  </div>
                </div>
              )}
            </div>

            {/* Dedicated DDNS Endpoint row (no description) */}
            <div className="flex items-center justify-between gap-4">
              <span className="text-sm font-medium text-neutral-100">
                {t('wireguard.ddnsEndpoint')}
              </span>
              <Button
                size="small"
                icon={<RefreshCwIcon size={13} />}
                disabled={isBusy || !status.running}
                onClick={() => void handleReresolve()}
              >
                {t('wireguard.reresolve')}
              </Button>
            </div>
          </>
        )}
      </div>
    </>
  );
};
