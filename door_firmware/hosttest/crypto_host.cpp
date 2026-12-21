// Remplace crypto_esp32.cpp pour les tests sur PC (OpenSSL au lieu de mbedtls)
#include "door_logic.h"
#include <openssl/hmac.h>
namespace door {
void hmacSha256(const uint8_t *key, size_t keyLen, const uint8_t *msg, size_t msgLen, uint8_t out[32]) {
  unsigned int n = 32;
  HMAC(EVP_sha256(), key, (int)keyLen, msg, msgLen, out, &n);
}
}
