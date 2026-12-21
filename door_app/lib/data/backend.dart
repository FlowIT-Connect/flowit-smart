import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/config.dart';
import '../core/protocol.dart';

class BackendException implements Exception {
  const BackendException(this.message);
  final String message;
  @override
  String toString() => message;
}

class HomeRef {
  const HomeRef(this.id, this.name, this.role);
  final String id;
  final String name;
  final String role;
  bool get isManager => role == 'owner' || role == 'admin';
}

class Person {
  const Person(this.userId, this.name, this.email, this.role);
  final String userId;
  final String name;
  final String email;
  final String role;
}

class AccessRow {
  const AccessRow(this.id, this.userId, this.label, this.validFrom, this.validTo);
  final int id;
  final String userId;
  final String? label;
  final DateTime validFrom;
  final DateTime? validTo;
}

class CardRow {
  const CardRow(this.id, this.uid, this.label, this.holderId, this.allDoors);
  final String id;
  final String uid;
  final String? label;
  final String? holderId;
  final bool allDoors;
}

class EventRow {
  const EventRow(this.seq, this.at, this.kind, this.ref, this.userId);
  final int seq;
  final DateTime? at;
  final String kind;
  final String? ref;
  final String? userId;
}

/// Accès au serveur Solea (Supabase). Les clés et la dernière liste de chaque porte
/// sont gardées sur le téléphone pour ouvrir sans Internet.
class Backend {
  Backend(this.client);
  final SupabaseClient client;

  String? get userId => client.auth.currentUser?.id;
  Stream<AuthState> get authChanges => client.auth.onAuthStateChange;

  Future<T> _call<T>(Future<T> Function() f) async {
    try {
      return await f();
    } on AuthException catch (e) {
      throw BackendException(e.message);
    } on PostgrestException catch (e) {
      throw BackendException(e.message);
    }
  }

  // ---------- Compte ----------
  Future<void> signIn(String email, String password) =>
      _call(() => client.auth.signInWithPassword(email: email.trim(), password: password));

  Future<void> signUp(String email, String password, String name) => _call(() => client.auth.signUp(
        email: email.trim(),
        password: password,
        data: {'display_name': name.trim()},
        emailRedirectTo: kIsWeb ? null : AppConfig.authRedirectMobile,
      ));

  Future<void> resetPassword(String email) => _call(() =>
      client.auth.resetPasswordForEmail(email.trim(), redirectTo: kIsWeb ? null : AppConfig.authRedirectMobile));

  Future<void> signOut() async {
    final p = await SharedPreferences.getInstance();
    await p.remove('door.keys');
    await client.auth.signOut();
  }

  // ---------- Clés ----------
  /// Mes clés : depuis le serveur si possible, sinon la copie gardée sur le téléphone.
  Future<(List<DoorKey>, bool online)> myKeys() async {
    final p = await SharedPreferences.getInstance();
    try {
      final rows = await client.rpc('door_my_keys') as List<dynamic>;
      final keys = rows.map((r) => DoorKey.fromJson(Map<String, dynamic>.from(r as Map))).toList();
      await p.setString('door.keys', jsonEncode(keys.map((k) => k.toJson()).toList()));
      return (keys, true);
    } catch (_) {
      final raw = p.getString('door.keys');
      if (raw == null) return (<DoorKey>[], false);
      final keys = (jsonDecode(raw) as List)
          .map((j) => DoorKey.fromJson(Map<String, dynamic>.from(j as Map)))
          .where((k) => !k.expired)
          .toList();
      return (keys, false);
    }
  }

  Future<List<HomeRef>> myHomes() => _call(() async {
        final rows = await client.from('home_members').select('home_id, role, homes(name)').eq('user_id', userId!);
        return [
          for (final r in rows)
            HomeRef(r['home_id'] as String, ((r['homes'] as Map?)?['name'] as String?) ?? '', r['role'] as String),
        ];
      });

  // ---------- Synchronisation relayée ----------
  /// Liste signée pour la porte ; gardée sur le téléphone pour l'utiliser hors ligne.
  Future<String?> syncPayload(String doorId) async {
    final p = await SharedPreferences.getInstance();
    try {
      final s = await client.rpc('door_sync_payload', params: {'p_door_id': doorId}) as String;
      await p.setString('door.sync.$doorId', s);
      return s;
    } catch (_) {
      return p.getString('door.sync.$doorId');
    }
  }

