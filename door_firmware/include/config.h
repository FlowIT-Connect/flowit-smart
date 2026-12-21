#pragma once
// =====================================================
//  Solea Door - réglages du lecteur
//  Aucune clé ici : la porte reçoit ses clés de l'appli lors de l'installation.
// =====================================================

#define FW_VERSION "2.0.0"

// ---- Broches (ESP32 DevKit) ----
#define PIN_I2C_SDA     21   // PN532 SDA
#define PIN_I2C_SCL     22   // PN532 SCL
#define PIN_PN532_IRQ   4    // PN532 IRQ
#define PIN_PN532_RST   5    // PN532 RSTO
#define PIN_RELAY       26   // relais de la gâche / ventouse
#define PIN_LED_OK      25   // LED verte
#define PIN_LED_KO      33   // LED rouge
#define PIN_BUZZER      32   // buzzer actif
#define PIN_EXIT_BTN    14   // bouton de sortie (vers GND) ; maintenu 10 s au démarrage = remise à zéro

// ---- Comportement ----
#define RELAY_ACTIVE_HIGH   true     // false si le module relais s'active à l'état bas
#define OPEN_DURATION_MS    3000     // durée d'ouverture de la gâche
#define SAME_CARD_DELAY_MS  2000     // ignore le même badge pendant 2 s
#define ENROLL_TIMEOUT_MS   20000    // temps pour présenter un badge neuf
#define RESET_HOLD_MS       10000    // appui au démarrage pour remise à zéro
#define MAX_EVENTS          2000     // historique gardé dans la porte
#define LOG_BATCH           40       // événements envoyés par paquet au téléphone
#define CLOCK_SAVE_MS       600000   // sauvegarde de l'heure toutes les 10 min
