#!/bin/sh
# Test croisé serveur <-> firmware. Usage : PGHOST=/tmp PGPORT=5499 PGUSER=postgres ./run.sh
set -e
cd "$(dirname "$0")"
MIG=../../supabase/migrations
TESTS=../../supabase/tests
mkdir -p out
psql -q -c "drop database if exists door_cross" -c "create database door_cross"
P="psql -q -v ON_ERROR_STOP=1 -d door_cross"
$P -f "$TESTS/supabase_auth_stub.sql" 2>/dev/null
for f in "$MIG"/*.sql; do $P -f "$f" 2>/dev/null; done
Q() { psql -At -v ON_ERROR_STOP=1 -d door_cross -c "set request.jwt.claim.sub = '$1'; set request.jwt.claim.role = 'authenticated'; set role authenticated; $2" | tail -n +1 | grep -v '^SET$'; }
O=00000000-0000-0000-0000-0000000000f1
R=00000000-0000-0000-0000-0000000000f2
R2=00000000-0000-0000-0000-0000000000f3
$P -c "insert into auth.users (id, email) values ('$O','o@x.dz'),('$R','r@x.dz'),('$R2','r2@x.dz');
       insert into public.homes (id, owner_id, name) values ('f0000000-0000-0000-0000-000000000001','$O','Résidence F');
       insert into public.home_members (home_id, user_id, role) values ('f0000000-0000-0000-0000-000000000001','$R','member'),('f0000000-0000-0000-0000-000000000001','$R2','member');"
DOOR=$(Q $O "select public.door_create('f0000000-0000-0000-0000-000000000001','Hall')")
Q $O "select public.door_setup_payload('$DOOR')" > out/setup.txt
Q $O "select public.door_mark_paired('$DOOR','2.0.0')" >/dev/null
Q $O "select public.door_grant('$DOOR','$R')" >/dev/null
KR2=$(Q $O "select public.door_grant('$DOOR','$R2')")
Q $R2 "select kid||'|'||valid_from||'|'||valid_to||'|'||role||'|'||key from public.door_my_keys()" > out/revoked.txt
Q $O "select public.door_revoke($KR2)" >/dev/null
Q $O "select public.door_add_card('$DOOR','04A1B2C3D4E5F6')" >/dev/null
Q $R "select kid||'|'||valid_from||'|'||valid_to||'|'||role||'|'||key from public.door_my_keys()" > out/key.txt
Q $O "select kid||'|'||valid_from||'|'||valid_to||'|'||role||'|'||key from public.door_my_keys()" > out/mgr.txt
Q $R "select public.door_sync_payload('$DOOR')" > out/sync.txt
./door_test
LOG=$(cat out/log.txt | sed "s/'/''/g")
Q $R "select public.door_upload_log('$DOOR', '$LOG')" > out/ack.txt
./door_test ack
echo "Historique enregistré par le serveur :"
psql -At -d door_cross -c "select seq, kind, coalesce(ref,''), coalesce(user_id::text,'-') from public.door_events order by seq"
