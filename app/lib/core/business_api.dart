import 'dart:convert';

import 'package:dio/dio.dart';

import 'api_error.dart';
import 'runtime_origins.dart';
import 'session_vault.dart';

typedef Json = Map<String, dynamic>;

class BusinessApi {
  BusinessApi({
    required this.dio,
    required this.origins,
    required this.vault,
    required this.platformId,
  });
  final Dio dio;
  final RuntimeOrigins origins;
  final SessionVault vault;
  final int platformId;
  Future<AuthSession>? _refreshing;
  int? _refreshGeneration;
  CancelToken? _refreshCancel;

  /// The restore call did not finish. Drop it so the next try can use
  /// another line instead of waiting on this same request.
  void abandonRefresh() {
    final cancel = _refreshCancel;
    _refreshCancel = null;
    _refreshing = null;
    _refreshGeneration = null;
    if (cancel != null && !cancel.isCancelled) {
      cancel.cancel('switch line');
    }
  }
  void Function()? onSessionExpired;

  Future<dynamic> loadAppConfig() async {
    await origins.initialize();
    final probe = origins.takeInitialAppConfig();
    if (probe != null) return decode(probe);
    return request('GET', '/front/api/app_config', {}, authenticated: false);
  }

  Future<dynamic> get(String route, [Json params = const {}]) =>
      request('GET', route, params);
  Future<dynamic> post(String route, [Json data = const {}]) =>
      request('POST', route, data);

  Future<dynamic> uploadAvatar(String path, {String? groupId}) => request(
    'POST',
    groupId == null
        ? '/front/api/user/upload_avatar'
        : '/front/api/group/upload_avatar',
    const {},
    multipart: () async => FormData.fromMap({
      'group_id': ?groupId,
      'file': await MultipartFile.fromFile(path),
    }),
  );

  Future<dynamic> request(
    String method,
    String route,
    Json data, {
    bool authenticated = true,
    bool retryAuth = true,
    Future<FormData> Function()? multipart,
    CancelToken? cancelToken,
    Duration? connectTimeout,
    Duration? receiveTimeout,
    Duration? sendTimeout,
  }) async {
    if (!route.startsWith('/front/api/') ||
        route.contains('..') ||
        route.contains('?') ||
        route.contains('#')) {
      throw ArgumentError.value(
        route,
        'route',
        'Expected an existing business API path',
      );
    }
    final requestGeneration = vault.generation;
    final token = authenticated ? vault.session?.token : null;
    await origins.initialize();
    try {
      final body = multipart == null ? data : await multipart();
      if (authenticated && requestGeneration != vault.generation) {
        throw const ApiError('登录会话已改变，请重试');
      }
      final response = await dio.request(
        origins.api.resolve(route).toString(),
        cancelToken: cancelToken,
        data: method == 'GET' ? null : body,
        queryParameters: method == 'GET' ? data : null,
        options: Options(
          method: method,
          responseType: ResponseType.plain,
          followRedirects: false,
          validateStatus: (_) => true,
          connectTimeout: connectTimeout,
          receiveTimeout: receiveTimeout,
          sendTimeout: sendTimeout,
          headers: {
            if (multipart == null) 'Content-Type': 'application/json',
            'X-App-Language': 'zh-CN',
            if (token != null && token.isNotEmpty)
              'Authorization': 'Bearer $token',
          },
        ),
      );
      if (authenticated && requestGeneration != vault.generation) {
        throw const ApiError('登录会话已改变，请重试');
      }
      return decode(response);
    } on DioException catch (error) {
      throw ApiError(
        '网络连接失败，请检查网络后重试',
        retryable: const {
          DioExceptionType.connectionTimeout,
          DioExceptionType.sendTimeout,
          DioExceptionType.receiveTimeout,
          DioExceptionType.connectionError,
        }.contains(error.type),
      );
    } on ApiError catch (error) {
      if (!error.unauthorized ||
          !authenticated ||
          !retryAuth ||
          requestGeneration != vault.generation) {
        rethrow;
      }
      try {
        // Another concurrent request may already have renewed this exact token.
        if (vault.session?.token == token) await refresh();
      } on ApiError catch (refreshError) {
        if (refreshError.unauthorized &&
            requestGeneration == vault.generation) {
          // clear() invalidates in-memory ownership synchronously. Notify the
          // app now so native push/calls stop even if secure storage is blocked
          // or rejects deletion; persistence still remains an awaited barrier.
          final clearing = vault.clear();
          onSessionExpired?.call();
          await clearing;
        }
        rethrow;
      }
      if (requestGeneration != vault.generation) {
        throw const ApiError('登录会话已改变，请重试');
      }
      return request(
        method,
        route,
        data,
        authenticated: authenticated,
        retryAuth: false,
        multipart: multipart,
        cancelToken: cancelToken,
        connectTimeout: connectTimeout,
        receiveTimeout: receiveTimeout,
        sendTimeout: sendTimeout,
      );
    }
  }

