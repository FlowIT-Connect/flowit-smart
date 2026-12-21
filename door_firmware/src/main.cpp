// =====================================================
//  Solea Door - firmware du lecteur de porte (FlowIT)
//  ESP32 + PN532 + badges NTAG 424 DNA + Bluetooth (appli Solea Door)
//  La porte n'a pas besoin d'Internet : le téléphone relaie la liste et l'historique.
// =====================================================
#include <Arduino.h>
#include <Wire.h>
#include <LittleFS.h>
#include <Preferences.h>
#include <NimBLEDevice.h>
#include <Adafruit_PN532.h>
#include <esp_random.h>
#include <algorithm>
#include <set>
#include <string>
#include <vector>
#include "config.h"
#include "door_logic.h"
#include "ntag424.h"

using std::string;

#define SVC_UUID  "5a1e0d00-f10e-4c7a-9b6e-0d00f1e00001"
#define INFO_UUID "5a1e0d00-f10e-4c7a-9b6e-0d00f1e00002"
#define RX_UUID   "5a1e0d00-f10e-4c7a-9b6e-0d00f1e00003"
#define TX_UUID   "5a1e0d00-f10e-4c7a-9b6e-0d00f1e00004"

Adafruit_PN532 nfc(PIN_PN532_IRQ, PIN_PN532_RST);
Ntag424 tag(nfc);
Preferences prefs;

// ---------- Etat de la porte ----------
bool configured = false;
string uid;
uint8_t doorKey[32];
uint8_t cardKey[16];
uint64_t cfgVersion = 0;
std::vector<string> cards;       // triés, pour la recherche
std::set<uint32_t> revoked;

// Horloge (pas de module RTC : l'heure vient de la liste signée par le serveur)
bool clockKnown = false;
uint64_t clockBase = 0;
uint32_t clockMillis = 0;
uint64_t clockFloor = 0;          // heure minimale admise (dernière heure sauvegardée)
uint32_t lastClockSave = 0;

// Historique
uint32_t lastSeq = 0;
uint32_t eventCount = 0;

// Gâche
bool relayOn = false;
uint32_t relayStart = 0;
bool buttonLatched = false;

// Badges
string lastUid;
uint32_t lastUidAt = 0;
bool enrolling = false;
uint32_t enrollStart = 0;

// Bluetooth
NimBLEServer *bleServer = nullptr;
NimBLECharacteristic *infoChr = nullptr;
NimBLECharacteristic *txChr = nullptr;
uint16_t connHandle = 0xFFFF;
string nonce;
string rxBuf;
string rxMsg;
volatile bool rxReady = false;
bool restartPending = false;
uint32_t restartAt = 0;

// ---------- Outils ----------
uint64_t nowEpoch() {
  return clockKnown ? clockBase + (millis() - clockMillis) / 1000 : 0;
}

void setClock(uint64_t ts) {
  clockBase = ts;
  clockMillis = millis();
  clockKnown = true;
  if (ts > clockFloor) { clockFloor = ts; prefs.putULong64("tfloor", ts); }
}

void newNonce() {
  uint8_t r[16];
  esp_fill_random(r, sizeof(r));
  nonce = door::toHex(r, sizeof(r));
}

void setRelay(bool on) {
  digitalWrite(PIN_RELAY, (on == RELAY_ACTIVE_HIGH) ? HIGH : LOW);
  relayOn = on;
}

void signalResult(bool ok) {
  int led = ok ? PIN_LED_OK : PIN_LED_KO;
  digitalWrite(led, HIGH);
  digitalWrite(PIN_BUZZER, HIGH);
  delay(ok ? 120 : 500);
  digitalWrite(PIN_BUZZER, LOW);
  delay(ok ? 300 : 200);
  digitalWrite(led, LOW);
}

void openDoor() {
  setRelay(true);
  relayStart = millis();
}

// ---------- Historique (fichier /events.txt, une ligne par événement) ----------
uint32_t lineSeq(const String &line) {
  int a = line.indexOf('|');
  int b = line.indexOf('|', a + 1);
  if (a < 0 || b < 0) return 0;
  return (uint32_t)line.substring(a + 1, b).toInt();
}

