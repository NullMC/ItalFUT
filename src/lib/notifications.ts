/*
 * In-app notifications: the steps waiting for the signed-in person (superadmin queues,
 * tournaments to publish or activate, plans expiring, contact details to complete).
 * They are computed live by public.my_notifications(): an item disappears as soon as the
 * step is done. "Seen" is remembered per browser, only to highlight what is new.
 */
import { useCallback, useEffect, useRef, useState } from 'react';
import { useLocation } from 'react-router-dom';
import { client } from './supabase';

export type NoticeLevel = 'urgent' | 'action' | 'info';
export type Notice = {
  id: string; level: NoticeLevel; scope: 'platform' | 'tenant' | 'account';
  title: string; body: string; href: string; at: string | null; tenant?: string;
};

const SEEN_KEY = 'italfut_notifications_seen';
const POLL_MS = 60_000;

function readSeen(): string[] {
  try { const v = JSON.parse(localStorage.getItem(SEEN_KEY) ?? '[]'); return Array.isArray(v) ? v.filter(x => typeof x === 'string') : []; }
  catch { return []; }
}
function writeSeen(ids: string[]) {
  try { localStorage.setItem(SEEN_KEY, JSON.stringify(ids.slice(-300))); } catch { /* storage unavailable: everything stays "new" */ }
}

export function useNotifications(enabled: boolean) {
  const [items, setItems] = useState<Notice[] | null>(null);
  // False when the database has no my_notifications() yet (migration not applied): the bell hides.
  const [available, setAvailable] = useState(true);
  const [seen, setSeen] = useState<string[]>(readSeen);
  const { pathname } = useLocation();
  const busy = useRef(false);

  const load = useCallback(async () => {
    if (!enabled || busy.current) return;
    busy.current = true;
    try {
      const { data, error } = await client().rpc('my_notifications');
      if (error) {
        if (error.code === 'PGRST202' || error.code === '42883' || /my_notifications/i.test(error.message)) setAvailable(false);
        return;
      }
      setAvailable(true);
      setItems(Array.isArray(data) ? data as Notice[] : []);
    } catch { /* offline: keep the last list */ }
    finally { busy.current = false; }
  }, [enabled]);

  useEffect(() => {
    if (!enabled) { setItems(null); return; }
    void load();
    const timer = window.setInterval(() => { if (document.visibilityState === 'visible') void load(); }, POLL_MS);
    const onFocus = () => void load();
    window.addEventListener('focus', onFocus);
    document.addEventListener('visibilitychange', onFocus);
    return () => { window.clearInterval(timer); window.removeEventListener('focus', onFocus); document.removeEventListener('visibilitychange', onFocus); };
  }, [enabled, load]);
  // A step done on another page (publish, pay, save contacts) should clear its item quickly.
  useEffect(() => { if (enabled) void load(); }, [pathname, enabled, load]);

  const markSeen = useCallback(() => {
    if (!items?.length) return;
    const current = new Set(items.map(item => item.id));
    const next = [...new Set([...seen.filter(id => !current.has(id)), ...current])];
    setSeen(next); writeSeen(next);
  }, [items, seen]);

  const list = items ?? [];
  const unseen = list.filter(item => !seen.includes(item.id));
  return {
    items, available, reload: load, markSeen,
    pending: list.filter(item => item.level !== 'info').length,
    urgent: list.some(item => item.level === 'urgent'),
    unseenIds: new Set(unseen.map(item => item.id)),
    unseenCount: unseen.length,
  };
}

const rtf = new Intl.RelativeTimeFormat('it', { numeric: 'auto' });
/** "2 ore fa", "ieri", "tra 3 giorni". */
export function relativeTime(iso: string | null | undefined, now = Date.now()) {
  if (!iso) return '';
  const diff = (new Date(iso).getTime() - now) / 1000;
  if (Number.isNaN(diff)) return '';
  const abs = Math.abs(diff);
  if (abs < 60) return 'adesso';
  if (abs < 3600) return rtf.format(Math.round(diff / 60), 'minute');
  if (abs < 86400) return rtf.format(Math.round(diff / 3600), 'hour');
  if (abs < 86400 * 30) return rtf.format(Math.round(diff / 86400), 'day');
  return new Intl.DateTimeFormat('it-IT', { day: 'numeric', month: 'short' }).format(new Date(iso));
}
