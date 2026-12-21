# FlowIT Smart — Supabase

Schéma initial dérivé du cahier des charges v1.0 (§4, §5, §7, §9).

## Contenu

`migrations/20261026000000_flowit_smart_init.sql` crée :

| Table | Rôle |
|---|---|
| `profiles` | Profil applicatif, créé automatiquement à l'inscription (Supabase Auth) |
| `homes`, `home_members`, `home_invitations` | Maisons, rôles (`owner`, `admin`, `member`, `installer`), invitations par e-mail |
| `rooms` | Pièces (icône, ordre) |
| `integrations`, `integration_secrets` | Home Assistant, Tuya, Zigbee2MQTT… Secrets fermés au client (Vault recommandé) |
| `devices`, `device_bindings`, `device_capabilities` | Appareils, identifiant fournisseur caché, capacités en liste blanche |
| `device_commands` | Commandes : le client crée `pending`, le backend confirme ou signale l'échec |
| `scenes`, `scene_actions`, `scene_runs` | Scènes, actions ordonnées, historique d'exécution |
| `automations` | Déclencheur, conditions et actions (JSON validé) |
| `event_logs` | Journal en lecture seule, alimenté par triggers et backend |

## Images des pièces (`20261104000000_solea_room_images.sql`)

| Élément | Rôle |
|---|---|
| `rooms.image_key` | Image choisie dans la bibliothèque livrée avec l'app (`salon_moderne_2`) ; null = image par défaut selon l'icône |
| `rooms.photo_path` | Photo personnelle, bucket privé `room-photos` (`<home_id>/<room_id>-<horodatage>.<ext>`) |
| `rooms.image_fit` | Cadrage `{x, y, zoom}` choisi dans l'éditeur |

Lecture par tous les membres du logement, écriture par le propriétaire et les administrateurs.

## Apparence (`20261105000000_solea_appearance.sql`)

`profiles.preferences` (JSON, 16 Ko au plus) garde le thème, l'arrière-plan et les réglages de verre ; photo d'arrière-plan dans le bucket privé `backgrounds` (`<user_id>/bg-<horodatage>.<ext>`), visible par l'utilisateur seul.

## Centre de notifications (`20261106000000_solea_notifications.sql`)

| Élément | Rôle |
|---|---|
| `notifications` | Une ligne par destinataire : type (12), catégorie, priorité, lue / non lue. Le client lit, marque comme lu et supprime ; il ne crée ni ne réécrit rien |
| Déclencheurs | `devices` (état réel et disponibilité écrits par la passerelle), `automations.last_run_at`, `video_sources.status` |
| `notify_home()` | Réservé à la passerelle (`service_role`) : vents forts, volets fermés automatiquement |
| Réglages | `profiles.preferences -> notifications` : `{"off": [types], "temp_max": 35, "temp_min": 5}` |
| `push_tokens` | Jetons des téléphones pour le push (application fermée) |

Anti-doublon par type et par appareil (10 min pour un mouvement, 1 h pour une température…). Une notification ratée ne bloque jamais l'écriture de l'état d'un appareil.

## Sécurité et vidéo (`20261103000000_solea_video.sql`)

| Table | Rôle |
|---|---|
| `sites`, `site_entrances`, `site_members` | Villa ou immeuble, entrées, gestionnaire / agent de sécurité / installateur |
| `homes.site_id`, `homes.unit_label` | Logement rattaché à un immeuble (via `set_home_site`) |
| `video_sources` | Caméras et visiophones ONVIF / RTSP, état et diagnostic (gestionnaires du logement) |
| `video_source_secrets` | Identifiants des appareils, sans policy (boîtier seul) |
| `video_scans` | Recherche ONVIF demandée depuis l'application |
| `video_sessions` | Signalisation WebRTC (offre de l'app, réponse du boîtier) |
| `media_gateways` | État du boîtier vidéo et serveurs STUN/TURN |

## Sécurité vérifiée (tests locaux sur PostgreSQL 16)

- Un utilisateur étranger ne voit aucune maison ni appareil et ne peut pas commander.
- Un membre limité à certains appareils ne voit ni ne commande les autres.
- Un membre ne peut pas s'élever en `admin`, ni créer de pièce.
- Le client ne peut pas forcer le statut d'une commande ni lire `device_bindings` / `integration_secrets`.
- Doubles commandes bloquées par `idempotency_key`. Capacités non prises en charge refusées.
- Un membre révoqué ne peut plus commander immédiatement.
- Appareils `is_sensitive` (serrures…) bloqués par défaut.

## Appliquer

- Avec le connecteur Supabase : Claude applique la migration directement.
- Sinon : `supabase db push` (CLI) ou coller le fichier dans l'éditeur SQL du tableau de bord.

## Étapes suivantes

1. Edge Function `device-bridge` (service_role) : lit les `device_commands` en `pending`, appelle l'API REST/WebSocket Home Assistant, met à jour le statut (`confirmed` / `failed` / `timeout`).
2. Synchronisation HA vers `devices` / `device_capabilities` / `state` (temps réel via Supabase Realtime).
3. Auth : activer e-mail (et téléphone si besoin), limiter les tentatives, durée de session.
4. Client Flutter : `supabase_flutter` avec la clé `anon` uniquement, jamais la `service_role`.

## Solea Door (`20261221000000_solea_door.sql`)

Contrôle d'accès FlowIT : lecteurs ESP32 en Bluetooth, badges NTAG 424 DNA, appli séparée `door_app/`.

| Élément | Rôle |
|---|---|
| `door_doors` | Portes d'une maison (résidence), version de la liste, dernière synchronisation |
| `door_secrets`, `door_home_secrets` | Clé de chaque porte et clé des badges de la maison : jamais lisibles par l'appli |
| `door_access` | Clés virtuelles (une par personne et par porte), révocables, avec dates |
| `door_cards` | Badges enrôlés, pour une porte ou toute la maison |
| `door_events` | Historique signé par la porte, relayé par les téléphones |
| `door_my_keys()` | Clés de l'utilisateur, valables 7 jours au plus |
| `door_sync_payload()`, `door_upload_log()` | Messages signés échangés avec la porte via le téléphone |

Protocole : `door_firmware/PROTOCOLE.md`. Tests : `tests/test_door.sql` et `door_firmware/hosttest/run.sh`.
