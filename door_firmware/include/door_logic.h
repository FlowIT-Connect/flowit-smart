#pragma once
// Logique du protocole Solea Door, sans dépendance à l'Arduino (testable sur PC).
// Formats décrits dans PROTOCOLE.md.
#include <stdint.h>
#include <stddef.h>
#include <set>
#include <string>
#include <vector>

namespace door {

// Fournie par crypto_esp32.cpp sur la carte, par hosttest/crypto_host.cpp sur PC.
void hmacSha256(const uint8_t *key, size_t keyLen, const uint8_t *msg, size_t msgLen, uint8_t out[32]);

std::string toHex(const uint8_t *d, size_t n, bool upper = false);
bool fromHex(const std::string &hex, uint8_t *out, size_t len);
std::string hmacHex(const uint8_t *key, size_t keyLen, const std::string &msg);
bool equalCT(const std::string &a, const std::string &b);  // comparaison en temps constant
std::vector<std::string> split(const std::string &s, char sep);

// Sépare « corps\nMAC|hex » ; vérifie la signature avec la clé de la porte.
bool verifySigned(const std::string &msg, const uint8_t doorKey[32], std::string &body);

// ---------- Installation ----------
struct SetupData {
  std::string uid;
  uint8_t doorKey[32];
  uint8_t cardKey[16];
  uint64_t ts;
};
bool parseSetup(const std::string &msg, SetupData &out);

// ---------- Liste signée ----------
struct SyncData {
  uint64_t version = 0;
  uint64_t ts = 0;
  std::vector<std::string> cards;   // UID des badges autorisés (14 caractères hexadécimaux)
  std::set<uint32_t> revoked;       // clés virtuelles révoquées
};
enum class SyncResult { Ok, BadFormat, BadMac, OtherDoor };
SyncResult parseSync(const std::string &msg, const uint8_t doorKey[32], const std::string &uid, SyncData &out);

// ---------- Clé virtuelle (OPEN / ENROLL) ----------
struct KeyCmd {
  std::string verb;   // OPEN ou ENROLL
  uint32_t kid = 0;
  uint64_t from = 0, to = 0;
  char role = 'u';    // m = gestionnaire
  std::string mac;
};
enum class KeyCheck { Ok, BadFormat, BadMac, Revoked, NotYet, Expired, ClockUnknown, NotManager, NoNonce };
bool parseKeyCmd(const std::string &msg, KeyCmd &out);
// clé de l'utilisateur = HMAC(clé porte, "KEY|kid|début|fin|rôle")
void userKey(const uint8_t doorKey[32], const KeyCmd &c, uint8_t out[32]);
KeyCheck checkKey(const KeyCmd &c, const uint8_t doorKey[32], const std::string &uid, const std::string &nonce,
                  uint64_t now, bool clockKnown, const std::set<uint32_t> &revoked, bool needManager);
const char *keyCheckCode(KeyCheck k);

// ---------- Historique ----------
// lines : « E|seq|heure|type|référence », lastSeq : seq de la dernière ligne (0 si aucune)
std::string buildLog(const std::string &uid, const std::vector<std::string> &lines, uint64_t lastSeq,
                     const uint8_t doorKey[32]);
// « ACK|seq|hmac(clé porte, "ACK|uid|seq") »
bool checkAck(const std::string &msg, const uint8_t doorKey[32], const std::string &uid, uint64_t &seq);

}  // namespace door