  Future<String> uploadLog(String doorId, String log) => _call(() async =>
      await client.rpc('door_upload_log', params: {'p_door_id': doorId, 'p_payload': log}) as String);

  // ---------- Gestion (propriétaire, administrateur) ----------
  Future<String> createDoor(String homeId, String name) => _call(() async =>
      await client.rpc('door_create', params: {'p_home_id': homeId, 'p_name': name}) as String);

  Future<String> setupPayload(String doorId) => _call(() async =>
      await client.rpc('door_setup_payload', params: {'p_door_id': doorId}) as String);

  Future<void> markPaired(String doorId, String firmware) =>
      _call(() => client.rpc('door_mark_paired', params: {'p_door_id': doorId, 'p_fw': firmware}));

  Future<void> resetDoor(String doorId) => _call(() => client.rpc('door_reset', params: {'p_door_id': doorId}));

  Future<Map<String, dynamic>?> door(String doorId) => _call(() async =>
      await client.from('door_doors').select().eq('id', doorId).maybeSingle());

  Future<List<Person>> people(String homeId) => _call(() async {
        final rows = await client.rpc('door_home_people', params: {'p_home_id': homeId}) as List<dynamic>;
        return [
          for (final r in rows)
            Person(r['user_id'] as String, (r['display_name'] as String?) ?? '', (r['email'] as String?) ?? '',
                r['role'] as String),
        ];
      });

  Future<List<AccessRow>> access(String doorId) => _call(() async {
        final rows = await client
            .from('door_access')
            .select()
            .eq('door_id', doorId)
            .isFilter('revoked_at', null)
            .order('created_at');
        return [
          for (final r in rows)
            AccessRow(
              (r['id'] as num).toInt(),
              r['user_id'] as String,
              r['label'] as String?,
              DateTime.parse(r['valid_from'] as String).toLocal(),
              r['valid_to'] == null ? null : DateTime.parse(r['valid_to'] as String).toLocal(),
            ),
        ];
      });

  Future<void> grant(String doorId, String userId, {String? label, DateTime? from, DateTime? to}) =>
      _call(() => client.rpc('door_grant', params: {
            'p_door_id': doorId,
            'p_user_id': userId,
            'p_label': label,
            'p_valid_from': from?.toUtc().toIso8601String(),
            'p_valid_to': to?.toUtc().toIso8601String(),
          }));

  Future<void> revoke(int accessId) => _call(() => client.rpc('door_revoke', params: {'p_access_id': accessId}));

  Future<List<CardRow>> cards(String homeId, String doorId) => _call(() async {
        final rows = await client
            .from('door_cards')
            .select()
            .eq('home_id', homeId)
            .isFilter('revoked_at', null)
            .order('created_at');
        return [
          for (final r in rows)
            if (r['door_id'] == null || r['door_id'] == doorId)
              CardRow(r['id'] as String, r['card_uid'] as String, r['label'] as String?, r['holder_id'] as String?,
                  r['door_id'] == null),
        ];
      });

  Future<void> addCard(String doorId, String uid, {String? label, String? holderId, bool allDoors = true}) =>
      _call(() => client.rpc('door_add_card', params: {
            'p_door_id': doorId,
            'p_card_uid': uid,
            'p_label': label,
            'p_holder_id': holderId,
            'p_all_doors': allDoors,
          }));

  Future<void> revokeCard(String cardId) => _call(() => client.rpc('door_revoke_card', params: {'p_card_id': cardId}));

  Future<List<EventRow>> events(String doorId) => _call(() async {
        final rows = await client
            .from('door_events')
            .select()
            .eq('door_id', doorId)
            .order('seq', ascending: false)
            .limit(300);
        return [
          for (final r in rows)
            EventRow(
              (r['seq'] as num).toInt(),
              r['happened_at'] == null ? null : DateTime.parse(r['happened_at'] as String).toLocal(),
              r['kind'] as String,
              r['ref'] as String?,
              r['user_id'] as String?,
            ),
        ];
      });
}
