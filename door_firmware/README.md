# Solea Door - firmware du lecteur (v2, Bluetooth)

Lecteur de porte FlowIT : ESP32 + lecteur NFC PN532 + badges **NTAG 424 DNA** (impossibles à copier).
La porte n'a **pas besoin d'Internet** : l'appli Solea Door sert de relais avec le serveur Solea.

## Matériel (par porte)

| Élément | Rôle |
|---|---|
| ESP32 DevKit (ESP32-WROOM-32) | lecteur, Bluetooth |
| Module PN532, **en mode I2C** | lecture des badges |
| Module relais 1 voie 5 V, avec optocoupleur | gâche ou ventouse |
| Alimentation 12 V + convertisseur 12 V → 5 V | alimentation |
| LED verte, LED rouge, buzzer actif 5 V | signalisation |
| Bouton de sortie (contact sec) | ouverture depuis l'intérieur, remise à zéro |
| Badges NTAG 424 DNA neufs | badges des résidents |

## Câblage

| PN532 | ESP32 | | Autre | ESP32 |
|---|---|---|---|---|
| VCC | 3V3 | | Relais IN | GPIO 26 |
| GND | GND | | LED verte (+220 Ω) | GPIO 25 |
| SDA | GPIO 21 | | LED rouge (+220 Ω) | GPIO 33 |
| SCL | GPIO 22 | | Buzzer | GPIO 32 |
| IRQ | GPIO 4 | | Bouton de sortie | GPIO 14 et GND |
| RSTO | GPIO 5 | | | |

**Sécurité incendie** : utilisez une ventouse ou une gâche qui libère la porte en cas de coupure de courant,
et gardez un bouton d'urgence câblé directement sur l'alimentation de la gâche.

## Compiler et envoyer

VS Code + extension PlatformIO, ouvrir le dossier `door_firmware`, puis « Upload ».
Aucune clé n'est à écrire dans le code : la porte reçoit ses clés de l'appli lors de l'installation.

## Mise en service

1. Alimenter le lecteur : il s'annonce en Bluetooth sous le nom `SoleaDoor-NEW`.
2. Dans l'appli Solea Door : « Ajouter une porte », la nommer, puis « Installer maintenant » à côté du lecteur.
3. Ajouter les badges : Gérer la porte, onglet Badges, puis « Ajouter un badge » (présenter le badge neuf au lecteur).
4. Donner les clés aux résidents : onglet Clés.

**Remise à zéro** : maintenir le bouton de sortie enfoncé pendant 10 s à la mise sous tension (la LED rouge clignote).
Dans l'appli : Gérer la porte, puis « Réinitialiser la porte », puis « Installer le lecteur ».

## Fonctionnement

- **Badge** : le lecteur vérifie que le badge est authentique (AES-128), puis qu'il figure dans la liste.
- **Téléphone** : la clé virtuelle signe un défi aléatoire, et la porte la vérifie sans Internet.
- **Liste et heure** : envoyées par chaque téléphone qui se connecte, signées par le serveur.
- **Historique** : jusqu'à 2 000 événements gardés dans la porte, remontés par le prochain téléphone connecté à Internet.
- **Bouton de sortie** : fonctionne toujours, même si la porte n'est pas installée.

Détail des messages : [PROTOCOLE.md](PROTOCOLE.md).

## Tests sur PC

`hosttest/run.sh` vérifie la logique du firmware contre la vraie base de données
(PostgreSQL 16, OpenSSL) : liste signée, clés virtuelles, clés révoquées, historique, accusé de réception.

```
cd hosttest
g++ -std=c++17 -I../include ../src/door_logic.cpp crypto_host.cpp test_main.cpp -o door_test -lcrypto
PGHOST=/tmp PGPORT=5499 PGUSER=postgres ./run.sh
```

## Avant le déploiement réel

- Activer le **chiffrement de la mémoire flash** et le **démarrage sécurisé** de l'ESP32 (protège les clés si un lecteur est volé).
- Si une porte doit refuser une clé expirée même après une coupure de courant prolongée, ajouter un module horloge DS3231 (amélioration prévue).
