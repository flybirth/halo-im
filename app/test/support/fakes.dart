import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:linkx_flutter/core/business_api.dart';
import 'package:linkx_flutter/core/runtime_origins.dart';
import 'package:linkx_flutter/core/session_vault.dart';

class MemoryStore implements SecretStore {
  final values = <String, String>{};
  Future<void> Function()? beforeWrite;
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async {
    await beforeWrite?.call();
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async => values.remove(key);
}

typedef Handler = FutureOr<ResponseBody> Function(RequestOptions options);

class FakeAdapter implements HttpClientAdapter {
  FakeAdapter(this.handler);
  final Handler handler;
  final requests = <RequestOptions>[];
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return await handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody reply(dynamic data, {int status = 200}) => ResponseBody.fromString(
  jsonEncode(data),
  status,
  headers: {
    Headers.contentTypeHeader: ['application/json'],
  },
);
ResponseBody ok([dynamic data]) => reply({'code': 0, 'data': data});

AuthSession session({
  String token = 'business-token',
  String user = 'user-a',
}) => AuthSession({
  'token': token,
  'refresh_token': 'refresh-token',
  'im_token': 'im-token',
  'user_id': user,
  'nickname': 'Test',
});

class ApiFixture {
  ApiFixture(Handler handler) {
    adapter = FakeAdapter(handler);
    dio.httpClientAdapter = adapter;
    vault = SessionVault(store)..deviceId = 'installation-test';
    origins =
        RuntimeOrigins(
            documentUrl: 'https://config.example.test/domains.json',
            dio: dio,
            store: store,
          )
          ..current = Uri.parse('https://im.example.test')
          ..origins = [Uri.parse('https://im.example.test')];
    api = BusinessApi(dio: dio, origins: origins, vault: vault, platformId: 2);
  }
  final store = MemoryStore();
  final dio = Dio();
  late final FakeAdapter adapter;
  late final SessionVault vault;
  late final RuntimeOrigins origins;
  late final BusinessApi api;
}
