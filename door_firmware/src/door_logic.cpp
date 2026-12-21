#include "door_logic.h"
#include <stdlib.h>

namespace door {

static const uint64_t CLOCK_TOLERANCE = 300;  // 5 min d'écart d'horloge toléré

std::string toHex(const uint8_t *d, size_t n, bool upper) {
  const char *digits = upper ? "0123456789ABCDEF" : "0123456789abcdef";
  std::string s;
  s.reserve(n * 2);
  for (size_t i = 0; i < n; i++) {
    s += digits[d[i] >> 4];
    s += digits[d[i] & 0x0F];
  }
  return s;
}

static int hexVal(char c) {
  if (c >= '0' && c <= '9') return c - '0';
  if (c >= 'a' && c <= 'f') return c - 'a' + 10;
  if (c >= 'A' && c <= 'F') return c - 'A' + 10;
  return -1;
}

bool fromHex(const std::string &hex, uint8_t *out, size_t len) {
  if (hex.size() != len * 2) return false;
  for (size_t i = 0; i < len; i++) {
    int h = hexVal(hex[2 * i]), l = hexVal(hex[2 * i + 1]);
    if (h < 0 || l < 0) return false;
    out[i] = (uint8_t)((h << 4) | l);
  }
  return true;
}

std::string hmacHex(const uint8_t *key, size_t keyLen, const std::string &msg) {
  uint8_t out[32];
  hmacSha256(key, keyLen, (const uint8_t *)msg.data(), msg.size(), out);
  return toHex(out, 32);
}

bool equalCT(const std::string &a, const std::string &b) {
  if (a.size() != b.size()) return false;
  uint8_t diff = 0;
  for (size_t i = 0; i < a.size(); i++) diff |= (uint8_t)(a[i] ^ b[i]);
  return diff == 0;
}

std::vector<std::string> split(const std::string &s, char sep) {
  std::vector<std::string> parts;
  size_t start = 0;
  while (true) {
    size_t p = s.find(sep, start);
    if (p == std::string::npos) { parts.push_back(s.substr(start)); break; }
    parts.push_back(s.substr(start, p - start));
    start = p + 1;
  }
  return parts;
}

static bool toU64(const std::string &s, uint64_t &v) {
  if (s.empty() || s.size() > 19) return false;
  v = 0;
  for (char c : s) {
    if (c < '0' || c > '9') return false;
    v = v * 10 + (uint64_t)(c - '0');
  }
  return true;
}

static std::string lower(std::string s) {
  for (char &c : s) if (c >= 'A' && c <= 'F') c = (char)(c - 'A' + 'a');
  return s;
}

bool verifySigned(const std::string &msg, const uint8_t doorKey[32], std::string &body) {
  size_t p = msg.rfind("\nMAC|");
  if (p == std::string::npos) return false;
  body = msg.substr(0, p);
  std::string mac = lower(msg.substr(p + 5));
  while (!mac.empty() && (mac.back() == '\n' || mac.back() == '\r' || mac.back() == ' ')) mac.pop_back();
  return equalCT(mac, hmacHex(doorKey, 32, body));
}

bool parseSetup(const std::string &msg, SetupData &out) {
  std::vector<std::string> f = split(msg, '|');
  if (f.size() != 5 || f[0] != "SETUP") return false;
  if (f[1].size() != 8) return false;
  out.uid = f[1];
  return fromHex(f[2], out.doorKey, 32) && fromHex(f[3], out.cardKey, 16) && toU64(f[4], out.ts);
}

SyncResult parseSync(const std::string &msg, const uint8_t doorKey[32], const std::string &uid, SyncData &out) {
  std::string body;
  if (msg.rfind("SYNC|", 0) != 0) return SyncResult::BadFormat;
  if (!verifySigned(msg, doorKey, body)) return SyncResult::BadMac;
  std::vector<std::string> lines = split(body, '\n');
  std::vector<std::string> head = split(lines[0], '|');
  if (head.size() != 4) return SyncResult::BadFormat;
  if (head[1] != uid) return SyncResult::OtherDoor;
  if (!toU64(head[2], out.version) || !toU64(head[3], out.ts)) return SyncResult::BadFormat;
  out.cards.clear();
  out.revoked.clear();
  for (size_t i = 1; i < lines.size(); i++) {
    const std::string &l = lines[i];
    if (l.size() == 16 && l[0] == 'C' && l[1] == '|') {
      out.cards.push_back(l.substr(2));
    } else if (l.size() > 2 && l[0] == 'R' && l[1] == '|') {
      uint64_t k;
      if (toU64(l.substr(2), k)) out.revoked.insert((uint32_t)k);
    }
  }
  return SyncResult::Ok;
}

bool parseKeyCmd(const std::string &msg, KeyCmd &out) {
  std::vector<std::string> f = split(msg, '|');
  if (f.size() != 6) return false;
  if (f[0] != "OPEN" && f[0] != "ENROLL") return false;
  uint64_t kid;
  if (!toU64(f[1], kid) || kid > 0xFFFFFFFFull) return false;
  if (!toU64(f[2], out.from) || !toU64(f[3], out.to)) return false;
  if (f[4] != "u" && f[4] != "m") return false;
  if (f[5].size() != 64) return false;
  out.verb = f[0];
  out.kid = (uint32_t)kid;
  out.role = f[4][0];
  out.mac = lower(f[5]);
  return true;
}

void userKey(const uint8_t doorKey[32], const KeyCmd &c, uint8_t out[32]) {
  std::string s = "KEY|" + std::to_string(c.kid) + "|" + std::to_string(c.from) + "|" +
                  std::to_string(c.to) + "|" + std::string(1, c.role);
  hmacSha256(doorKey, 32, (const uint8_t *)s.data(), s.size(), out);
}

KeyCheck checkKey(const KeyCmd &c, const uint8_t doorKey[32], const std::string &uid, const std::string &nonce,
                  uint64_t now, bool clockKnown, const std::set<uint32_t> &revoked, bool needManager) {
  if (nonce.empty()) return KeyCheck::NoNonce;
  uint8_t ku[32];
  userKey(doorKey, c, ku);
  std::string expected = hmacHex(ku, 32, c.verb + "|" + uid + "|" + nonce);
  if (!equalCT(c.mac, expected)) return KeyCheck::BadMac;   // signature d'abord : rien n'est dévoilé avant
  if (revoked.count(c.kid)) return KeyCheck::Revoked;
  if (needManager && c.role != 'm') return KeyCheck::NotManager;
  if (!clockKnown) return KeyCheck::ClockUnknown;
  if (now + CLOCK_TOLERANCE < c.from) return KeyCheck::NotYet;
  if (now > c.to + CLOCK_TOLERANCE) return KeyCheck::Expired;
  return KeyCheck::Ok;
}

const char *keyCheckCode(KeyCheck k) {
  switch (k) {
    case KeyCheck::Ok:           return "OK";
    case KeyCheck::BadFormat:    return "FORMAT";
    case KeyCheck::BadMac:       return "CLE_INVALIDE";
    case KeyCheck::Revoked:      return "CLE_REVOQUEE";
    case KeyCheck::NotYet:       return "PAS_ENCORE_VALIDE";
    case KeyCheck::Expired:      return "CLE_EXPIREE";
    case KeyCheck::ClockUnknown: return "HEURE_INCONNUE";
    case KeyCheck::NotManager:   return "RESERVE_GESTIONNAIRE";
    case KeyCheck::NoNonce:      return "DEFI_ABSENT";
  }
  return "ERREUR";
}

std::string buildLog(const std::string &uid, const std::vector<std::string> &lines, uint64_t lastSeq,
                     const uint8_t doorKey[32]) {
  std::string body = "LOG|" + uid + "|" + std::to_string(lastSeq);
  for (const std::string &l : lines) body += "\n" + l;
  return body + "\nMAC|" + hmacHex(doorKey, 32, body);
}

bool checkAck(const std::string &msg, const uint8_t doorKey[32], const std::string &uid, uint64_t &seq) {
  std::vector<std::string> f = split(msg, '|');
  if (f.size() != 3 || f[0] != "ACK" || !toU64(f[1], seq)) return false;
  return equalCT(lower(f[2]), hmacHex(doorKey, 32, "ACK|" + uid + "|" + f[1]));
}

}  // namespace door