void rewriteEvents(uint32_t keepAfterSeq, uint32_t dropOldest) {
  File in = LittleFS.open("/events.txt", "r");
  if (!in) return;
  File out = LittleFS.open("/events.tmp", "w");
  uint32_t kept = 0, skipped = 0;
  while (in.available()) {
    String line = in.readStringUntil('\n');
    if (line.length() == 0) continue;
    if (lineSeq(line) <= keepAfterSeq) continue;
    if (skipped < dropOldest) { skipped++; continue; }
    out.println(line);
    kept++;
  }
  in.close();
  out.close();
  LittleFS.remove("/events.txt");
  LittleFS.rename("/events.tmp", "/events.txt");
  eventCount = kept;
}

void addEvent(const char *kind, const string &ref) {
  lastSeq++;
  prefs.putUInt("seq", lastSeq);
  File f = LittleFS.open("/events.txt", "a");
  if (f) {
    f.printf("E|%u|%llu|%s|%s\n", lastSeq, (unsigned long long)nowEpoch(), kind, ref.c_str());
    f.close();
    eventCount++;
  }
  if (eventCount > MAX_EVENTS) rewriteEvents(0, eventCount - MAX_EVENTS + 100);
  Serial.printf("[evt %u] %s %s\n", lastSeq, kind, ref.c_str());
}

void countEvents() {
  eventCount = 0;
  File f = LittleFS.open("/events.txt", "r");
  if (!f) return;
  while (f.available()) if (f.readStringUntil('\n').length() > 0) eventCount++;
  f.close();
}

string buildLogMessage() {
  std::vector<string> lines;
  uint64_t last = 0;
  File f = LittleFS.open("/events.txt", "r");
  if (f) {
    while (f.available() && lines.size() < LOG_BATCH) {
      String line = f.readStringUntil('\n');
      line.trim();
      if (line.length() == 0) continue;
      lines.push_back(string(line.c_str()));
      last = lineSeq(line);
    }
    f.close();
  }
  return door::buildLog(uid, lines, last, doorKey);
}

// ---------- Liste signée ----------
void applySync(const door::SyncData &d) {
  cards = d.cards;
  std::sort(cards.begin(), cards.end());
  revoked = d.revoked;
  cfgVersion = d.version;
}

void loadSync() {
  File f = LittleFS.open("/sync.txt", "r");
  if (!f) return;
  String s = f.readString();
  f.close();
  door::SyncData d;
  if (door::parseSync(string(s.c_str()), doorKey, uid, d) == door::SyncResult::Ok) applySync(d);
}

bool isAllowedCard(const string &cardUid) {
  return std::binary_search(cards.begin(), cards.end(), cardUid);
}

string handleSync(const string &msg) {
  door::SyncData d;
  door::SyncResult r = door::parseSync(msg, doorKey, uid, d);
  if (r == door::SyncResult::BadMac) return "ERR|SIGNATURE";
  if (r == door::SyncResult::OtherDoor) return "ERR|AUTRE_PORTE";
  if (r != door::SyncResult::Ok) return "ERR|FORMAT";
  if (d.version < cfgVersion) return "ERR|LISTE_ANCIENNE";
  // L'heure signée ne fait qu'avancer (une vieille liste ne remet pas l'horloge en arrière)
  if (d.ts >= clockFloor && (!clockKnown || d.ts > nowEpoch())) setClock(d.ts);
  if (d.version > cfgVersion) {
    applySync(d);
    prefs.putULong64("ver", cfgVersion);
    File f = LittleFS.open("/sync.txt", "w");
    if (f) { f.print(msg.c_str()); f.close(); }
    addEvent("sync", std::to_string(cfgVersion));
  }
  return "OK|SYNC|" + std::to_string(cfgVersion) + "|" + std::to_string(cards.size());
}

// ---------- Clés virtuelles ----------
const char *denyKind(door::KeyCheck k) {
  switch (k) {
    case door::KeyCheck::BadMac:       return "deny_key_invalid";
    case door::KeyCheck::Revoked:      return "deny_key_revoked";
    case door::KeyCheck::NotYet:       return "deny_key_notyet";
    case door::KeyCheck::Expired:      return "deny_key_expired";
    case door::KeyCheck::ClockUnknown: return "deny_key_clock";
    case door::KeyCheck::NotManager:   return "deny_key_role";
    default:                           return "deny_key";
  }
}

