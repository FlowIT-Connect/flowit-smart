\set ON_ERROR_STOP 1
\set QUIET 1
-- Solea Door (migration 20261221000000_solea_door.sql)
create or replace function pg_temp.as_user(u text) returns void language plpgsql as $$
begin
  execute 'reset role';
  perform set_config('request.jwt.claim.sub', u, false);
  perform set_config('request.jwt.claim.role', 'authenticated', false);
  execute 'set role authenticated';
end $$;
create or replace function pg_temp.check(ok boolean, label text) returns void language plpgsql as $$
begin
  if not ok then raise exception 'ÉCHEC: %', label; end if;
  raise notice 'OK: %', label;
end $$;
create or replace function pg_temp.err(q text) returns text language plpgsql as $$
begin
  execute q;
  return 'aucune erreur';
exception when others then return sqlerrm;
end $$;
grant execute on all functions in schema pg_temp to public;

-- Propriétaire O, administrateur A, résident R, autre personne X (autre maison)
insert into auth.users (id, email) values
 ('00000000-0000-0000-0000-00000000dd01','o@door.dz'),
 ('00000000-0000-0000-0000-00000000dd02','a@door.dz'),
 ('00000000-0000-0000-0000-00000000dd03','r@door.dz'),
 ('00000000-0000-0000-0000-00000000dd04','x@door.dz');
insert into public.homes (id, owner_id, name) values
 ('dd000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-00000000dd01','Résidence D');
insert into public.home_members (home_id, user_id, role) values
 ('dd000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-00000000dd02','admin'),
 ('dd000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-00000000dd03','member');

-- Création
select pg_temp.as_user('00000000-0000-0000-0000-00000000dd03');
select pg_temp.check(pg_temp.err($$select public.door_create('dd000000-0000-0000-0000-000000000001','Hall')$$)
  = 'Réservé au propriétaire ou à un administrateur', 'un résident ne crée pas de porte');

select pg_temp.as_user('00000000-0000-0000-0000-00000000dd02');
create temp table t (door uuid, kid bigint, card uuid);
grant all on t to public;
insert into t (door) select public.door_create('dd000000-0000-0000-0000-000000000001', 'Hall A');
select pg_temp.check((select count(*) from public.door_my_keys()) = 1, 'le créateur reçoit sa clé');
select pg_temp.check((select role from public.door_my_keys()) = 'm', 'clé de gestionnaire pour un administrateur');

do $$ begin
  perform 1 from public.door_secrets;
  raise exception 'ÉCHEC: clés des portes lisibles';
exception when insufficient_privilege then raise notice 'OK: la table des clés des portes ne se lit pas';
end $$;
do $$ begin
  update public.door_doors set config_version = 0;
  raise exception 'ÉCHEC: écriture directe possible';
exception when insufficient_privilege then raise notice 'OK: pas d''écriture directe sur les portes';
end $$;

-- Installation
select pg_temp.check((select public.door_setup_payload(door) from t) ~ '^SETUP\|[0-9A-F]{8}\|[0-9a-f]{64}\|[0-9a-f]{32}\|[0-9]+$',
  'message d''installation au bon format');
select public.door_mark_paired(door, 'v2.0') from t;
select pg_temp.check(pg_temp.err(format('select public.door_setup_payload(%L)', (select door from t)))
  = 'Porte déjà installée : la réinitialiser d''abord', 'clé d''installation plus disponible une fois la porte installée');

-- Clé du résident
select pg_temp.as_user('00000000-0000-0000-0000-00000000dd03');
select pg_temp.check((select count(*) from public.door_my_keys()) = 0, 'pas de clé avant attribution');
select pg_temp.check(pg_temp.err(format('select public.door_sync_payload(%L)', (select door from t))) = 'Accès refusé',
  'pas de liste pour quelqu''un sans clé');
select pg_temp.as_user('00000000-0000-0000-0000-00000000dd02');
update t set kid = public.door_grant(door, '00000000-0000-0000-0000-00000000dd03', 'Appartement 12');
select pg_temp.check(pg_temp.err(format($q$select public.door_grant(%L, '00000000-0000-0000-0000-00000000dd04')$q$, (select door from t)))
  = 'Cette personne n''est pas membre de la résidence', 'pas de clé pour une personne extérieure');

select pg_temp.as_user('00000000-0000-0000-0000-00000000dd03');
select pg_temp.check((select count(*) from public.door_my_keys()) = 1, 'le résident voit sa clé');
select pg_temp.check((select role from public.door_my_keys()) = 'u', 'clé simple pour un résident');
select pg_temp.check((select valid_to - extract(epoch from now())::bigint from public.door_my_keys()) between 7*86400-5 and 7*86400+5,
  'clé valable 7 jours au plus');
select pg_temp.check((select key from public.door_my_keys()) ~ '^[0-9a-f]{64}$', 'clé virtuelle au format attendu');

-- Badge
select pg_temp.check(pg_temp.err(format($q$select public.door_add_card(%L, '04A1B2C3D4E5F6')$q$, (select door from t)))
  = 'Réservé au propriétaire ou à un administrateur', 'un résident n''ajoute pas de badge');
