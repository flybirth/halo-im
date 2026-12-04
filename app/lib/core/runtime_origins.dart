import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import 'api_error.dart';
import 'app_environment.dart';
import 'session_vault.dart';

/// Remote line document first. If that document is slow, the saved or
/// packaged list is probed so one stuck address cannot delay every line.
/// A packaged copy is used only when the document cannot be fetched and
/// this install has no saved copy.
///
/// A line is used only after it returns a healthy config. Silence or an
/// explicit refusal does not receive the account login.
class RuntimeOrigins {
  RuntimeOrigins({
    required this.documentUrl,
    required this.dio,
    required this.store,
    this.environment = const AppEnvironment.production(),
    this.bundledOrigins = const [],
    this.webOrigin,
    this.probeLimit = const Duration(seconds: 12),
    this.documentHeadStart = const Duration(seconds: 2),
    this.documentTimeout = const Duration(seconds: 8),
  });
  final String documentUrl;
  final Dio dio;
  final SecretStore store;
  final AppEnvironment environment;
  final List<Uri> bundledOrigins;
  final Uri? webOrigin;
  final Duration probeLimit;
  final Duration documentHeadStart;
  final Duration documentTimeout;
  List<Uri> origins = [];
  Uri? current;
  Future<Uri>? _loading;
  int _selectGeneration = 0;
  int _documentTicket = 0;
  Future<void> _documentWrites = Future<void>.value();
  Response<dynamic>? _initialAppConfig;
  DateTime? _initialAppConfigAt;
  Uri get api {
    final selected = current;
    if (selected == null) throw const ApiError('服务线路尚未就绪');
    if (!environment.allowsOrigin(selected)) {
      throw const ApiError('服务线路与当前环境不匹配，已停止连接');
    }
    return selected;
  }

  Uri get websocket => api.replace(scheme: 'wss', path: '/ws');

  /// The route probe already fetched this public endpoint. Reuse only the
  /// winning route's fresh response once, never a user-specific API response.
  Response<dynamic>? takeInitialAppConfig() {
    final response = _initialAppConfig;
    final receivedAt = _initialAppConfigAt;
    _initialAppConfig = null;
    _initialAppConfigAt = null;
    if (response == null ||
        receivedAt == null ||
        current == null ||
        response.realUri.origin != current!.origin ||
        DateTime.now().difference(receivedAt) > const Duration(seconds: 10)) {
      return null;
    }
    return response;
  }

  static List<Uri> parse(dynamic value) {
    if (value is String) value = jsonDecode(value);
    final entries = value is List
        ? value
        : value is Map
        ? value['domains']
        : null;
    if (entries is! List) return [];
    final result = <Uri>[];
    for (final entry in entries) {
      final raw = entry is String
          ? entry
          : entry is Map
          ? entry['domain']
          : null;
      if (raw is! String) continue;
      final uri = Uri.tryParse(raw.trim().toLowerCase());
      if (uri == null ||
          uri.scheme != 'https' ||
          uri.userInfo.isNotEmpty ||
          uri.port != 443 ||
          uri.hasQuery ||
          uri.hasFragment ||
          !['', '/'].contains(uri.path)) {
        continue;
      }
      final labels = uri.host.split('.');
      if (labels.length < 2 ||
          labels.any(
            (label) =>
                label.length > 63 ||
                !RegExp(r'^[a-z0-9](?:[a-z0-9-]*[a-z0-9])?$').hasMatch(label),
          )) {
        continue;
      }
      final normalized = Uri.parse('https://${uri.host}');
      if (!result.contains(normalized)) result.add(normalized);
    }
    return result;
  }

  Future<Uri> initialize() {
    if (current != null) return Future.value(api);
    // Two callers at startup must share one probe. A second race can crown
    // a different host and overwrite the line the first caller is about to use.
    final pending = _loading;
    if (pending != null) return pending;
    final next = _select();
    _loading = next;
    return next.whenComplete(() {
      if (identical(_loading, next)) _loading = null;
    });
  }

  /// Probe the lines already in hand again. The published list stays, so one
  /// retry does not wait on the line document before those lines can be used.
  void forgetSelection() {
    _selectGeneration++;
    current = null;
    _initialAppConfig = null;
    _initialAppConfigAt = null;
    _loading = null;
  }

