-- =============================================================================
-- Solea Door — contrôle d'accès FlowIT (lecteur ESP32 en Bluetooth, badges NTAG 424 DNA)
--
-- La porte n'a pas Internet : le téléphone du résident sert de relais.
--   * Le serveur signe (HMAC-SHA256, clé propre à chaque porte) tout ce que la porte doit croire :
--     liste des badges, clés révoquées, heure. Un téléphone transporte ces messages sans
--     pouvoir les modifier.
--   * La porte signe son historique ; le serveur vérifie la signature avant de l'enregistrer.
--   * Chaque utilisateur reçoit une « clé virtuelle » limitée dans le temps (7 jours au plus,
--     renouvelée dès que l'appli est en ligne). La porte la vérifie hors ligne.
--
--   door_doors        : portes d'une maison (résidence) Solea
--   door_secrets      : clé secrète de chaque porte (jamais lisible par l'appli, sauf une fois
--                       à l'installation, par le propriétaire ou un administrateur)
--   door_home_secrets : clé maître des badges d'une maison (diversifiée par badge dans la porte)
--   door_access       : droit d'un utilisateur sur une porte (= une clé virtuelle, « kid »)
--   door_cards        : badges NTAG 424 DNA enrôlés
--   door_events       : historique remonté par les téléphones, signé par la porte
--
-- Formats signés (texte, lignes séparées par \n, dernière ligne « MAC|<hex> ») : voir
-- door_firmware/PROTOCOLE.md.
-- =============================================================================

create extension if not exists pgcrypto;

-- -----------------------------------------------------------------------------
-- Tables
-- -----------------------------------------------------------------------------
create table if not exists public.door_doors (
  id             uuid primary key default gen_random_uuid(),
  home_id        uuid not null references public.homes (id) on delete cascade,
  name           text not null check (length(trim(name)) between 1 and 80),
  door_uid       text not null unique default upper(encode(gen_random_bytes(4), 'hex')),
  config_version bigint not null default 1,
  paired_at      timestamptz,
  fw_version     text,
  last_sync_at   timestamptz,
  last_event_seq bigint not null default 0,
  created_at     timestamptz not null default now()
);
create index if not exists door_doors_home_idx on public.door_doors (home_id);

create table if not exists public.door_secrets (
  door_id  uuid primary key references public.door_doors (id) on delete cascade,
  door_key bytea not null default gen_random_bytes(32)
);

create table if not exists public.door_home_secrets (
  home_id  uuid primary key references public.homes (id) on delete cascade,
  card_key bytea not null default gen_random_bytes(16)
);

create table if not exists public.door_access (
  id          bigint generated always as identity primary key,   -- « kid » côté porte
  door_id     uuid not null references public.door_doors (id) on delete cascade,
  user_id     uuid not null references public.profiles (id) on delete cascade,
  label       text,
  valid_from  timestamptz not null default now(),
  valid_to    timestamptz,                                         -- null = sans fin
  revoked_at  timestamptz,
  created_by  uuid references public.profiles (id) on delete set null,
  created_at  timestamptz not null default now(),
  check (valid_to is null or valid_to > valid_from)
);
create index if not exists door_access_door_idx on public.door_access (door_id);
create index if not exists door_access_user_idx on public.door_access (user_id);
create unique index if not exists door_access_active_uniq
  on public.door_access (door_id, user_id) where revoked_at is null;

create table if not exists public.door_cards (
  id          uuid primary key default gen_random_uuid(),
  home_id     uuid not null references public.homes (id) on delete cascade,
  door_id     uuid references public.door_doors (id) on delete cascade,  -- null = toutes les portes
  card_uid    text not null check (card_uid ~ '^[0-9A-F]{14}$'),
  label       text,
  holder_id   uuid references public.profiles (id) on delete set null,
  revoked_at  timestamptz,
  created_by  uuid references public.profiles (id) on delete set null,
  created_at  timestamptz not null default now()
);
create index if not exists door_cards_home_idx on public.door_cards (home_id);
create unique index if not exists door_cards_active_uniq
  on public.door_cards (home_id, card_uid) where revoked_at is null;

create table if not exists public.door_events (
  id          bigint generated always as identity primary key,
  door_id     uuid not null references public.door_doors (id) on delete cascade,
  home_id     uuid not null references public.homes (id) on delete cascade,
  seq         bigint not null,
  happened_at timestamptz,          -- null si la porte ne connaissait pas l'heure
  kind        text not null,        -- open_key, open_card, open_button, deny_*, enroll, boot…
  ref         text,                 -- kid ou UID du badge
  user_id     uuid references public.profiles (id) on delete set null,
  card_id     uuid references public.door_cards (id) on delete set null,
  relayed_by  uuid references public.profiles (id) on delete set null,
  received_at timestamptz not null default now(),
  unique (door_id, seq)
);
create index if not exists door_events_door_idx on public.door_events (door_id, seq desc);

-- -----------------------------------------------------------------------------
-- Droits d'accès en lecture (RLS)
-- -----------------------------------------------------------------------------
alter table public.door_doors        enable row level security;
alter table public.door_secrets      enable row level security;
alter table public.door_home_secrets enable row level security;
alter table public.door_access       enable row level security;
alter table public.door_cards        enable row level security;
alter table public.door_events       enable row level security;

-- Secrets : aucune lecture ni écriture par l'appli.
revoke all on public.door_secrets, public.door_home_secrets from anon, authenticated;
-- Écritures : uniquement par les fonctions ci-dessous.
revoke insert, update, delete on public.door_doors, public.door_access, public.door_cards, public.door_events
  from anon, authenticated;

-- Accès valide d'un utilisateur à une porte (membre de la maison, droit non révoqué, dans les dates)
create or replace function public.door_has_access(p_door_id uuid, p_user uuid default auth.uid())
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1
    from public.door_access a
    join public.door_doors d on d.id = a.door_id
    join public.home_members m on m.home_id = d.home_id and m.user_id = a.user_id
    where a.door_id = p_door_id and a.user_id = p_user
      and a.revoked_at is null
      and a.valid_from <= now() + interval '1 day'
      and (a.valid_to is null or a.valid_to > now())
      and (m.expires_at is null or m.expires_at > now())
  )
$$;

drop policy if exists door_doors_select on public.door_doors;
create policy door_doors_select on public.door_doors for select to authenticated
  using (public.is_home_manager(home_id) or public.door_has_access(id));

drop policy if exists door_access_select on public.door_access;
create policy door_access_select on public.door_access for select to authenticated
  using (user_id = auth.uid() or public.is_home_manager((select d.home_id from public.door_doors d where d.id = door_id)));

drop policy if exists door_cards_select on public.door_cards;
create policy door_cards_select on public.door_cards for select to authenticated
  using (public.is_home_manager(home_id) or holder_id = auth.uid());

drop policy if exists door_events_select on public.door_events;
create policy door_events_select on public.door_events for select to authenticated
  using (public.is_home_manager(home_id) or user_id = auth.uid());

-- -----------------------------------------------------------------------------
-- Outils internes
-- -----------------------------------------------------------------------------
create or replace function public.door_hmac(p_key bytea, p_text text)
returns text language sql immutable set search_path = public, extensions, pg_temp as $$
  select encode(hmac(convert_to(p_text, 'UTF8'), p_key, 'sha256'), 'hex')
$$;
revoke execute on function public.door_hmac(bytea, text) from public, anon, authenticated;

create or replace function public.door_random_key()
returns bytea language sql volatile set search_path = public, extensions, pg_temp as $$
  select gen_random_bytes(32)
$$;
revoke execute on function public.door_random_key() from public, anon, authenticated;

create or replace function public.door_epoch(p_ts timestamptz)
returns bigint language sql immutable set search_path = '' as $$
  select floor(extract(epoch from p_ts))::bigint
$$;

-- Toute modification des droits ou des badges change la version de configuration :
-- la porte refuse ensuite toute liste plus ancienne que celle qu'elle a déjà.
create or replace function public.door_bump_version()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_door uuid;
  v_home uuid;
begin
  if tg_table_name = 'door_access' then
    v_door := coalesce(new.door_id, old.door_id);
    update public.door_doors set config_version = config_version + 1 where id = v_door;
  else
    v_door := coalesce(new.door_id, old.door_id);
    v_home := coalesce(new.home_id, old.home_id);
    update public.door_doors set config_version = config_version + 1
      where (v_door is not null and id = v_door) or (v_door is null and home_id = v_home);
  end if;
  return null;
end $$;

drop trigger if exists door_access_bump on public.door_access;
create trigger door_access_bump after insert or update or delete on public.door_access
  for each row execute function public.door_bump_version();
drop trigger if exists door_cards_bump on public.door_cards;
create trigger door_cards_bump after insert or update or delete on public.door_cards
  for each row execute function public.door_bump_version();

-- Un membre qui quitte la maison perd ses clés (révocation transmise aux portes).
create or replace function public.door_on_member_removed()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  update public.door_access a set revoked_at = now()
  from public.door_doors d
  where d.id = a.door_id and d.home_id = old.home_id and a.user_id = old.user_id and a.revoked_at is null;
  return old;
end $$;
drop trigger if exists door_member_removed on public.home_members;
create trigger door_member_removed after delete on public.home_members
  for each row execute function public.door_on_member_removed();

create or replace function public.door_require_manager(p_door_id uuid)
returns public.door_doors language plpgsql stable security definer set search_path = '' as $$
declare
  d public.door_doors;
begin
  select * into d from public.door_doors where id = p_door_id;
  if not found or not public.is_home_manager(d.home_id) then
    raise exception 'Réservé au propriétaire ou à un administrateur';
  end if;
  return d;
end $$;
revoke execute on function public.door_require_manager(uuid) from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- Portes : création et installation
-- -----------------------------------------------------------------------------
create or replace function public.door_create(p_home_id uuid, p_name text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_id uuid;
begin
  if not public.is_home_manager(p_home_id) then
    raise exception 'Réservé au propriétaire ou à un administrateur';
  end if;
  insert into public.door_doors (home_id, name) values (p_home_id, trim(p_name)) returning id into v_id;
  insert into public.door_secrets (door_id) values (v_id);
  insert into public.door_home_secrets (home_id) values (p_home_id) on conflict (home_id) do nothing;
  -- Le créateur reçoit sa clé
  insert into public.door_access (door_id, user_id, label, created_by)
  values (v_id, auth.uid(), 'Installateur', auth.uid());
  perform public.log_event(p_home_id, 'config_changed', null, null, 'door_created',
    jsonb_build_object('door_id', v_id, 'name', p_name));
  return v_id;
end $$;

-- Message d'installation, transmis UNE fois à la porte neuve en Bluetooth.
-- Disponible tant que la porte n'est pas marquée installée.
create or replace function public.door_setup_payload(p_door_id uuid)
returns text language plpgsql security definer set search_path = '' as $$
declare
  d public.door_doors;
  k bytea;
  c bytea;
begin
  d := public.door_require_manager(p_door_id);
  if d.paired_at is not null then
    raise exception 'Porte déjà installée : la réinitialiser d''abord';
  end if;
  select door_key into k from public.door_secrets where door_id = d.id;
  select card_key into c from public.door_home_secrets where home_id = d.home_id;
  perform public.log_event(d.home_id, 'config_changed', null, null, 'door_setup_key_read',
    jsonb_build_object('door_id', d.id));
  return 'SETUP|' || d.door_uid || '|' || encode(k, 'hex') || '|' || encode(c, 'hex') || '|'
         || public.door_epoch(now());
end $$;

create or replace function public.door_mark_paired(p_door_id uuid, p_fw text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  d public.door_doors;
begin
  d := public.door_require_manager(p_door_id);
  update public.door_doors set paired_at = now(), fw_version = left(p_fw, 30) where id = d.id;
  perform public.log_event(d.home_id, 'config_changed', null, null, 'door_paired',
    jsonb_build_object('door_id', d.id));
end $$;

-- Réinitialisation (porte remplacée ou remise à zéro) : nouvelle clé, ancienne porte inutilisable.
create or replace function public.door_reset(p_door_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  d public.door_doors;
begin
  d := public.door_require_manager(p_door_id);
  update public.door_secrets set door_key = public.door_random_key() where door_id = d.id;
  update public.door_doors set paired_at = null, last_event_seq = 0, config_version = config_version + 1
    where id = d.id;
  perform public.log_event(d.home_id, 'config_changed', null, null, 'door_reset',
    jsonb_build_object('door_id', d.id));
end $$;

-- -----------------------------------------------------------------------------
-- Clés virtuelles
-- -----------------------------------------------------------------------------
create or replace function public.door_grant(p_door_id uuid, p_user_id uuid, p_label text default null,
  p_valid_from timestamptz default null, p_valid_to timestamptz default null)
returns bigint language plpgsql security definer set search_path = '' as $$
declare
  d public.door_doors;
  v_id bigint;
begin
  d := public.door_require_manager(p_door_id);
  if not exists (select 1 from public.home_members where home_id = d.home_id and user_id = p_user_id) then
    raise exception 'Cette personne n''est pas membre de la résidence';
  end if;
  update public.door_access set revoked_at = now()
    where door_id = d.id and user_id = p_user_id and revoked_at is null;
  insert into public.door_access (door_id, user_id, label, valid_from, valid_to, created_by)
  values (d.id, p_user_id, nullif(trim(p_label), ''), coalesce(p_valid_from, now()), p_valid_to, auth.uid())
  returning id into v_id;
  perform public.log_event(d.home_id, 'config_changed', null, null, 'door_key_granted',
    jsonb_build_object('door_id', d.id, 'user_id', p_user_id, 'kid', v_id));
  return v_id;
end $$;

create or replace function public.door_revoke(p_access_id bigint)
returns void language plpgsql security definer set search_path = '' as $$
declare
  a public.door_access;
  d public.door_doors;
begin
  select * into a from public.door_access where id = p_access_id;
  if not found then raise exception 'Clé introuvable'; end if;
  d := public.door_require_manager(a.door_id);
  update public.door_access set revoked_at = now() where id = a.id and revoked_at is null;
  perform public.log_event(d.home_id, 'config_changed', null, null, 'door_key_revoked',
    jsonb_build_object('door_id', d.id, 'user_id', a.user_id, 'kid', a.id));
end $$;

-- Mes clés : valables 7 jours au plus, renouvelées à chaque ouverture de l'appli en ligne.
--   key = HMAC(clé porte, "KEY|kid|début|fin|rôle")   rôle : m = gestionnaire, u = utilisateur
create or replace function public.door_my_keys()
returns table (door_id uuid, door_name text, door_uid text, home_id uuid, kid bigint,
               valid_from bigint, valid_to bigint, role text, key text)
language plpgsql security definer set search_path = '' as $$
begin
  return query
  with k as (
    select d.id as d_id, d.name as d_name, d.door_uid as d_uid, d.home_id as h_id, a.id as a_id,
           public.door_epoch(a.valid_from) as f,
           public.door_epoch(least(coalesce(a.valid_to, 'infinity'::timestamptz), now() + interval '7 days')) as t,
           case when public.is_home_manager(d.home_id) then 'm' else 'u' end as r,
           s.door_key as dk
    from public.door_access a
    join public.door_doors d on d.id = a.door_id
    join public.door_secrets s on s.door_id = d.id
    where a.user_id = auth.uid() and public.door_has_access(d.id)
  )
  select k.d_id, k.d_name, k.d_uid, k.h_id, k.a_id, k.f, k.t, k.r,
         public.door_hmac(k.dk, 'KEY|' || k.a_id || '|' || k.f || '|' || k.t || '|' || k.r)
  from k
  order by k.d_name;
end $$;

-- -----------------------------------------------------------------------------
-- Badges
-- -----------------------------------------------------------------------------
create or replace function public.door_add_card(p_door_id uuid, p_card_uid text, p_label text default null,
  p_holder_id uuid default null, p_all_doors boolean default true)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  d public.door_doors;
  v_id uuid;
  v_uid text := upper(trim(p_card_uid));
begin
  d := public.door_require_manager(p_door_id);
  if p_holder_id is not null and not exists (
    select 1 from public.home_members where home_id = d.home_id and user_id = p_holder_id) then
    raise exception 'Cette personne n''est pas membre de la résidence';
  end if;
  insert into public.door_cards (home_id, door_id, card_uid, label, holder_id, created_by)
  values (d.home_id, case when p_all_doors then null else d.id end, v_uid, nullif(trim(p_label), ''),
          p_holder_id, auth.uid())
  on conflict (home_id, card_uid) where revoked_at is null do update
    set label = excluded.label, holder_id = excluded.holder_id, door_id = excluded.door_id
  returning id into v_id;
  perform public.log_event(d.home_id, 'config_changed', null, null, 'door_card_added',
    jsonb_build_object('card_id', v_id, 'uid', v_uid));
  return v_id;
end $$;

create or replace function public.door_revoke_card(p_card_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  c public.door_cards;
begin
  select * into c from public.door_cards where id = p_card_id;
  if not found or not public.is_home_manager(c.home_id) then
    raise exception 'Réservé au propriétaire ou à un administrateur';
  end if;
  update public.door_cards set revoked_at = now() where id = c.id and revoked_at is null;
  perform public.log_event(c.home_id, 'config_changed', null, null, 'door_card_revoked',
    jsonb_build_object('card_id', c.id, 'uid', c.card_uid));
end $$;

-- -----------------------------------------------------------------------------
-- Synchronisation relayée par le téléphone
-- -----------------------------------------------------------------------------
-- Liste signée pour la porte :
--   SYNC|<door_uid>|<version>|<heure>
--   C|<UID badge>        (badges autorisés)
--   R|<kid>              (clés révoquées encore dans leur période de validité)
--   MAC|<hmac de tout ce qui précède, sans le \n final>
create or replace function public.door_sync_payload(p_door_id uuid)
returns text language plpgsql security definer set search_path = '' as $$
declare
  d public.door_doors;
  k bytea;
  body text;
begin
  select * into d from public.door_doors where id = p_door_id;
  if not found or not (public.is_home_manager(d.home_id) or public.door_has_access(d.id)) then
    raise exception 'Accès refusé';
  end if;
  select door_key into k from public.door_secrets where door_id = d.id;
  body := 'SYNC|' || d.door_uid || '|' || d.config_version || '|' || public.door_epoch(now());
  body := body || coalesce((
    select string_agg(E'\nC|' || c.card_uid, '' order by c.card_uid)
    from public.door_cards c
    where c.home_id = d.home_id and c.revoked_at is null and (c.door_id is null or c.door_id = d.id)
  ), '');
  -- Clés à refuser : révoquées, ou dont le titulaire a perdu l'accès, tant qu'une clé
  -- virtuelle déjà distribuée (7 jours au plus) pourrait encore être présentée.
  body := body || coalesce((
    select string_agg(E'\nR|' || a.id, '' order by a.id)
    from public.door_access a
    where a.door_id = d.id
      and (a.revoked_at is not null or not public.door_has_access(d.id, a.user_id))
      and coalesce(a.revoked_at, now()) > now() - interval '8 days'
      and a.valid_from < now() + interval '1 day'
  ), '');
  update public.door_doors set last_sync_at = now() where id = d.id;
  return body || E'\nMAC|' || public.door_hmac(k, body);
end $$;

-- Historique signé par la porte :
--   LOG|<door_uid>|<dernier seq>
--   E|<seq>|<heure ou 0>|<type>|<référence>
--   MAC|<hmac>
-- Renvoie l'accusé de réception signé à transmettre à la porte : ACK|<seq>|<hmac>
create or replace function public.door_upload_log(p_door_id uuid, p_payload text)
returns text language plpgsql security definer set search_path = '' as $$
declare
  d public.door_doors;
  k bytea;
  pos int;
  body text;
  mac text;
  head text[];
  line text;
  f text[];
  v_last bigint;
  v_ts bigint;
  v_kind text;
  v_ref text;
  v_user uuid;
  v_card uuid;
begin
  select * into d from public.door_doors where id = p_door_id;
  if not found or not (public.is_home_manager(d.home_id) or public.door_has_access(d.id)) then
    raise exception 'Accès refusé';
  end if;
  select door_key into k from public.door_secrets where door_id = d.id;

  pos := position(E'\nMAC|' in p_payload);
  if pos = 0 then raise exception 'Historique sans signature'; end if;
  body := left(p_payload, pos - 1);
  mac := lower(trim(substr(p_payload, pos + 5)));
  if mac <> public.door_hmac(k, body) then
    raise exception 'Signature de l''historique invalide';
  end if;

  head := string_to_array(split_part(body, E'\n', 1), '|');
  if head[1] <> 'LOG' or head[2] <> d.door_uid then raise exception 'Historique d''une autre porte'; end if;
  v_last := head[3]::bigint;

  foreach line in array (string_to_array(body, E'\n'))[2:] loop
    f := string_to_array(line, '|');
    continue when f[1] <> 'E' or array_length(f, 1) < 4;
    v_ts := f[3]::bigint;
    v_kind := left(f[4], 30);
    v_ref := nullif(left(coalesce(f[5], ''), 40), '');
    v_user := null;
    v_card := null;
    if v_kind like '%key%' and v_ref ~ '^[0-9]+$' then
      select a.user_id into v_user from public.door_access a where a.id = v_ref::bigint and a.door_id = d.id;
    elsif v_kind like '%card%' or v_kind = 'enroll' then
      select c.id, c.holder_id into v_card, v_user from public.door_cards c
        where c.home_id = d.home_id and c.card_uid = v_ref order by c.revoked_at nulls first limit 1;
    end if;
    insert into public.door_events (door_id, home_id, seq, happened_at, kind, ref, user_id, card_id, relayed_by)
    values (d.id, d.home_id, f[2]::bigint, case when v_ts > 0 then to_timestamp(v_ts) end, v_kind, v_ref,
            v_user, v_card, auth.uid())
    on conflict (door_id, seq) do nothing;
  end loop;

  update public.door_doors set last_event_seq = greatest(last_event_seq, v_last) where id = d.id;
  return 'ACK|' || v_last || '|' || public.door_hmac(k, 'ACK|' || d.door_uid || '|' || v_last);
end $$;

-- Membres de la maison (pour choisir à qui donner une clé ou un badge)
create or replace function public.door_home_people(p_home_id uuid)
returns table (user_id uuid, display_name text, email text, role public.home_role)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_home_manager(p_home_id) then
    raise exception 'Réservé au propriétaire ou à un administrateur';
  end if;
  return query
  select m.user_id, p.display_name, u.email::text, m.role
  from public.home_members m
  join public.profiles p on p.id = m.user_id
  join auth.users u on u.id = m.user_id
  where m.home_id = p_home_id
  order by p.display_name;
end $$;

-- -----------------------------------------------------------------------------
-- Droits d'exécution
-- -----------------------------------------------------------------------------
revoke execute on function public.door_has_access(uuid, uuid) from public, anon;
revoke execute on function public.door_bump_version() from public, anon, authenticated;
revoke execute on function public.door_on_member_removed() from public, anon, authenticated;
do $$
declare
  f text;
begin
  foreach f in array array[
    'door_create(uuid, text)', 'door_setup_payload(uuid)', 'door_mark_paired(uuid, text)',
    'door_reset(uuid)', 'door_grant(uuid, uuid, text, timestamptz, timestamptz)', 'door_revoke(bigint)',
    'door_my_keys()', 'door_add_card(uuid, text, text, uuid, boolean)', 'door_revoke_card(uuid)',
    'door_sync_payload(uuid)', 'door_upload_log(uuid, text)', 'door_home_people(uuid)'] loop
    execute format('revoke execute on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;
grant execute on function public.door_has_access(uuid, uuid) to authenticated;
