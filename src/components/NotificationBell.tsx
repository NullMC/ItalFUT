/** Bell in the navbar with the steps waiting for the signed-in person (see lib/notifications). */
import { useId, useState } from 'react';
import { Link as RouterLink } from 'react-router-dom';
import { Badge, IconButton, Popover, Tooltip } from '@mui/material';
import NotificationsNoneRoundedIcon from '@mui/icons-material/NotificationsNoneRounded';
import NotificationsActiveRoundedIcon from '@mui/icons-material/NotificationsActiveRounded';
import PriorityHighRoundedIcon from '@mui/icons-material/PriorityHighRounded';
import TaskAltRoundedIcon from '@mui/icons-material/TaskAltRounded';
import InfoOutlinedIcon from '@mui/icons-material/InfoOutlined';
import ChevronRightRoundedIcon from '@mui/icons-material/ChevronRightRounded';
import CheckCircleOutlineRoundedIcon from '@mui/icons-material/CheckCircleOutlineRounded';
import { relativeTime, useNotifications, type Notice } from '../lib/notifications';

const LEVEL_ICON = { urgent: <PriorityHighRoundedIcon />, action: <TaskAltRoundedIcon />, info: <InfoOutlinedIcon /> };
const LEVEL_LABEL = { urgent: 'Urgente', action: 'Da fare', info: 'Avviso' };
const SCOPE_LABEL = { platform: 'Piattaforma', account: 'Account' };

export function NotificationBell() {
  const { items, available, pending, urgent, unseenIds, unseenCount, markSeen } = useNotifications(true);
  const [anchor, setAnchor] = useState<HTMLElement | null>(null);
  const panelId = useId();
  if (!available) return null;
  const list = items ?? [];
  const open = Boolean(anchor);
  // Items count as seen once the panel is closed, so "Nuova" stays visible while reading.
  const close = () => { setAnchor(null); markSeen(); };
  const label = pending ? `Notifiche: ${pending} ${pending === 1 ? 'azione' : 'azioni'} in sospeso` : unseenCount ? `Notifiche: ${unseenCount} ${unseenCount === 1 ? 'nuova' : 'nuove'}` : 'Notifiche';

  return <>
    <Tooltip title={open ? '' : label}>
      <IconButton className={'notif-bell' + (urgent ? ' is-urgent' : '')} aria-label={label} aria-haspopup="dialog" aria-expanded={open} aria-controls={open ? panelId : undefined}
        onClick={event => setAnchor(event.currentTarget)}>
        <Badge badgeContent={pending || undefined} variant={!pending && unseenCount ? 'dot' : 'standard'} invisible={!pending && !unseenCount} max={99}
          classes={{ badge: 'notif-bell__badge' + (urgent ? ' is-urgent' : '') }} overlap="circular">
          {pending || unseenCount ? <NotificationsActiveRoundedIcon /> : <NotificationsNoneRoundedIcon />}
        </Badge>
      </IconButton>
    </Tooltip>
    <Popover id={panelId} open={open} anchorEl={anchor} onClose={close}
      anchorOrigin={{ vertical: 'bottom', horizontal: 'right' }} transformOrigin={{ vertical: 'top', horizontal: 'right' }}
      slotProps={{ paper: { className: 'notif-panel glass', role: 'dialog', 'aria-label': 'Notifiche' } }}>
      <header className="notif-panel__head">
        <b>Notifiche</b>
        <span>{pending ? `${pending} ${pending === 1 ? 'azione' : 'azioni'} in sospeso` : list.length ? 'Nessuna azione urgente' : 'Tutto in ordine'}</span>
      </header>
      {items === null ? <p className="notif-panel__empty">Caricamento…</p>
        : list.length === 0 ? <div className="notif-panel__empty"><CheckCircleOutlineRoundedIcon /><span>Nessuna azione in sospeso. Quando c’è qualcosa da fare lo trovi qui.</span></div>
        : <ul className="notif-list">{list.map(item => <NoticeRow key={item.id} item={item} isNew={unseenIds.has(item.id)} onOpen={close} />)}</ul>}
    </Popover>
  </>;
}

function NoticeRow({ item, isNew, onOpen }: { item: Notice; isNew: boolean; onOpen: () => void }) {
  const where = item.scope === 'tenant' ? item.tenant : SCOPE_LABEL[item.scope];
  return <li>
    <RouterLink to={item.href} className={'notif is-' + item.level} onClick={onOpen}>
      <span className="notif__icon" aria-hidden="true">{LEVEL_ICON[item.level]}</span>
      <span className="notif__text">
        <span className="notif__meta"><em>{LEVEL_LABEL[item.level]}</em>{where && <> · {where}</>}{item.at && <> · {relativeTime(item.at)}</>}{isNew && <i className="notif__new">Nuova</i>}</span>
        <b>{item.title}</b>
        <small>{item.body}</small>
      </span>
      <ChevronRightRoundedIcon className="notif__go" aria-hidden="true" />
    </RouterLink>
  </li>;
}