  /// The line just used did not answer. The next probe skips it and uses
  /// another line that does. The published list is loaded again only when
  /// none remain.
  void dropCurrent() {
    final failed = current;
    _selectGeneration++;
    current = null;
    _initialAppConfig = null;
    _initialAppConfigAt = null;
    _loading = null;
    if (failed != null) {
      origins.removeWhere((uri) => uri.host == failed.host);
    }
  }

  Future<Uri> _select() async {
    final generation = _selectGeneration;
    if (environment.isTest) {
      // A separate test package uses one explicit origin. Never fetch the
      // production document, read route caches, or fall back to a public line.
      final origin = environment.testOrigin!;
      origins = [origin];
      current = origin;
      return origin;
    }
    final pageOrigin = webOrigin;
    if (pageOrigin != null) {
      origins = [pageOrigin];
      current = pageOrigin;
      return pageOrigin;
    }
    final document = Uri.tryParse(documentUrl);
    if (document == null ||
        document.scheme != 'https' ||
        document.host.isEmpty ||
        document.userInfo.isNotEmpty ||
        document.hasFragment) {
      throw const ApiError('暂时无法连接服务，请稍后重试', retryable: true);
    }
    final cacheKey = 'linkx_origins:$documentUrl';
    // A retry that already dropped one line probes the lines still in hand.
    // It does not wait again on the line document.
    if (origins.isEmpty) {
      await _loadLines(cacheKey, document, generation);
      if (generation != _selectGeneration) return initialize();
    }
    final preferred = await _readStore('linkx_selected_origin');
    final candidates = [...origins];
    final index = candidates.indexWhere((uri) => uri.toString() == preferred);
    // Remembered host still races. Front of the list is not a head start,
    // so a dead favorite cannot delay the line that answers first.
    if (index > 0) candidates.insert(0, candidates.removeAt(index));
    if (candidates.isEmpty) {
      throw const ApiError('无法获取服务线路，请检查网络后重试', retryable: true);
    }
    final winner = await _firstReachable(candidates);
    if (generation != _selectGeneration) return initialize();
    if (winner != null) {
      current = winner;
      // Remembering the winner is optional. A storage failure must not
      // throw away a line that already answered.
      await _writeStore('linkx_selected_origin', winner.toString());
      return winner;
    }
    // Nobody proved this list. Drop it so the next attempt reloads the
    // document, and do not send the account to a host that did not answer.
    origins = [];
    current = null;
    _initialAppConfig = null;
    _initialAppConfigAt = null;
    throw const ApiError('无法获取服务线路，请检查网络后重试', retryable: true);
  }

  /// The account call on [current] succeeded. Remember it even if the earlier
  /// probe write did not land. A test package has one fixed origin.
  Future<void> rememberCurrent() async {
    if (environment.isTest) return;
    final selected = current;
    if (selected == null) return;
    await _writeStore('linkx_selected_origin', selected.toString());
  }

  static const _storeLimit = Duration(seconds: 2);