select pg_temp.as_user('00000000-0000-0000-0000-00000000dd02');
update t set card = public.door_add_card(door, '04a1b2c3d4e5f6', 'Badge R', '00000000-0000-0000-0000-00000000dd03');
select pg_temp.check(pg_temp.err(format($q$select public.door_add_card(%L, 'ABC')$q$, (select door from t))) like '%door_cards_card_uid_check%',
  'UID de badge invalide refusé');

-- Liste signée
select pg_temp.as_user('00000000-0000-0000-0000-00000000dd03');
select pg_temp.check(position(E'\nC|04A1B2C3D4E5F6\n' in public.door_sync_payload(door)) > 0, 'le badge est dans la liste') from t;
select pg_temp.check(public.door_sync_payload(door) ~ '\nMAC\|[0-9a-f]{64}$', 'la liste est signée') from t;
select pg_temp.check(position(E'\nR|' in public.door_sync_payload(door)) = 0, 'aucune clé révoquée') from t;

-- Historique signé
reset role;
create temp table k as select s.door_key, d.door_uid from public.door_secrets s join public.door_doors d on d.id = s.door_id
  where d.id = (select door from t);
grant all on k to public;
create or replace function pg_temp.signed(body text) returns text language sql as $$
  select body || E'\nMAC|' || encode(hmac(convert_to(body, 'UTF8'), (select door_key from k), 'sha256'), 'hex')
$$;
grant execute on function pg_temp.signed(text) to public;
select pg_temp.as_user('00000000-0000-0000-0000-00000000dd03');
select pg_temp.check(public.door_upload_log(door, pg_temp.signed(
  'LOG|' || (select door_uid from k) || '|3' || E'\nE|1|1766300000|boot|' ||
  E'\nE|2|1766300100|open_key|' || kid || E'\nE|3|1766300200|open_card|04A1B2C3D4E5F6'))
  = 'ACK|3|' || encode(hmac(convert_to('ACK|' || (select door_uid from k) || '|3', 'UTF8'), (select door_key from k), 'sha256'), 'hex'),
  'historique accepté, accusé de réception signé') from t;
select pg_temp.check((select count(*) from public.door_events where user_id = '00000000-0000-0000-0000-00000000dd03') = 2,
  'le résident voit ses deux passages (clé et badge)');
select pg_temp.check(pg_temp.err(format($q$select public.door_upload_log(%L, %L)$q$, (select door from t),
  replace(pg_temp.signed('LOG|' || (select door_uid from k) || E'|4\nE|4|1766300300|open_button|'), 'open_button', 'open_key__')))
  = 'Signature de l''historique invalide', 'historique modifié refusé');
select pg_temp.check(public.door_upload_log(door, pg_temp.signed('LOG|' || (select door_uid from k) || E'|3\nE|3|1766300200|open_card|04A1B2C3D4E5F6'))
  like 'ACK|3|%', 'renvoi du même historique sans doublon') from t;

select pg_temp.as_user('00000000-0000-0000-0000-00000000dd02');
select pg_temp.check((select count(*) from public.door_events) = 3, 'l''administrateur voit tout l''historique');
select pg_temp.check((select kind from public.door_events where seq = 3) = 'open_card'
  and (select card_id from public.door_events where seq = 3) = (select card from t), 'passage relié au badge');

-- Révocation
select v1 from (select config_version v1 from public.door_doors) x \gset
select public.door_revoke(kid) from t;
select pg_temp.check((select config_version from public.door_doors) > :v1, 'la révocation change la version de la liste');
select pg_temp.check(position(E'\nR|' || kid || E'\n' in public.door_sync_payload(door)) > 0, 'clé révoquée transmise à la porte') from t;
select pg_temp.as_user('00000000-0000-0000-0000-00000000dd03');
select pg_temp.check((select count(*) from public.door_my_keys()) = 0, 'clé révoquée plus distribuée');

-- Départ d'un membre
select pg_temp.as_user('00000000-0000-0000-0000-00000000dd02');
update t set kid = public.door_grant(door, '00000000-0000-0000-0000-00000000dd03');
reset role;
delete from public.home_members where user_id = '00000000-0000-0000-0000-00000000dd03';
select pg_temp.as_user('00000000-0000-0000-0000-00000000dd02');
select pg_temp.check(position(E'\nR|' || kid || E'\n' in public.door_sync_payload(door)) > 0, 'membre parti : sa clé est révoquée') from t;

-- Révocation du badge
select public.door_revoke_card(card) from t;
select pg_temp.check(position('04A1B2C3D4E5F6' in public.door_sync_payload(door)) = 0, 'badge révoqué retiré de la liste') from t;

-- Personne d'une autre maison
select pg_temp.as_user('00000000-0000-0000-0000-00000000dd04');
select pg_temp.check((select count(*) from public.door_doors) = 0, 'portes invisibles hors de la résidence');
select pg_temp.check(pg_temp.err(format('select public.door_sync_payload(%L)', (select door from t))) = 'Accès refusé',
  'pas de liste hors de la résidence');

-- Réinitialisation
select pg_temp.as_user('00000000-0000-0000-0000-00000000dd01');
select public.door_reset(door) from t;
reset role;
select pg_temp.check((select door_key from public.door_secrets where door_id = (select door from t)) <> (select door_key from k),
  'réinitialisation : nouvelle clé de porte');
