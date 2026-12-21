import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import 'protocol.dart';

/// Erreur lisible : [code] est traduit dans l'interface (door.err.<code>).
class DoorException implements Exception {
  const DoorException(this.code, [this.detail]);
  final String code;
  final String? detail;

  @override
  String toString() => detail == null ? code : '$code ($detail)';
}

/// Liaison Bluetooth avec un lecteur Solea Door.
class DoorLink {
  DoorLink._(this.device, this._info, this._rx, this._tx);

  static final serviceUuid = Guid('5a1e0d00-f10e-4c7a-9b6e-0d00f1e00001');
  static final infoUuid = Guid('5a1e0d00-f10e-4c7a-9b6e-0d00f1e00002');
  static final rxUuid = Guid('5a1e0d00-f10e-4c7a-9b6e-0d00f1e00003');
  static final txUuid = Guid('5a1e0d00-f10e-4c7a-9b6e-0d00f1e00004');

  final BluetoothDevice device;
  final BluetoothCharacteristic _info;
  final BluetoothCharacteristic _rx;
  final BluetoothCharacteristic _tx;
  final _messages = StreamController<String>.broadcast();
  final _buffer = <int>[];
  StreamSubscription<List<int>>? _sub;

  /// Vérifie que le Bluetooth est disponible et allumé.
  static Future<void> ensureBluetooth() async {
    if (!await FlutterBluePlus.isSupported) throw const DoorException('ble_unsupported');
    var state = FlutterBluePlus.adapterStateNow;
    if (state == BluetoothAdapterState.unknown) {
      state = await FlutterBluePlus.adapterState.where((s) => s != BluetoothAdapterState.unknown).first.timeout(
            const Duration(seconds: 3),
            onTimeout: () => BluetoothAdapterState.unknown,
          );
    }
    if (state != BluetoothAdapterState.on) {
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        try {
          await FlutterBluePlus.turnOn();
          return;
        } catch (_) {}
      }
      throw const DoorException('bluetooth_off');
    }
  }

  /// Cherche la porte « SoleaDoor-<suffix> » (suffix = identifiant de la porte, ou NEW).
  static Future<BluetoothDevice> find(String suffix, {Duration timeout = const Duration(seconds: 10)}) async {
    await ensureBluetooth();
    final name = 'SoleaDoor-$suffix';
    final completer = Completer<BluetoothDevice>();
    final sub = FlutterBluePlus.onScanResults.listen((results) {
      for (final r in results) {
        final n = r.advertisementData.advName.isNotEmpty ? r.advertisementData.advName : r.device.platformName;
        if (n == name && !completer.isCompleted) completer.complete(r.device);
      }
    });
    try {
      await FlutterBluePlus.startScan(withServices: [serviceUuid], timeout: timeout);
      return await completer.future.timeout(timeout, onTimeout: () => throw const DoorException('not_found'));
    } finally {
      await sub.cancel();
      await FlutterBluePlus.stopScan();
    }
  }

  static Future<DoorLink> connect(BluetoothDevice device) async {
    try {
      await device.connect(timeout: const Duration(seconds: 12), autoConnect: false);
    } catch (e) {
      throw DoorException('connect_failed', '$e');
    }
    try {
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        try {
          await device.requestMtu(247);
        } catch (_) {}
      }
      final services = await device.discoverServices();
      final svc = services.firstWhere((s) => s.uuid == serviceUuid,
          orElse: () => throw const DoorException('not_a_door'));
      BluetoothCharacteristic ch(Guid id) => svc.characteristics.firstWhere((c) => c.uuid == id,
          orElse: () => throw const DoorException('not_a_door'));
      final link = DoorLink._(device, ch(infoUuid), ch(rxUuid), ch(txUuid));
      await link._listen();
      return link;
    } catch (e) {
      await device.disconnect();
      rethrow;
    }
  }

  Future<void> _listen() async {
    _sub = _tx.onValueReceived.listen((v) {
      if (v.isEmpty) return;
      _buffer.addAll(v.sublist(1));
      if (v[0] == 0) {
        final msg = utf8.decode(_buffer, allowMalformed: true);
        _buffer.clear();
        _messages.add(msg);
      }
    });
    device.cancelWhenDisconnected(_sub!);
    await _tx.setNotifyValue(true);
  }

  Future<DoorInfo> info() async {
    final raw = utf8.decode(await _info.read(), allowMalformed: true);
    final info = DoorInfo.parse(raw);
    if (info == null) throw const DoorException('not_a_door');
    return info;
  }

  Future<void> send(String msg) async {
    final mtu = device.mtuNow;
    final chunk = (mtu > 24 ? mtu : 23) - 3 - 1;
    for (final f in Protocol.frames(msg, chunk)) {
      await _rx.write(f, withoutResponse: false);
    }
  }

  /// Prochain message reçu de la porte.
  Future<String> next({Duration timeout = const Duration(seconds: 8)}) =>
      _messages.stream.first.timeout(timeout, onTimeout: () => throw const DoorException('timeout'));

  /// Envoie un message et attend la réponse.
  Future<String> request(String msg, {Duration timeout = const Duration(seconds: 8)}) async {
    final reply = next(timeout: timeout);
    try {
      await send(msg);
    } catch (_) {
      reply.ignore();
      rethrow;
    }
    return reply;
  }

  Future<void> close() async {
    await _sub?.cancel();
    await _messages.close();
    try {
      await device.disconnect();
    } catch (_) {}
  }
}