string handleKeyCommand(const string &msg) {
  door::KeyCmd c;
  if (!door::parseKeyCmd(msg, c)) return "ERR|FORMAT";
  bool enroll = (c.verb == "ENROLL");
  door::KeyCheck k = door::checkKey(c, doorKey, uid, nonce, nowEpoch(), clockKnown, revoked, enroll);
  newNonce();   // un défi ne sert qu'une fois
  string kid = std::to_string(c.kid);
  if (k != door::KeyCheck::Ok) {
    addEvent(denyKind(k), kid);
    signalResult(false);
    return string("ERR|") + door::keyCheckCode(k);
  }
  if (enroll) {
    enrolling = true;
    enrollStart = millis();
    digitalWrite(PIN_LED_OK, HIGH);
    digitalWrite(PIN_LED_KO, HIGH);
    return "OK|ENROLL_WAIT";
  }
  addEvent("open_key", kid);
  openDoor();
  signalResult(true);
  return "OK|OPEN";
}

// ---------- Installation ----------
string handleSetup(const string &msg) {
  if (configured) return "ERR|DEJA_INSTALLE";
  door::SetupData s;
  if (!door::parseSetup(msg, s)) return "ERR|FORMAT";
  prefs.putString("uid", s.uid.c_str());
  prefs.putBytes("dkey", s.doorKey, 32);
  prefs.putBytes("ckey", s.cardKey, 16);
  prefs.putULong64("ver", 0);
  prefs.putBool("ok", true);
  uid = s.uid;
  memcpy(doorKey, s.doorKey, 32);
  memcpy(cardKey, s.cardKey, 16);
  memset(s.doorKey, 0, 32);
  memset(s.cardKey, 0, 16);
  configured = true;
  setClock(s.ts);
  addEvent("setup", FW_VERSION);
  restartPending = true;       // redémarre pour annoncer le nouveau nom Bluetooth
  restartAt = millis() + 1500;
  return string("OK|SETUP|") + FW_VERSION;
}

// ---------- Messages du téléphone ----------
string handleMessage(const string &msg) {
  if (msg.rfind("SETUP|", 0) == 0) return handleSetup(msg);
  if (!configured) return "ERR|NON_INSTALLE";
  if (msg.rfind("SYNC|", 0) == 0) return handleSync(msg);
  if (msg == "LOG") return buildLogMessage();
  if (msg.rfind("ACK|", 0) == 0) {
    uint64_t seq;
    if (!door::checkAck(msg, doorKey, uid, seq)) return "ERR|SIGNATURE";
    rewriteEvents((uint32_t)seq, 0);
    return "OK|ACK|" + std::to_string(eventCount);
  }
  if (msg.rfind("OPEN|", 0) == 0 || msg.rfind("ENROLL|", 0) == 0) return handleKeyCommand(msg);
  return "ERR|COMMANDE_INCONNUE";
}

// Envoi par morceaux : 1er octet 0x01 = suite à venir, 0x00 = dernier morceau
void sendMessage(const string &msg) {
  if (!txChr || connHandle == 0xFFFF) return;
  size_t mtu = bleServer->getPeerMTU(connHandle);
  size_t chunk = (mtu > 24 ? mtu : 23) - 3 - 1;
  size_t pos = 0;
  do {
    size_t n = std::min(chunk, msg.size() - pos);
    std::vector<uint8_t> frame(n + 1);
    frame[0] = (pos + n < msg.size()) ? 0x01 : 0x00;
    memcpy(frame.data() + 1, msg.data() + pos, n);
    txChr->setValue(frame.data(), frame.size());
    txChr->notify();
    pos += n;
    delay(8);
  } while (pos < msg.size());
}

string infoValue() {
  return string("SOLEADOOR|") + (configured ? uid : string("NEW")) + "|" + FW_VERSION + "|" +
         std::to_string(cfgVersion) + "|" + (clockKnown ? "1" : "0") + "|" + std::to_string(eventCount) +
         "|" + (configured ? "0" : "1") + "|" + nonce;
}

