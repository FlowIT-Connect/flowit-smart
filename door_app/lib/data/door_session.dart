import 'dart:async';

import '../core/ble_door.dart';
import '../core/protocol.dart';
import 'backend.dart';

/// Étapes affichées pendant une opération à la porte.
enum DoorStep { searching, connecting, syncing, opening, waitingCard, saving, history, done }

/// Opérations devant la porte. Le téléphone relaie, la porte et le serveur vérifient.
class DoorSession {
  DoorSession(this.backend, {this.onStep});

  final Backend backend;
  final void Function(DoorStep step)? onStep;

  void _step(DoorStep s) => onStep?.call(s);

  Future<DoorLink> _connect(String suffix) async {
    _step(DoorStep.searching);
    final device = await DoorLink.find(suffix);
    _step(DoorStep.connecting);
    return DoorLink.connect(device);
  }

  /// Envoie la dernière liste signée (heure + badges + clés révoquées).
  Future<void> _sync(DoorLink link, String doorId) async {
    _step(DoorStep.syncing);
    final payload = await backend.syncPayload(doorId);
    if (payload == null) return;
    final r = await link.request(payload);
    // Une liste plus ancienne que celle de la porte n'est pas une erreur pour l'utilisateur.
    if (r.startsWith('ERR|') && r != 'ERR|LISTE_ANCIENNE') throw DoorException('door', r.substring(4));
  }

  /// Remonte l'historique de la porte au serveur (si le téléphone a Internet).
  Future<void> _relayHistory(DoorLink link, String doorId) async {
    _step(DoorStep.history);
    for (var i = 0; i < 25; i++) {
      final log = await link.request('LOG');
      if (!log.startsWith('LOG|') || !Protocol.logHasEvents(log)) return;
      final String ack;
      try {
        ack = await backend.uploadLog(doorId, log);
      } catch (_) {
        return; // hors ligne : la porte garde son historique pour le prochain téléphone
      }
      final r = await link.request(ack);
      if (!r.startsWith('OK|ACK|') || r == 'OK|ACK|0') return;
    }
  }

  Future<String> _keyCommand(DoorLink link, String verb, DoorKey key) async {
    final info = await link.info();
    final r = await link.request(Protocol.keyCommand(verb, key, key.doorUid, info.nonce));
    if (r.startsWith('ERR|')) throw DoorException('door', r.substring(4));
    return r;
  }

  /// Ouvrir la porte avec ma clé virtuelle.
  Future<void> open(DoorKey key) async {
    final link = await _connect(key.doorUid);
    try {
      await _sync(link, key.doorId);
      _step(DoorStep.opening);
      await _keyCommand(link, 'OPEN', key);
      try {
        await _relayHistory(link, key.doorId);
      } catch (_) {}
      _step(DoorStep.done);
    } finally {
      await link.close();
    }
  }

  /// Ajouter un badge NTAG 424 DNA neuf (gestionnaire) : la porte le configure, le serveur l'enregistre.
  Future<String> enrollCard(DoorKey key, {String? label, String? holderId, bool allDoors = true}) async {
    final link = await _connect(key.doorUid);
    try {
      await _sync(link, key.doorId);
      final r = await _keyCommand(link, 'ENROLL', key);
      if (r != 'OK|ENROLL_WAIT') throw DoorException('door', r);
      _step(DoorStep.waitingCard);
      final done = await link.next(timeout: const Duration(seconds: 25));
      if (!done.startsWith('ENROLLED|')) throw DoorException('door', done.replaceFirst('ERR|', ''));
      final uid = done.substring(9);
      _step(DoorStep.saving);
      await backend.addCard(key.doorId, uid, label: label, holderId: holderId, allDoors: allDoors);
      await _sync(link, key.doorId); // la porte reçoit tout de suite la liste avec le nouveau badge
      _step(DoorStep.done);
      return uid;
    } finally {
      await link.close();
    }
  }

  /// Mettre à jour la porte (liste + historique) sans l'ouvrir.
  Future<void> refresh(DoorKey key) async {
    final link = await _connect(key.doorUid);
    try {
      await _sync(link, key.doorId);
      await _relayHistory(link, key.doorId);
      _step(DoorStep.done);
    } finally {
      await link.close();
    }
  }

  /// Installer un lecteur neuf (annoncé « SoleaDoor-NEW ») sur une porte créée dans l'appli.
  Future<void> install(String doorId) async {
    final setup = await backend.setupPayload(doorId);
    final doorUid = setup.split('|')[1];
    var link = await _connect('NEW');
    try {
      final info = await link.info();
      if (!info.setupMode) throw const DoorException('already_installed');
      final r = await link.request(setup);
      if (!r.startsWith('OK|SETUP|')) throw DoorException('door', r.replaceFirst('ERR|', ''));
      _step(DoorStep.saving);
      await backend.markPaired(doorId, r.substring(9));
    } finally {
      await link.close();
    }
    // Le lecteur redémarre sous son nouveau nom : on lui envoie aussitôt sa première liste.
    await Future<void>.delayed(const Duration(seconds: 4));
    link = await _connect(doorUid);
    try {
      await _sync(link, doorId);
      _step(DoorStep.done);
    } finally {
      await link.close();
    }
  }
}