  static dynamic decode(Response<dynamic> response) {
    final status = response.statusCode ?? 0;
    if (status < 200 || status >= 300) {
      throw ApiError(
        status == 401 ? '登录状态已过期' : '服务暂时异常（HTTP $status）',
        statusCode: status,
      );
    }
    dynamic body = response.data;
    if (body is String) {
      try {
        body = jsonDecode(body);
      } on FormatException {
        throw const ApiError('服务响应不完整，请稍后重试');
      }
    }
    if (body is! Map || body['code'] is! num) {
      throw const ApiError('服务响应格式异常，请稍后重试');
    }
    if (body['code'] != 0) {
      final key = body['msg_key']?.toString().trim();
      throw ApiError(
        body['msg']?.toString() ?? '请求失败',
        code: (body['code'] as num).toInt(),
        msgKey: (key == null || key.isEmpty) ? null : key,
      );
    }
    return body['data'];
  }

  Future<AuthSession> refresh({bool forceImToken = false}) {
    final generation = vault.generation;
    final pending = _refreshing;
    if (pending != null && _refreshGeneration == generation) {
      return forceImToken
          ? pending.then((_) {
              if (generation != vault.generation) {
                throw const ApiError('登录会话已改变');
              }
              return refresh(forceImToken: true);
            })
          : pending;
    }
    // A stale account request may still be on the network. It must neither
    // block the new account nor clear that account's single-flight barrier.
    final cancel = CancelToken();
    _refreshCancel = cancel;
    _refreshGeneration = generation;
    late final Future<AuthSession> work;
    work = _refresh(forceImToken, cancel).whenComplete(() {
      if (identical(_refreshing, work)) {
        _refreshing = null;
        _refreshGeneration = null;
        _refreshCancel = null;
      }
    });
    return _refreshing = work;
  }

  Future<AuthSession> _refresh(bool forceImToken, CancelToken cancel) async {
    final old = vault.session;
    final generation = vault.generation;
    if (old == null || old.refreshToken.isEmpty) {
      throw const ApiError('请重新登录', code: 401);
    }
    final data = await request(
      'POST',
      '/front/api/auth/refresh',
      {
        'refresh_token': old.refreshToken,
        'platform_id': platformId,
        'device_id': vault.deviceId,
        'force_im_token': forceImToken,
      },
      authenticated: false,
      retryAuth: false,
      cancelToken: cancel,
      connectTimeout: const Duration(seconds: 6),
      receiveTimeout: const Duration(seconds: 8),
      sendTimeout: const Duration(seconds: 8),
    );
    if (generation != vault.generation) throw const ApiError('登录会话已改变');
    if (data is! Map ||
        data['token'] is! String ||
        (data['token'] as String).isEmpty) {
      throw const ApiError('会话刷新响应不完整');
    }
    final next = old.merge(Map<String, dynamic>.from(data));
    if (!next.complete) throw const ApiError('会话刷新响应不完整');
    await vault.save(next);
    if (generation != vault.generation) throw const ApiError('登录会话已改变');
    return next;
  }
}
