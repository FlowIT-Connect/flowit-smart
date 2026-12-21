#include "ntag424.h"
#include <mbedtls/aes.h>
#include <esp_random.h>

// ---------- Primitives AES ----------
static void aesEcbEnc(const uint8_t key[16], const uint8_t in[16], uint8_t out[16]) {
  mbedtls_aes_context c;
  mbedtls_aes_init(&c);
  mbedtls_aes_setkey_enc(&c, key, 128);
  mbedtls_aes_crypt_ecb(&c, MBEDTLS_AES_ENCRYPT, in, out);
  mbedtls_aes_free(&c);
}

static void aesCbc(bool encrypt, const uint8_t key[16], const uint8_t ivIn[16],
                   const uint8_t *in, uint8_t *out, size_t len) {
  uint8_t iv[16];
  memcpy(iv, ivIn, 16);
  mbedtls_aes_context c;
  mbedtls_aes_init(&c);
  if (encrypt) mbedtls_aes_setkey_enc(&c, key, 128);
  else         mbedtls_aes_setkey_dec(&c, key, 128);
  mbedtls_aes_crypt_cbc(&c, encrypt ? MBEDTLS_AES_ENCRYPT : MBEDTLS_AES_DECRYPT, len, iv, in, out);
  mbedtls_aes_free(&c);
}

static void shiftLeft1(const uint8_t in[16], uint8_t out[16]) {
  uint8_t carry = 0;
  for (int i = 15; i >= 0; i--) {
    out[i] = (uint8_t)((in[i] << 1) | carry);
    carry = in[i] >> 7;
  }
}

// CRC32 au format NXP DESFire / NTAG 424 (poly 0xEDB88320, init 0xFFFFFFFF, sans inversion finale)
static uint32_t crc32Nxp(const uint8_t *d, size_t n) {
  uint32_t c = 0xFFFFFFFF;
  for (size_t i = 0; i < n; i++) {
    c ^= d[i];
    for (int b = 0; b < 8; b++) c = (c >> 1) ^ (0xEDB88320 & (0u - (c & 1)));
  }
  return c;
}

// ---------- AES-CMAC (RFC 4493) ----------
void Ntag424::cmac(const uint8_t key[16], const uint8_t *msg, size_t len, uint8_t out[16]) {
  uint8_t L[16], K1[16], K2[16];
  const uint8_t zero[16] = {0};
  aesEcbEnc(key, zero, L);
  shiftLeft1(L, K1);  if (L[0] & 0x80)  K1[15] ^= 0x87;
  shiftLeft1(K1, K2); if (K1[0] & 0x80) K2[15] ^= 0x87;

  size_t n = (len + 15) / 16;
  bool complete;
  if (n == 0) { n = 1; complete = false; }
  else complete = (len % 16 == 0);

  uint8_t last[16];
  if (complete) {
    for (int i = 0; i < 16; i++) last[i] = msg[(n - 1) * 16 + i] ^ K1[i];
  } else {
    memset(last, 0, 16);
    size_t r = len % 16;
    if (r) memcpy(last, msg + (n - 1) * 16, r);
    last[r] = 0x80;
    for (int i = 0; i < 16; i++) last[i] ^= K2[i];
  }

  uint8_t X[16] = {0}, Y[16];
  for (size_t b = 0; b + 1 < n; b++) {
    for (int i = 0; i < 16; i++) Y[i] = X[i] ^ msg[b * 16 + i];
    aesEcbEnc(key, Y, X);
  }
  for (int i = 0; i < 16; i++) Y[i] = X[i] ^ last[i];
  aesEcbEnc(key, Y, out);
}

void Ntag424::diversify(const uint8_t master[16], const uint8_t *uid, uint8_t uidLen,
                        uint8_t purpose, uint8_t out[16]) {
  uint8_t msg[1 + 10 + 6];
  size_t n = 0;
  msg[n++] = purpose;
  for (uint8_t i = 0; i < uidLen && i < 10; i++) msg[n++] = uid[i];
  const char tagStr[] = "FLOWIT";
  for (int i = 0; i < 6; i++) msg[n++] = (uint8_t)tagStr[i];
  cmac(master, msg, n, out);
}

// ---------- Echanges avec le badge ----------
bool Ntag424::transceive(const uint8_t *apdu, uint8_t len, uint8_t *resp, uint8_t &respLen) {
  if (!nfc_.inDataExchange((uint8_t *)apdu, len, resp, &respLen)) return false;
  return respLen >= 2;
}

bool Ntag424::selectApp() {
  // ISO SELECT de l'application NDEF du NTAG 424 DNA (D2760000850101)
  const uint8_t apdu[] = {0x00, 0xA4, 0x04, 0x0C, 0x07,
                          0xD2, 0x76, 0x00, 0x00, 0x85, 0x01, 0x01, 0x00};
  uint8_t resp[32];
  uint8_t rl = sizeof(resp);
  authKeyNo_ = 0xFF;
  if (!transceive(apdu, sizeof(apdu), resp, rl)) return false;
  return resp[rl - 2] == 0x90 && resp[rl - 1] == 0x00;
}

