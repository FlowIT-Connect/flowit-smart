import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Protocole Solea Door (voir door_firmware/PROTOCOLE.md).
/// L'appli ne connaît jamais la clé de la porte : seulement sa propre clé virtuelle,
/// calculée par le serveur et valable 7 jours au plus.
class DoorKey {
  const DoorKey({
    required this.doorId,
    required this.doorName,
    required this.doorUid,
    required this.homeId,
    required this.kid,
    required this.validFrom,
    required this.validTo,
    required this.role,
    required this.keyHex,
  });

  final String doorId;
  final String doorName;
  final String doorUid;
  final String homeId;
  final int kid;
  final int validFrom;
  final int validTo;
  final String role; // m = gestionnaire, u = utilisateur
  final String keyHex;

  bool get isManager => role == 'm';

  bool get expired => validTo < DateTime.now().millisecondsSinceEpoch ~/ 1000;

  factory DoorKey.fromJson(Map<String, dynamic> j) => DoorKey(
        doorId: j['door_id'] as String,
        doorName: j['door_name'] as String,
        doorUid: j['door_uid'] as String,
        homeId: j['home_id'] as String,
        kid: (j['kid'] as num).toInt(),
        validFrom: (j['valid_from'] as num).toInt(),
        validTo: (j['valid_to'] as num).toInt(),
        role: j['role'] as String,
        keyHex: j['key'] as String,
      );

  Map<String, dynamic> toJson() => {
        'door_id': doorId,
        'door_name': doorName,
        'door_uid': doorUid,
        'home_id': homeId,
        'kid': kid,
        'valid_from': validFrom,
        'valid_to': validTo,
        'role': role,
        'key': keyHex,
      };
}

/// Contenu de la caractéristique INFO :
/// SOLEADOOR|uid|version firmware|version liste|heure connue|événements en attente|installation|défi
class DoorInfo {
  const DoorInfo({
    required this.uid,
    required this.firmware,
    required this.listVersion,
    required this.clockKnown,
    required this.pendingEvents,
    required this.setupMode,
    required this.nonce,
  });

  final String uid;
  final String firmware;
  final int listVersion;
  final bool clockKnown;
  final int pendingEvents;
  final bool setupMode;
  final String nonce;

  static DoorInfo? parse(String raw) {
    final f = raw.trim().split('|');
    if (f.length != 8 || f[0] != 'SOLEADOOR') return null;
    return DoorInfo(
      uid: f[1],
      firmware: f[2],
      listVersion: int.tryParse(f[3]) ?? 0,
      clockKnown: f[4] == '1',
      pendingEvents: int.tryParse(f[5]) ?? 0,
      setupMode: f[6] == '1',
      nonce: f[7],
    );
  }
}

class Protocol {
  static Uint8List hexToBytes(String hex) {
    final out = Uint8List(hex.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      out[i] = int.parse(hex.substring(2 * i, 2 * i + 2), radix: 16);
    }
    return out;
  }

  static String hmacHex(List<int> key, String msg) => Hmac(sha256, key).convert(utf8.encode(msg)).toString();

  /// OPEN ou ENROLL : la clé virtuelle signe le défi aléatoire que la porte vient de donner.
  static String keyCommand(String verb, DoorKey k, String doorUid, String nonce) {
    final mac = hmacHex(hexToBytes(k.keyHex), '$verb|$doorUid|$nonce');
    return '$verb|${k.kid}|${k.validFrom}|${k.validTo}|${k.role}|$mac';
  }

  /// Découpe un message en morceaux : 1er octet 0x01 = suite à venir, 0x00 = dernier.
  static List<Uint8List> frames(String msg, int chunk) {
    final data = utf8.encode(msg);
    final out = <Uint8List>[];
    var pos = 0;
    do {
      final n = (data.length - pos) < chunk ? data.length - pos : chunk;
      final f = Uint8List(n + 1);
      f[0] = pos + n < data.length ? 1 : 0;
      f.setRange(1, n + 1, data, pos);
      out.add(f);
      pos += n;
    } while (pos < data.length);
    return out;
  }

  static bool logHasEvents(String log) => log.contains('\nE|');
}
