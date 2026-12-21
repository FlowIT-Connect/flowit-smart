#pragma once
#include <Arduino.h>
#include <Adafruit_PN532.h>

// Dialogue sécurisé AES-128 avec un badge NTAG 424 DNA via le PN532.
// - authenticate() : authentification mutuelle AuthenticateEV2First
//   (impossible à réussir avec une copie du badge : la clé ne sort jamais de la puce)
// - changeKey()    : utilisé uniquement lors de l'enrôlement d'un badge neuf
class Ntag424 {
public:
  explicit Ntag424(Adafruit_PN532 &nfc) : nfc_(nfc) {}

  bool selectApp();
  bool authenticate(uint8_t keyNo, const uint8_t key[16]);
  bool changeKey(uint8_t keyNo, const uint8_t oldKey[16], const uint8_t newKey[16], uint8_t keyVer);

  // Clé propre à chaque badge = AES-CMAC(clé maître, usage || UID || "FLOWIT")
  static void diversify(const uint8_t master[16], const uint8_t *uid, uint8_t uidLen,
                        uint8_t purpose, uint8_t out[16]);
  static void cmac(const uint8_t key[16], const uint8_t *msg, size_t len, uint8_t out[16]);

private:
  bool transceive(const uint8_t *apdu, uint8_t len, uint8_t *resp, uint8_t &respLen);

  Adafruit_PN532 &nfc_;
  uint8_t authKeyNo_ = 0xFF;   // 0xFF = pas de session
  uint8_t sesEnc_[16];
  uint8_t sesMac_[16];
  uint8_t ti_[4];
  uint16_t cmdCtr_ = 0;
};