bool Ntag424::authenticate(uint8_t keyNo, const uint8_t key[16]) {
  authKeyNo_ = 0xFF;
  const uint8_t zeroIv[16] = {0};
  uint8_t resp[64];
  uint8_t rl = sizeof(resp);

  // Etape 1 : le badge envoie E(K, RndB)
  const uint8_t a1[] = {0x90, 0x71, 0x00, 0x00, 0x02, keyNo, 0x00, 0x00};
  if (!transceive(a1, sizeof(a1), resp, rl)) return false;
  if (rl != 18 || resp[16] != 0x91 || resp[17] != 0xAF) return false;

  uint8_t rndB[16], rndA[16];
  aesCbc(false, key, zeroIv, resp, rndB, 16);
  esp_fill_random(rndA, 16);

  // Etape 2 : on envoie E(K, RndA || RndB décalé d'un octet)
  uint8_t plain[32], enc[32];
  memcpy(plain, rndA, 16);
  for (int i = 0; i < 15; i++) plain[16 + i] = rndB[i + 1];
  plain[31] = rndB[0];
  aesCbc(true, key, zeroIv, plain, enc, 32);

  uint8_t a2[38] = {0x90, 0xAF, 0x00, 0x00, 0x20};
  memcpy(a2 + 5, enc, 32);
  a2[37] = 0x00;
  rl = sizeof(resp);
  if (!transceive(a2, sizeof(a2), resp, rl)) return false;
  if (rl != 34 || resp[32] != 0x91 || resp[33] != 0x00) return false;

  // Etape 3 : le badge prouve qu'il connaît la clé (renvoie RndA décalé)
  uint8_t dec[32];
  aesCbc(false, key, zeroIv, resp, dec, 32);
  for (int i = 0; i < 15; i++) if (dec[4 + i] != rndA[i + 1]) return false;
  if (dec[19] != rndA[0]) return false;
  memcpy(ti_, dec, 4);

  // Clés de session
  uint8_t sv[32] = {0xA5, 0x5A, 0x00, 0x01, 0x00, 0x80};
  sv[6] = rndA[0];
  sv[7] = rndA[1];
  for (int i = 0; i < 6; i++)  sv[8 + i]  = rndA[2 + i] ^ rndB[i];
  for (int i = 0; i < 10; i++) sv[14 + i] = rndB[6 + i];
  for (int i = 0; i < 8; i++)  sv[24 + i] = rndA[8 + i];
  cmac(key, sv, 32, sesEnc_);
  sv[0] = 0x5A; sv[1] = 0xA5;
  cmac(key, sv, 32, sesMac_);

  cmdCtr_ = 0;
  authKeyNo_ = keyNo;
  return true;
}

bool Ntag424::changeKey(uint8_t keyNo, const uint8_t oldKey[16], const uint8_t newKey[16],
                        uint8_t keyVer) {
  if (authKeyNo_ == 0xFF) return false;

  uint8_t data[32] = {0};
  if (keyNo == authKeyNo_) {
    memcpy(data, newKey, 16);
    data[16] = keyVer;
    data[17] = 0x80;
  } else {
    for (int i = 0; i < 16; i++) data[i] = newKey[i] ^ oldKey[i];
    data[16] = keyVer;
    uint32_t crc = crc32Nxp(newKey, 16);
    data[17] = crc & 0xFF;
    data[18] = (crc >> 8) & 0xFF;
    data[19] = (crc >> 16) & 0xFF;
    data[20] = (crc >> 24) & 0xFF;
    data[21] = 0x80;
  }

  // Chiffrement (mode de communication "Full")
  uint8_t ivIn[16] = {0xA5, 0x5A};
  memcpy(ivIn + 2, ti_, 4);
  ivIn[6] = cmdCtr_ & 0xFF;
  ivIn[7] = cmdCtr_ >> 8;
  uint8_t iv[16];
  aesEcbEnc(sesEnc_, ivIn, iv);
  uint8_t enc[32];
  aesCbc(true, sesEnc_, iv, data, enc, 32);

  // MAC de la commande
  uint8_t macIn[40];
  macIn[0] = 0xC4;
  macIn[1] = cmdCtr_ & 0xFF;
  macIn[2] = cmdCtr_ >> 8;
  memcpy(macIn + 3, ti_, 4);
  macIn[7] = keyNo;
  memcpy(macIn + 8, enc, 32);
  uint8_t mac[16];
  cmac(sesMac_, macIn, sizeof(macIn), mac);

  uint8_t apdu[47] = {0x90, 0xC4, 0x00, 0x00, 0x29, keyNo};
  memcpy(apdu + 6, enc, 32);
  for (int i = 0; i < 8; i++) apdu[38 + i] = mac[1 + 2 * i];  // MAC tronqué (octets impairs)
  apdu[46] = 0x00;

  uint8_t resp[32];
  uint8_t rl = sizeof(resp);
  bool ok = transceive(apdu, sizeof(apdu), resp, rl) &&
            resp[rl - 2] == 0x91 && resp[rl - 1] == 0x00;
  cmdCtr_++;
  if (!ok || keyNo == authKeyNo_) authKeyNo_ = 0xFF;  // la session se termine
  return ok;
}