class ServerCB : public NimBLEServerCallbacks {
  void onConnect(NimBLEServer *s, ble_gap_conn_desc *desc) override {
    connHandle = desc->conn_handle;
    rxBuf.clear();
    newNonce();
  }
  void onDisconnect(NimBLEServer *s) override {
    connHandle = 0xFFFF;
    rxBuf.clear();
    newNonce();
  }
};

class InfoCB : public NimBLECharacteristicCallbacks {
  void onRead(NimBLECharacteristic *c) override { c->setValue(infoValue()); }
};

class RxCB : public NimBLECharacteristicCallbacks {
  void onWrite(NimBLECharacteristic *c) override {
    NimBLEAttValue v = c->getValue();
    if (v.length() < 1) return;
    const uint8_t *d = v.data();
    if (rxBuf.size() + v.length() > 32768) { rxBuf.clear(); return; }  // message trop long
    rxBuf.append((const char *)d + 1, v.length() - 1);
    if (d[0] == 0x00 && !rxReady) {
      rxMsg = rxBuf;
      rxBuf.clear();
      rxReady = true;
    }
  }
};

void startBle() {
  string name = string("SoleaDoor-") + (configured ? uid : string("NEW"));
  NimBLEDevice::init(name);
  NimBLEDevice::setMTU(247);
  NimBLEDevice::setPower(ESP_PWR_LVL_P9);
  bleServer = NimBLEDevice::createServer();
  bleServer->setCallbacks(new ServerCB());
  NimBLEService *svc = bleServer->createService(SVC_UUID);
  infoChr = svc->createCharacteristic(INFO_UUID, NIMBLE_PROPERTY::READ);
  infoChr->setCallbacks(new InfoCB());
  NimBLECharacteristic *rx = svc->createCharacteristic(RX_UUID, NIMBLE_PROPERTY::WRITE);
  rx->setCallbacks(new RxCB());
  txChr = svc->createCharacteristic(TX_UUID, NIMBLE_PROPERTY::NOTIFY);
  svc->start();
  NimBLEAdvertising *adv = NimBLEDevice::getAdvertising();
  adv->addServiceUUID(SVC_UUID);
  adv->setScanResponse(true);
  adv->start();
  Serial.printf("Bluetooth : %s\n", name.c_str());
}

// ---------- Badges ----------
void enrollCard(const uint8_t *cardUid, uint8_t len, const string &hex) {
  enrolling = false;
  digitalWrite(PIN_LED_OK, LOW);
  digitalWrite(PIN_LED_KO, LOW);
  if (len != 7) { signalResult(false); sendMessage("ERR|ENROLL_TYPE"); return; }
  static const uint8_t ZERO[16] = {0};
  uint8_t kAccess[16], kAdmin[16];
  Ntag424::diversify(cardKey, cardUid, len, 0x02, kAccess);
  Ntag424::diversify(cardKey, cardUid, len, 0x01, kAdmin);
  bool ok = tag.selectApp() && tag.authenticate(0, ZERO) &&
            tag.changeKey(2, ZERO, kAccess, 1) && tag.changeKey(0, ZERO, kAdmin, 1) &&
            tag.selectApp() && tag.authenticate(2, kAccess);
  memset(kAccess, 0, 16);
  memset(kAdmin, 0, 16);
  if (!ok) { signalResult(false); sendMessage("ERR|ENROLL_BADGE_DEJA_UTILISE"); return; }
  addEvent("enroll", hex);
  signalResult(true);
  sendMessage("ENROLLED|" + hex);
}

void handleCard() {
  uint8_t cardUid[10];
  uint8_t len = 0;
  if (!nfc.readPassiveTargetID(PN532_MIFARE_ISO14443A, cardUid, &len, 50)) return;
  string hex = door::toHex(cardUid, len, true);
  if (hex == lastUid && millis() - lastUidAt < SAME_CARD_DELAY_MS) return;
  lastUid = hex;
  lastUidAt = millis();

  if (enrolling) { enrollCard(cardUid, len, hex); return; }
  if (len != 7) { signalResult(false); addEvent("deny_card_type", hex); return; }

  // Le badge doit prouver qu'il possède SA clé : une copie (même UID) échoue ici
  uint8_t k[16];
  Ntag424::diversify(cardKey, cardUid, len, 0x02, k);
  bool genuine = tag.selectApp() && tag.authenticate(2, k);
  memset(k, 0, 16);
  if (!genuine)            { signalResult(false); addEvent("deny_card_copy", hex);    return; }
  if (!isAllowedCard(hex)) { signalResult(false); addEvent("deny_card_unknown", hex); return; }
  addEvent("open_card", hex);
  openDoor();
  signalResult(true);
}

