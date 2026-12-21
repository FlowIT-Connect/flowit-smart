// Test croisé : messages produits par la vraie base (migration Solea Door) vérifiés par la logique du firmware.
#include "door_logic.h"
#include <cstdio>
#include <fstream>
#include <sstream>
#include <iostream>
#include <ctime>
using namespace door;
static int fails = 0;
static void check(bool ok, const char *label) { printf("%s: %s\n", ok ? "OK" : "ÉCHEC", label); if (!ok) fails++; }
static std::string readFile(const char *p) { std::ifstream f(p); std::stringstream s; s << f.rdbuf(); std::string r = s.str(); while (!r.empty() && r.back()=='\n') r.pop_back(); return r; }

int main(int argc, char **argv) {
  std::string mode = argc > 1 ? argv[1] : "";
  SetupData su;
  check(parseSetup(readFile("out/setup.txt"), su), "SETUP du serveur lu par la porte");
  if (mode == "ack") {
    uint64_t seq = 0;
    std::string ack = readFile("out/ack.txt");
    check(checkAck(ack, su.doorKey, su.uid, seq) && seq == 3, "accusé de réception du serveur accepté par la porte");
    std::string bad = ack; bad[4] = bad[4] == '3' ? '9' : '3';
    check(!checkAck(bad, su.doorKey, su.uid, seq), "accusé de réception modifié refusé");
    return fails ? 1 : 0;
  }
  // Liste signée
  SyncData sd;
  std::string sync = readFile("out/sync.txt");
  check(parseSync(sync, su.doorKey, su.uid, sd) == SyncResult::Ok, "liste signée du serveur acceptée");
  check(sd.cards.size() == 1 && sd.cards[0] == "04A1B2C3D4E5F6", "badge présent dans la liste");
  check(sd.revoked.size() == 1, "clé révoquée présente dans la liste");
  std::string tampered = sync; size_t p = tampered.find("04A1B2"); tampered[p] = '1';
  check(parseSync(tampered, su.doorKey, su.uid, sd) == SyncResult::BadMac, "liste modifiée refusée");
  check(parseSync(sync, su.doorKey, "AAAAAAAA", sd) == SyncResult::OtherDoor, "liste d'une autre porte refusée");
  parseSync(sync, su.doorKey, su.uid, sd);

  // Clé virtuelle (comme l'appli : clé reçue du serveur, signature du défi)
  std::vector<std::string> k = split(readFile("out/key.txt"), '|');   // kid|from|to|role|keyhex
  uint8_t ku[32];
  check(fromHex(k[4], ku, 32), "clé virtuelle du serveur lisible");
  std::string nonce = "00112233445566778899aabbccddeeff";
  std::string mac = hmacHex(ku, 32, "OPEN|" + su.uid + "|" + nonce);
  KeyCmd c;
  check(parseKeyCmd("OPEN|" + k[0] + "|" + k[1] + "|" + k[2] + "|" + k[3] + "|" + mac, c), "commande OPEN lue");
  uint64_t now = (uint64_t)time(nullptr);
  check(checkKey(c, su.doorKey, su.uid, nonce, now, true, sd.revoked, false) == KeyCheck::Ok, "clé du résident : la porte s'ouvre");
  check(checkKey(c, su.doorKey, su.uid, "ffeeddccbbaa99887766554433221100", now, true, sd.revoked, false) == KeyCheck::BadMac, "réponse à un ancien défi refusée");
  check(checkKey(c, su.doorKey, su.uid, nonce, now, false, sd.revoked, false) == KeyCheck::ClockUnknown, "heure inconnue : refus");
  check(checkKey(c, su.doorKey, su.uid, nonce, c.to + 4000, true, sd.revoked, false) == KeyCheck::Expired, "clé expirée refusée");
  KeyCmd forged = c; forged.to += 86400 * 30;
  check(checkKey(forged, su.doorKey, su.uid, nonce, now, true, sd.revoked, false) == KeyCheck::BadMac, "date de fin rallongée : refus");
  KeyCmd promo = c; promo.role = 'm';
  check(checkKey(promo, su.doorKey, su.uid, nonce, now, true, sd.revoked, true) == KeyCheck::BadMac, "résident qui se déclare gestionnaire : refus");
  KeyCmd en = c; en.verb = "ENROLL"; en.mac = hmacHex(ku, 32, "ENROLL|" + su.uid + "|" + nonce);
  check(checkKey(en, su.doorKey, su.uid, nonce, now, true, sd.revoked, true) == KeyCheck::NotManager, "ajout de badge réservé au gestionnaire");

  std::vector<std::string> r = split(readFile("out/revoked.txt"), '|');
  uint8_t kr[32]; fromHex(r[4], kr, 32);
  KeyCmd rc; parseKeyCmd("OPEN|" + r[0] + "|" + r[1] + "|" + r[2] + "|" + r[3] + "|" + hmacHex(kr, 32, "OPEN|" + su.uid + "|" + nonce), rc);
  check(checkKey(rc, su.doorKey, su.uid, nonce, now, true, sd.revoked, false) == KeyCheck::Revoked, "clé révoquée refusée");

  std::vector<std::string> m = split(readFile("out/mgr.txt"), '|');
  uint8_t km[32]; fromHex(m[4], km, 32);
  KeyCmd mc; parseKeyCmd("ENROLL|" + m[0] + "|" + m[1] + "|" + m[2] + "|" + m[3] + "|" + hmacHex(km, 32, "ENROLL|" + su.uid + "|" + nonce), mc);
  check(checkKey(mc, su.doorKey, su.uid, nonce, now, true, sd.revoked, true) == KeyCheck::Ok, "gestionnaire : ajout de badge autorisé");

  // Historique signé par la porte, envoyé ensuite au serveur
  std::vector<std::string> lines = {"E|1|" + std::to_string(now) + "|boot|2.0.0",
                                    "E|2|" + std::to_string(now) + "|open_key|" + k[0],
                                    "E|3|0|open_card|04A1B2C3D4E5F6"};
  std::ofstream("out/log.txt") << buildLog(su.uid, lines, 3, su.doorKey);
  return fails ? 1 : 0;
}
