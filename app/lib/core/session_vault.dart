import 'dart:convert';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

abstract interface class SecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class PlatformSecretStore implements SecretStore {
  const PlatformSecretStore();
  static const _storage = FlutterSecureStorage();
  @override
  Future<String?> read(String key) => _storage.read(key: key);
  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);
  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

class AuthSession {
  AuthSession(Map<String, dynamic> payload) : data = Map.unmodifiable(payload);
  final Map<String, dynamic> data;
  String get token => data['token']?.toString() ?? '';
  String get refreshToken => data['refresh_token']?.toString() ?? '';
  String get imToken => data['im_token']?.toString() ?? '';
  String get userId => data['user_id']?.toString() ?? '';
  bool get complete =>
      [token, refreshToken, imToken, userId].every((value) => value.isNotEmpty);
  AuthSession merge(Map<String, dynamic> payload) =>
      AuthSession({...data, ...payload});
  Map<String, dynamic> get profile => Map.of(data)
    ..removeWhere(
      (key, _) => ['token', 'refresh_token', 'im_token'].contains(key),
    );
}

class SessionVault {
  SessionVault(this.store);
  final SecretStore store;
  static const _sessionKey = 'linkx_flutter_session_v1';
  AuthSession? session;
  String deviceId = '';
  int generation = 0;
  Future<void> _writes = Future.value();

  Future<void> _serialize(Future<void> Function() action) {
    final result = _writes.then((_) => action());
    // A failed platform operation must not poison all future storage operations.
    _writes = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<void> load() async {
    final started = generation;
    var installation = await store.read('linkx_flutter_installation') ?? '';
    if (started != generation) return;
    if (installation.isEmpty) {
      final random = Random.secure();
      installation =
          'linkx_${List.generate(24, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
      await store.write('linkx_flutter_installation', installation);
      if (started != generation) return;
    }
    deviceId = installation;
    final encoded = await store.read(_sessionKey);
    // Secure storage can reply after logout or account replacement. Do not
    // revive its old value, or let malformed old data clear the new account.
    if (started != generation) return;
    if (encoded == null) return;
    try {
      final candidate = AuthSession(
        Map<String, dynamic>.from(jsonDecode(encoded) as Map),
      );
      if (candidate.complete) session = candidate;
    } on FormatException {
      await clear();
    } on TypeError {
      await clear();
    }
  }

  Future<void> save(AuthSession value) async {
    if (!value.complete) throw const FormatException('登录凭据不完整，请重新登录');
    final started = generation;
    await _serialize(() async {
      if (started != generation) return;
      await store.write(_sessionKey, jsonEncode(value.data));
      if (started == generation) session = value;
    });
  }

  Future<void> clear() async {
    generation++;
    session = null;
    await _serialize(() => store.delete(_sessionKey));
  }
}
