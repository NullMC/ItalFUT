-- In-app notifications: actions waiting for the person who is signed in.
-- * Superadmin (public.platform_admins): open support requests (requests about a minor
--   are urgent), module requests to evaluate, one-day tournaments activated by hand
--   without a publication time (their 48-hour window would never start).
-- * Owner or admin of a tournament: one-day tournament to publish (event day reached),
--   48-hour window about to close, campaign/season tournament still in draft, plan about
--   to expire or expired, tournament suspended.
-- * Every signed-in user: contact details to complete, replies to their own requests.
-- Notifications are computed live from the data: nothing is stored and an item disappears
-- by itself as soon as the step is done. No email or push is ever sent.
-- Run after 202611110001_organizer_contacts.sql. Safe to run more than once.
begin;

create or replace function public.my_notifications()
returns jsonb language plpgsql stable security definer set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_today date := private.rome_today();
  v_items jsonb := '[]'::jsonb;
  v_n integer;
  v_at timestamptz;
begin
  if v_user is null then return '[]'::jsonb; end if;

  -- Superadmin -----------------------------------------------------------------------------
  if private.is_platform_admin() then
    for v_at, v_n in
      select r.created_at, 0 from public.support_requests r where r.status = 'open' and r.kind = 'minor' order by r.created_at
    loop
      v_items := v_items || jsonb_build_object(
        'id', 'p:minor:' || extract(epoch from v_at)::bigint, 'level', 'urgent', 'scope', 'platform',
        'title', 'Richiesta sui dati di un minore',
        'body', 'Da gestire con priorità nella coda delle richieste.',
        'href', '/admin/support_requests', 'at', v_at);
    end loop;

    select count(*), max(r.created_at) into v_n, v_at from public.support_requests r where r.status = 'open' and r.kind <> 'minor';
    if v_n > 0 then
      v_items := v_items || jsonb_build_object(
        'id', 'p:support:' || v_n || ':' || extract(epoch from v_at)::bigint, 'level', 'action', 'scope', 'platform',
        'title', case when v_n = 1 then '1 richiesta di assistenza aperta' else v_n || ' richieste di assistenza aperte' end,
        'body', 'Rispondi dal campo “Risposta”: l’utente la legge nella pagina Account.',
        'href', '/admin/support_requests', 'at', v_at);
    end if;

    select count(*), max(u.created_at) into v_n, v_at from public.upgrade_requests u where u.status = 'pending';
    if v_n > 0 then
      v_items := v_items || jsonb_build_object(
        'id', 'p:upgrade:' || v_n || ':' || extract(epoch from v_at)::bigint, 'level', 'action', 'scope', 'platform',
        'title', case when v_n = 1 then '1 richiesta di moduli da valutare' else v_n || ' richieste di moduli da valutare' end,
        'body', 'Approva o rifiuta, poi attiva i moduli nella scheda “Moduli attivi”.',
        'href', '/admin/upgrade_requests', 'at', v_at);
    end if;

    v_items := v_items || coalesce((select jsonb_agg(jsonb_build_object(
        'id', 'p:event-nopub:' || t.id, 'level', 'action', 'scope', 'platform', 'tenant', t.name,
        'title', 'Torneo di un giorno attivo senza pubblicazione',
        'body', t.name || ': imposta “Pubblicato il” per far partire le 48 ore, altrimenti la console non si chiude.',
        'href', '/admin/tenants', 'at', t.created_at))
      from public.tenants t where t.kind = 'event' and t.status = 'active' and t.published_at is null), '[]'::jsonb);
  end if;

  -- Tournaments the user owns or administers ----------------------------------------------
  v_items := v_items || coalesce((select jsonb_agg(item) from (
    select case
      -- One-day tournament: the day has come and it is not published yet.
      when t.kind = 'event' and t.status = 'draft' and t.published_at is null and t.event_date <= v_today then jsonb_build_object(
        'id', 't:publish:' || t.id, 'level', 'action',
        'title', case when t.event_date = v_today then 'È il giorno del torneo: pubblicalo' else 'Torneo non ancora pubblicato' end,
        'body', case when t.event_date = v_today then 'Pubblica quando vuoi: da quel momento hai 48 ore per aggiornare risultati e dati.'
                     else 'La data del ' || to_char(t.event_date, 'DD/MM') || ' è passata: pubblicalo o cambia la data.' end,
        'href', '/console/' || t.slug, 'at', (t.event_date::timestamp at time zone 'Europe/Rome'))
      -- One-day tournament: tomorrow is the day.
      when t.kind = 'event' and t.status = 'draft' and t.published_at is null and t.event_date = v_today + 1 then jsonb_build_object(
        'id', 't:tomorrow:' || t.id, 'level', 'info',
        'title', 'Domani è il giorno del torneo',
        'body', 'Controlla squadre e calendario: domani potrai pubblicarlo.',
        'href', '/console/' || t.slug, 'at', ((t.event_date - 1)::timestamp at time zone 'Europe/Rome'))
      -- One-day tournament: the 48-hour window closes within 12 hours.
      when t.kind = 'event' and t.published_at is not null and now() < t.published_at + interval '48 hours'
           and now() > t.published_at + interval '36 hours' then jsonb_build_object(
        'id', 't:closing:' || t.id,
        'level', case when now() > t.published_at + interval '45 hours' then 'urgent' else 'action' end,
        'title', 'La console si chiude alle ' || to_char((t.published_at + interval '48 hours') at time zone 'Europe/Rome', 'HH24:MI'),
        'body', 'Aggiorna gli ultimi risultati entro il ' || to_char((t.published_at + interval '48 hours') at time zone 'Europe/Rome', 'DD/MM')
                || ': poi il sito resta online ma non si può più modificare.',
        'href', '/console/' || t.slug, 'at', t.published_at + interval '36 hours')
      -- Season / long tournament: draft, never paid.
      when t.kind = 'season' and t.status = 'draft'
           and not exists (select 1 from public.payments p where p.tenant_id = t.id and p.status in ('paid', 'refunded')) then jsonb_build_object(
        'id', 't:activate:' || t.id, 'level', 'action',
        'title', 'Torneo in bozza',
        'body', 'Scegli durata e moduli e completa il pagamento per pubblicare il sito.',
        'href', '/console/' || t.slug || '/modules', 'at', t.created_at)
      -- Season: paid before, no plan active any more.
      when t.kind = 'season' and t.status = 'active' and not private.plan_active(t.id) then jsonb_build_object(
        'id', 't:expired:' || t.id, 'level', 'urgent',
        'title', 'Piano scaduto',
        'body', 'Il sito è visibile solo allo staff finché non rinnovi il piano.',
        'href', '/console/' || t.slug || '/modules',
        'at', (select max(s.period_end) from public.subscriptions s where s.tenant_id = t.id))
      -- Season: plan expires within 7 days.
      when t.kind = 'season' and t.status = 'active' and exists (
             select 1 from public.subscriptions s where s.tenant_id = t.id and s.status = 'active'
               and s.period_end > now() and s.period_end <= now() + interval '7 days')
           and not exists (
             select 1 from public.subscriptions s where s.tenant_id = t.id and s.status = 'active' and s.period_end > now() + interval '7 days') then jsonb_build_object(
        'id', 't:expiring:' || t.id, 'level', 'action',
        'title', 'Il piano scade il ' || to_char((select max(s.period_end) from public.subscriptions s where s.tenant_id = t.id and s.status = 'active') at time zone 'Europe/Rome', 'DD/MM'),
        'body', 'Rinnova per tenere il sito online: il nuovo periodo parte dalla scadenza.',
        'href', '/console/' || t.slug || '/modules',
        'at', (select max(s.period_end) from public.subscriptions s where s.tenant_id = t.id and s.status = 'active') - interval '7 days')
      -- Suspended by the platform.
      when t.status = 'suspended' then jsonb_build_object(
        'id', 't:suspended:' || t.id, 'level', 'urgent',
        'title', 'Torneo sospeso',
        'body', 'Il sito non è visibile. Scrivi all’assistenza per sapere come riattivarlo.',
        'href', '/contatti', 'at', null)
      end || jsonb_build_object('scope', 'tenant', 'tenant', t.name) as item
    from public.tenants t
    join public.tenant_members m on m.tenant_id = t.id and m.user_id = v_user and m.role in ('owner', 'admin')
  ) x where x.item ? 'id'), '[]'::jsonb);

  -- The user's own account -----------------------------------------------------------------
  if not private.contact_complete(v_user) and not private.is_platform_admin() then
    v_items := v_items || jsonb_build_object(
      'id', 'a:contact', 'level', case when exists (select 1 from public.tenant_members m where m.user_id = v_user and m.role in ('owner', 'admin')) then 'action' else 'info' end,
      'scope', 'account', 'title', 'Completa i tuoi recapiti',
      'body', 'Nome e cognome, email e telefono servono per creare o attivare un torneo. Li vedi solo tu e l’assistenza.',
      'href', '/account#recapiti', 'at', (select u.created_at from auth.users u where u.id = v_user));
  end if;

  v_items := v_items || coalesce((select jsonb_agg(jsonb_build_object(
      'id', 'a:reply:' || r.id, 'level', 'info', 'scope', 'account',
      'title', 'Risposta alla tua richiesta',
      'body', left(r.reply, 140),
      'href', '/account#richieste', 'at', r.answered_at) order by r.answered_at desc)
    from public.support_requests r
    where r.user_id = v_user and r.status = 'answered' and r.reply is not null and r.answered_at > now() - interval '30 days'), '[]'::jsonb);

  -- Most important first, then most recent.
  return coalesce((select jsonb_agg(e order by case e ->> 'level' when 'urgent' then 0 when 'action' then 1 else 2 end, (e ->> 'at') desc nulls last)
    from jsonb_array_elements(v_items) e), '[]'::jsonb);
end;
$$;
revoke all on function public.my_notifications() from public, anon;
grant execute on function public.my_notifications() to authenticated;

commit;