  Future<String?> _readStore(String key) async {
    try {
      return await store.read(key).timeout(_storeLimit);
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeStore(String key, String value) async {
    try {
      await store.write(key, value).timeout(_storeLimit);
    } catch (_) {}
  }

  Future<void> _loadLines(String cacheKey, Uri document, int generation) async {
    final fetch = _readDocument(document, cacheKey);
    // The head start ends the wait. The document request may still finish
    // and refresh the saved list for the next launch.
    unawaited(fetch.then((_) {}, onError: (Object _, StackTrace _) {}));
    final List<Uri> parsed;
    try {
      parsed = await fetch.timeout(documentHeadStart);
    } on DioException {
      if (generation != _selectGeneration) return;
      await _fillFromSaved(cacheKey, generation);
      return;
    } on TimeoutException {
      if (generation != _selectGeneration) return;
      await _fillFromSaved(cacheKey, generation);
      return;
    } on FormatException {
      if (generation != _selectGeneration) return;
      await _fillFromSaved(cacheKey, generation);
      return;
    } on ApiError {
      if (generation != _selectGeneration) return;
      rethrow;
    }
    if (generation != _selectGeneration) return;
    origins = parsed;
  }

  Future<List<Uri>> _readDocument(Uri document, String cacheKey) async {
    final response = await dio
        .getUri(
          document,
          options: Options(
            followRedirects: false,
            connectTimeout: const Duration(seconds: 6),
            receiveTimeout: const Duration(seconds: 8),
            headers: {'Cache-Control': 'no-cache'},
          ),
        )
        .timeout(documentTimeout);
    final parsed = parse(response.data);
    // An explicit empty document is not a license to revive a stale list.
    if (parsed.isEmpty) {
      throw const ApiError('暂时没有可用的服务线路，请稍后重试');
    }
    _rememberDocument(cacheKey, parsed);
    return parsed;
  }

  void _rememberDocument(String cacheKey, List<Uri> parsed) {
    final ticket = ++_documentTicket;
    final payload = jsonEncode(parsed.map((uri) => uri.toString()).toList());
    final write = _documentWrites.then((_) async {
      if (ticket != _documentTicket) return;
      await _writeStore(cacheKey, payload);
    });
    // Keep the chain alive after a storage failure so a later document can
    // still be saved. An older response must not overwrite a newer one.
    _documentWrites = write.then((_) {}, onError: (Object _, StackTrace _) {});
  }

  Future<void> _fillFromSaved(String cacheKey, int generation) async {
    if (generation != _selectGeneration) return;
    final cached = await _readStore(cacheKey);
    if (generation != _selectGeneration) return;
    if (cached != null) {
      try {
        origins = parse(cached);
      } on FormatException {
        origins = [];
      }
    }
    // Same order as the farm shell: remote document, then the copy packed
    // in this install. A saved remote list stays ahead of that copy.
    if (generation != _selectGeneration) return;
    if (origins.isEmpty) origins = List<Uri>.from(bundledOrigins);
    if (origins.isEmpty) {
      throw const ApiError('无法获取服务线路，请检查网络后重试', retryable: true);
    }
  }

  Future<Uri?> _firstReachable(List<Uri> candidates) {
    // Match the old client's first-success race. A dead domestic route must not
    // add eight seconds per domain before an overseas user can reach login.
    // One request that never answers must not keep the caller waiting either.
    if (candidates.isEmpty) return Future.value(null);
    final result = Completer<Uri?>();
    final cancellation = CancelToken();
    var closed = false;
    var remaining = candidates.length;
    for (final origin in candidates) {
      unawaited(() async {
        try {
          final response = await dio.getUri(
            origin.resolve('/front/api/app_config'),
            cancelToken: cancellation,
            options: Options(
              followRedirects: false,
              connectTimeout: const Duration(seconds: 6),
              receiveTimeout: const Duration(seconds: 8),
              headers: {'Cache-Control': 'no-cache'},
            ),
          );
          final status = response.statusCode ?? 0;
          var body = response.data;
          if (body is String) body = jsonDecode(body);
          final reported = response.realUri.host;
          final sameLine = reported.isEmpty || reported == origin.host;
          if (closed ||
              !sameLine ||
              status < 200 ||
              status >= 300 ||
              body is! Map ||
              body['code'] != 0) {
            return;
          }
          if (closed || result.isCompleted) return;
          closed = true;
          _initialAppConfig = response;
          _initialAppConfigAt = DateTime.now();
          result.complete(origin);
          cancellation.cancel('A published route is reachable');
        } on DioException {
          // Includes probes canceled after another published route succeeds.
        } on FormatException {
          // An HTML/error response is not a healthy business endpoint.
        } finally {
          remaining--;
          if (remaining == 0 && !result.isCompleted) result.complete(null);
        }
      }());
    }
    return result.future.timeout(
      probeLimit,
      onTimeout: () {
        closed = true;
        cancellation.cancel('route probe timed out');
        return null;
      },
    );
  }

  String mediaUrl(String value) {
    final parsed = Uri.tryParse(value);
    if (parsed == null) return '';
    final firstParty =
        parsed.path.startsWith('/uploads/') ||
        parsed.path.startsWith('/object/') ||
        parsed.path == '/front/api/media/avatar';
    if (firstParty &&
        (!parsed.hasAuthority ||
            origins.any((origin) => origin.host == parsed.host))) {
      return api
          .replace(
            path: parsed.path,
            query: parsed.hasQuery ? parsed.query : null,
          )
          .toString();
    }
    return parsed.scheme == 'https' ? value : '';
  }
}