// ---------- Démarrage ----------
void factoryResetIfHeld() {
  if (digitalRead(PIN_EXIT_BTN) != LOW) return;
  uint32_t start = millis();
  while (digitalRead(PIN_EXIT_BTN) == LOW) {
    digitalWrite(PIN_LED_KO, (millis() / 250) % 2);
    if (millis() - start > RESET_HOLD_MS) {
      prefs.clear();
      LittleFS.format();
      Serial.println("Remise a zero effectuee");
      for (int i = 0; i < 6; i++) { digitalWrite(PIN_LED_KO, i % 2); delay(200); }
      ESP.restart();
    }
    delay(20);
  }
  digitalWrite(PIN_LED_KO, LOW);
}

void setup() {
  Serial.begin(115200);
  pinMode(PIN_RELAY, OUTPUT);
  setRelay(false);
  pinMode(PIN_LED_OK, OUTPUT);
  pinMode(PIN_LED_KO, OUTPUT);
  pinMode(PIN_BUZZER, OUTPUT);
  pinMode(PIN_EXIT_BTN, INPUT_PULLUP);

  if (!LittleFS.begin(true)) Serial.println("Erreur LittleFS");
  prefs.begin("soleadoor", false);
  factoryResetIfHeld();

  configured = prefs.getBool("ok", false);
  if (configured) {
    uid = prefs.getString("uid", "").c_str();
    configured = uid.size() == 8 && prefs.getBytes("dkey", doorKey, 32) == 32 &&
                 prefs.getBytes("ckey", cardKey, 16) == 16;
  }
  lastSeq = prefs.getUInt("seq", 0);
  clockFloor = prefs.getULong64("tfloor", 0);
  if (configured) {
    loadSync();
    countEvents();
    addEvent("boot", FW_VERSION);
  }

  Wire.begin(PIN_I2C_SDA, PIN_I2C_SCL);
  nfc.begin();
  uint32_t ver = nfc.getFirmwareVersion();
  if (!ver) Serial.println("PN532 introuvable : verifier le cablage et le mode I2C");
  else nfc.SAMConfig();

  newNonce();
  startBle();
  Serial.println(configured ? "Solea Door pret" : "Solea Door NON INSTALLE : utiliser l'appli pour l'installer");
}

void loop() {
  if (relayOn && millis() - relayStart >= OPEN_DURATION_MS) setRelay(false);

  // Bouton de sortie (fonctionne même porte non installée)
  bool pressed = digitalRead(PIN_EXIT_BTN) == LOW;
  if (pressed && !buttonLatched && !relayOn) {
    buttonLatched = true;
    openDoor();
    if (configured) addEvent("open_button", "");
  }
  if (!pressed) buttonLatched = false;

  if (rxReady) {
    string msg = rxMsg;
    rxReady = false;
    sendMessage(handleMessage(msg));
  }

  if (enrolling && millis() - enrollStart > ENROLL_TIMEOUT_MS) {
    enrolling = false;
    digitalWrite(PIN_LED_OK, LOW);
    digitalWrite(PIN_LED_KO, LOW);
    sendMessage("ERR|ENROLL_DELAI");
  }

  if (configured) handleCard();

  // L'horloge interne est recalée et sauvegardée régulièrement
  if (clockKnown && millis() - lastClockSave > CLOCK_SAVE_MS) {
    lastClockSave = millis();
    uint32_t m = millis();
    uint32_t elapsed = m - clockMillis;       // évite le débordement de millis() après 49 jours
    clockBase += elapsed / 1000;
    clockMillis = m - elapsed % 1000;
    uint64_t now = clockBase;
    if (now > clockFloor) { clockFloor = now; prefs.putULong64("tfloor", now); }
  }

  if (restartPending && (int32_t)(millis() - restartAt) > 0) ESP.restart();
}
