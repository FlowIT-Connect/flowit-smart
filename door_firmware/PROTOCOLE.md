# Protocole Solea Door

Trois acteurs : le **serveur** (Supabase Solea), le **téléphone** (appli Solea Door) et la **porte** (ESP32).
La porte n'a pas Internet. Le téléphone transporte les messages, sans pouvoir les falsifier.

## Clés

| Clé | Où | Rôle |
|---|---|---|
| Clé de porte (32 octets) | serveur (`door_secrets`) et porte | signe la liste, l'historique et les accusés de réception, et sert à calculer les clés virtuelles |
| Clé des badges (16 octets, une par résidence) | serveur (`door_home_secrets`) et porte | calcule la clé AES propre à chaque badge NTAG 424 DNA |
| Clé virtuelle (32 octets) | téléphone de l'utilisateur | `HMAC-SHA256(clé porte, "KEY|kid|début|fin|rôle")` ; valable 7 jours au plus et renouvelée en ligne |

Signatures : HMAC-SHA256, en hexadécimal minuscule. Heures : secondes Unix (UTC).

## Bluetooth

Nom annoncé : `SoleaDoor-<identifiant>` (8 caractères), ou `SoleaDoor-NEW` pour un lecteur neuf.

| Caractéristique | UUID | Usage |
|---|---|---|
| Service | `5a1e0d00-f10e-4c7a-9b6e-0d00f1e00001` | |
| INFO (lecture) | `…00002` | `SOLEADOOR|uid|firmware|version liste|heure connue 0/1|événements en attente|installation 0/1|défi` |
| RX (écriture) | `…00003` | messages du téléphone |
| TX (notification) | `…00004` | réponses de la porte |

Les messages sont découpés en morceaux : 1er octet `0x01` = suite à venir, `0x00` = dernier morceau.

## Messages

**Installation** (seulement si la porte n'est pas installée) :
`SETUP|uid|clé porte hex|clé badges hex|heure` → `OK|SETUP|firmware`, puis la porte redémarre sous son nouveau nom.

**Liste signée** (badges autorisés, clés révoquées, heure) :
```
SYNC|uid|version|heure
C|04A1B2C3D4E5F6
R|17
MAC|<hmac(clé porte, tout ce qui précède)>
```
La porte refuse une version plus ancienne que la sienne, et son horloge ne recule jamais.
Réponse : `OK|SYNC|version|nombre de badges`.

**Ouverture** : le téléphone lit INFO pour obtenir le défi, puis envoie
`OPEN|kid|début|fin|rôle|hmac(clé virtuelle, "OPEN|uid|défi")` → `OK|OPEN` ou `ERR|<raison>`.
Chaque défi ne sert qu'une fois.

**Ajout de badge** (rôle `m` seulement) : `ENROLL|…` (même forme) → `OK|ENROLL_WAIT`,
puis, quand un badge neuf est présenté : `ENROLLED|<UID>`.

**Historique** : `LOG` →
```
LOG|uid|dernier seq
E|seq|heure|type|référence
MAC|<hmac>
```
Le serveur vérifie la signature, enregistre, et renvoie `ACK|seq|hmac(clé porte, "ACK|uid|seq")`,
que le téléphone transmet à la porte. La porte efface alors les événements jusqu'à `seq`.

## Raisons de refus

`CLE_INVALIDE`, `CLE_REVOQUEE`, `CLE_EXPIREE`, `PAS_ENCORE_VALIDE`, `HEURE_INCONNUE`,
`RESERVE_GESTIONNAIRE`, `SIGNATURE`, `LISTE_ANCIENNE`, `AUTRE_PORTE`, `FORMAT`, `NON_INSTALLE`, `DEJA_INSTALLE`.

## Ce qu'un attaquant ne peut pas faire

- Copier un badge : la clé AES ne sort jamais de la puce, et chaque badge a la sienne.
- Rejouer une ouverture enregistrée : le défi change à chaque fois.
- Rallonger sa clé, ou se déclarer gestionnaire : les dates et le rôle sont inclus dans le calcul de la clé.
- Ajouter un badge, faire réapparaître une clé révoquée, ou effacer l'historique : la liste et l'accusé de réception sont signés par le serveur.
- Remettre l'horloge en arrière pour réutiliser une clé expirée : l'horloge n'avance que sur une heure signée, jamais en dessous de la dernière heure connue.
