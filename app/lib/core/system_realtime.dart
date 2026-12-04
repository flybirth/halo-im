import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'business_api.dart';

/// The existing gateway authorizes live subscriptions through the existing
/// /front/api/live/realtime/authorize endpoint. It is not a second client API.
abstract interface class RealtimeSocket {
  Stream<dynamic> get messages;
  void send(String message);
  Future<void> close();
}

typedef RealtimeSocketFactory = Future<RealtimeSocket> Function(Uri uri);

class SystemRealtimeSubscription {
  SystemRealtimeSubscription._(
    this._client,
    this.channel,
    this._onEvent,
    this._onResync,
  );
  final SystemRealtimeClient _client;
  final String channel;
  final void Function(Json) _onEvent;
  final void Function() _onResync;
  bool _disposed = false;
  bool active = false;

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    active = false;
    _client._unsubscribe(this);
  }
}

/// Mobile adapter for services/system-realtime.js and realtime-gateway/server.mjs.
/// A client belongs to one login generation; it never reconnects as a new user.
/// HTTP snapshots/polling remain the source of truth, including during outages.
class SystemRealtimeClient {
  SystemRealtimeClient({
    required this.api,
    RealtimeSocketFactory? socketFactory,
    this.connectTimeout = const Duration(seconds: 10),
    this.subscriptionTimeout = const Duration(seconds: 5),
    this.heartbeatInterval = const Duration(seconds: 25),
    this.reconnectDelays = const [
      Duration(seconds: 1),
      Duration(seconds: 2),
      Duration(seconds: 4),
      Duration(seconds: 8),
      Duration(seconds: 15),
      Duration(seconds: 30),
    ],
  }) : _socketFactory = socketFactory ?? _openSocket;

  final BusinessApi api;
  final RealtimeSocketFactory _socketFactory;
  final Duration connectTimeout, subscriptionTimeout, heartbeatInterval;
  final List<Duration> reconnectDelays;
  final _subscriptions = <String, Set<SystemRealtimeSubscription>>{};
  final _sequences = <String, int>{};
  final _seen = <String>{};
  final _subscribeRequests = <String, String>{};
  final _subscribeTimers = <String, Timer>{};
  RealtimeSocket? _socket;
  StreamSubscription<dynamic>? _listener;
  Completer<bool>? _connecting;
  Timer? _connectTimer, _heartbeatTimer, _reconnectTimer;
  String? _owner, _connectionToken;
  int? _sessionGeneration;
  int _epoch = 0, _attempt = 0, _request = 0, _lastSequence = 0;
  int _missedHeartbeats = 0;
  bool _ready = false, _disposed = false;

  bool get connected =>
      !_disposed &&
      _ready &&
      _validSession &&
      _connectionToken == api.vault.session!.token;
  bool get _validSession =>
      api.vault.session != null &&
      api.vault.session!.userId == _owner &&
      api.vault.session!.token.isNotEmpty &&
      api.vault.generation == _sessionGeneration;

  /// Returns immediately with an owned subscription. Failed connection/auth is
  /// retried in the background, never blocking the HTTP/player fallback.
  Future<SystemRealtimeSubscription> subscribeLive(
    String streamId, {
    required void Function(Json event) onEvent,
    required void Function() onResync,
  }) {
    if (_disposed) throw StateError('实时连接已关闭');
    if (!RegExp(r'^[A-Za-z0-9_.:-]+$').hasMatch(streamId)) {
      throw const FormatException('直播标识无效');
    }
    final channel = 'live:$streamId';
    final subscription = SystemRealtimeSubscription._(
      this,
      channel,
      onEvent,
      onResync,
    );
    final peers = _subscriptions.putIfAbsent(channel, () => {});
    subscription.active = peers.any((peer) => peer.active);
    peers.add(subscription);
    if (subscription.active) {
      _resync(channel, only: subscription);
    } else if (connected) {
      _subscribe(channel);
    } else {
      unawaited(connect());
    }
    return Future.value(subscription);
  }

  /// The gateway already allows every logged-in user on the `system` channel.
  Future<SystemRealtimeSubscription> subscribeSystem({
    required void Function(Json event) onEvent,
    required void Function() onResync,
  }) {
    if (_disposed) throw StateError('实时连接已关闭');
    const channel = 'system';
    final subscription = SystemRealtimeSubscription._(
      this,
      channel,
      onEvent,
      onResync,
    );
    final peers = _subscriptions.putIfAbsent(channel, () => {});
    subscription.active = peers.any((peer) => peer.active);
    peers.add(subscription);
    if (subscription.active) {
      _resync(channel, only: subscription);
    } else if (connected) {
      _subscribe(channel);
    } else {
      unawaited(connect());
    }
    return Future.value(subscription);
  }

  /// Completes on gateway `ready`, not just the WebSocket HTTP handshake.
  Future<bool> connect() {
    if (_disposed) return Future.value(false);
    final session = api.vault.session;
    if (_owner == null && session != null && session.token.isNotEmpty) {
      _owner = session.userId;
      _sessionGeneration = api.vault.generation;
    }
    if (!_validSession) {
      dispose();
      return Future.value(false);
    }
    if (_connectionToken != null &&
        _connectionToken != api.vault.session!.token) {
      _drop(reconnect: false);
    }
    if (_ready) return Future.value(true);
    if (_connecting != null) return _connecting!.future;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    final result = Completer<bool>();
    _connecting = result;
    final epoch = ++_epoch;
    _connectTimer = Timer(connectTimeout, () => _lost(epoch));
    unawaited(_connect(epoch));
    return result.future;
  }

  Future<void> _connect(int epoch) async {
    try {
      await api.origins.initialize();
      if (!_current(epoch)) return;
      // api enforces the test origin. Never accept an independent production
      // socket URL, token query parameter, redirect, or downgraded WS endpoint.
      final origin = api.origins.api;
      if (origin.scheme != 'https' ||
          origin.host.isEmpty ||
          origin.userInfo.isNotEmpty ||
          origin.port != 443 ||
          origin.hasQuery ||
          origin.hasFragment ||
          !['', '/'].contains(origin.path)) {
        throw const FormatException('实时服务线路无效');
      }
      final socket = await _socketFactory(
        origin.replace(scheme: 'wss', path: '/realtime/ws'),
      );
      // A timed-out/cancelled factory may still finish. Close its resource and
      // never send the old (or new account's) token down that stale connection.
      if (!_current(epoch)) {
        await _closeSocket(socket);
        return;
      }
      _socket = socket;
      if (api.origins.api != origin) {
        _lost(epoch);
        return;
      }
      _connectionToken = api.vault.session!.token;
      _listener = socket.messages.listen(
        (raw) => _message(epoch, raw),
        onError: (Object _, StackTrace _) => _lost(epoch),
        onDone: () => _lost(epoch),
        cancelOnError: true,
      );
      _send({
        'type': 'auth',
        'request_id': 'auth-${++_request}',
        'token': _connectionToken,
        'client': 'flutter',
        'protocol_version': 1,
        'last_sequence': _lastSequence,
      });
    } catch (_) {
      // Do not log exceptions/frames: socket implementations may include URLs
      // or authentication material in their error text.
      _lost(epoch);
    }
  }

  bool _current(int epoch) {
    if (_disposed || epoch != _epoch) return false;
    if (!_validSession) {
      dispose();
      return false;
    }
    // The gateway retains the auth-frame JWT for later PHP subscribe/replay
    // authorization. Same-user refresh does not change vault.generation, but
    // keeping that old JWT would permanently strand a channel as forbidden.
    if (_connectionToken != null &&
        _connectionToken != api.vault.session!.token) {
      _drop(reconnect: true);
      return false;
    }
    return true;
  }

  bool _send(Json message) {
    if (!_current(_epoch) || _socket == null) return false;
    try {
      _socket!.send(jsonEncode(message));
      return true;
    } catch (_) {
      _lost(_epoch);
      return false;
    }
  }

  void _message(int epoch, dynamic raw) {
    if (!_current(epoch)) return;
    Json event;
    try {
      if (raw is List<int>) {
        if (raw.length > 128 * 1024) return;
        raw = utf8.decode(raw);
      }
      if (raw is! String || raw.length > 128 * 1024) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return;
      event = decoded;
    } catch (_) {
      return;
    }
    final type = event['type'];
    if (type == 'hello') return;
    if (type == 'ready') {
      if (_ready) return;
      _ready = true;
      _attempt = 0;
      _missedHeartbeats = 0;
      _connectTimer?.cancel();
      _connectTimer = null;
      _connecting?.complete(true);
      _connecting = null;
      _heartbeatTimer = Timer.periodic(heartbeatInterval, (_) {
        if (!_current(epoch)) return;
        if (++_missedHeartbeats >= 3) {
          _lost(epoch);
          return;
        }
        _send({
          'type': 'ping',
          'client_time_ms': DateTime.now().millisecondsSinceEpoch,
        });
      });
      for (final channel in _subscriptions.keys.toList()) {
        _subscribe(channel);
      }
      return;
    }
    if (type == 'error') {
      final code = event['code'];
      if (code == 'unauthorized' || code == 'auth_timeout') {
        _lost(epoch);
      } else if (event['channel'] is String) {
        final channel = event['channel'] as String;
        _subscribeTimers.remove(channel)?.cancel();
        _subscribeRequests.remove(channel);
        for (final sub
            in _subscriptions[channel] ?? <SystemRealtimeSubscription>{}) {
          sub.active = false;
        }
        _resync(channel);
      }
      return;
    }
    if (!_ready) return;
    _missedHeartbeats = 0;
    if (type == 'pong' || type == 'resync_complete') return;
    final channel = event['channel'];
    if (channel is! String || !_subscriptions.containsKey(channel)) return;
    if (type == 'subscribed') {
      final expected = _subscribeRequests[channel];
      if (expected == null || event['request_id'] != expected) return;
      _subscribeRequests.remove(channel);
      _subscribeTimers.remove(channel)?.cancel();
      for (final sub in _subscriptions[channel]!) {
        sub.active = true;
      }
      _resync(channel);
      _requestReplay(channel);
      return;
    }
    if (type == 'resync_required') {
      _resync(channel);
      return;
    }
    if (type is! String || !type.startsWith('live.')) return;
    final id = '${event['event_id'] ?? ''}';
    if (id.isNotEmpty && !_seen.add(id)) return;
    if (_seen.length > 2000) _seen.remove(_seen.first);
    final sequence = int.tryParse('${event['sequence'] ?? 0}') ?? 0;
    final previous = _sequences[channel] ?? 0;
    if (previous > 0 && sequence > previous + 1) {
      _resync(channel);
      if (!_current(epoch) || !_subscriptions.containsKey(channel)) return;
      _requestReplay(channel);
    }
    if (sequence > previous) _sequences[channel] = sequence;
    if (sequence > _lastSequence) _lastSequence = sequence;
    for (final sub in _subscriptions[channel]!.toList()) {
      if (_current(epoch) && !sub._disposed) {
        try {
          sub._onEvent(event);
        } catch (_) {
          // A view callback cannot break the shared transport.
        }
      }
    }
  }

  void _subscribe(String channel) {
    if (!connected || _subscribeRequests.containsKey(channel)) return;
    final request = 'sub-${++_request}';
    _subscribeRequests[channel] = request;
    final epoch = _epoch;
    _subscribeTimers[channel] = Timer(subscriptionTimeout, () => _lost(epoch));
    _send({'type': 'subscribe', 'channel': channel, 'request_id': request});
  }

  void _requestReplay(String channel) {
    if (connected && _subscriptions.containsKey(channel)) {
      _send({
        'type': 'resync',
        'channels': [channel],
        'sequences': {channel: _sequences[channel] ?? 0},
      });
    }
  }

  void _resync(String channel, {SystemRealtimeSubscription? only}) {
    final targets = only == null
        ? _subscriptions[channel]?.toList() ?? <SystemRealtimeSubscription>[]
        : [only];
    for (final sub in targets) {
      if (!sub._disposed) {
        try {
          sub._onResync();
        } catch (_) {}
      }
    }
  }

  void _unsubscribe(SystemRealtimeSubscription subscription) {
    final channel = subscription.channel;
    final peers = _subscriptions[channel];
    peers?.remove(subscription);
    if (peers == null || peers.isNotEmpty) return;
    _subscriptions.remove(channel);
    _sequences.remove(channel);
    _subscribeTimers.remove(channel)?.cancel();
    _subscribeRequests.remove(channel);
    if (connected) _send({'type': 'unsubscribe', 'channel': channel});
    if (_subscriptions.isEmpty) _drop(reconnect: false);
  }

  void _lost(int epoch) {
    if (_current(epoch)) _drop(reconnect: true);
  }

  void _drop({required bool reconnect}) {
    _epoch++;
    _ready = false;
    _connectionToken = null;
    _connectTimer?.cancel();
    _connectTimer = null;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    for (final timer in _subscribeTimers.values) {
      timer.cancel();
    }
    _subscribeTimers.clear();
    _subscribeRequests.clear();
    for (final peers in _subscriptions.values) {
      for (final sub in peers) {
        sub.active = false;
      }
    }
    _connecting?.complete(false);
    _connecting = null;
    final listener = _listener;
    _listener = null;
    if (listener != null) unawaited(_cancelListener(listener));
    final socket = _socket;
    _socket = null;
    if (socket != null) unawaited(_closeSocket(socket));
    if (reconnect && !_disposed && _validSession && _subscriptions.isNotEmpty) {
      final delays = reconnectDelays.isEmpty
          ? const [Duration(seconds: 30)]
          : reconnectDelays;
      final index = _attempt < delays.length ? _attempt++ : delays.length - 1;
      _reconnectTimer = Timer(delays[index], () {
        _reconnectTimer = null;
        unawaited(connect());
      });
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _drop(reconnect: false);
    for (final peers in _subscriptions.values) {
      for (final sub in peers) {
        sub._disposed = true;
      }
    }
    _subscriptions.clear();
    _sequences.clear();
    _seen.clear();
  }

  static Future<void> _cancelListener(
    StreamSubscription<dynamic> listener,
  ) async {
    try {
      await listener.cancel();
    } catch (_) {}
  }

  static Future<void> _closeSocket(RealtimeSocket socket) async {
    try {
      await socket.close();
    } catch (_) {}
  }
}

class _IoRealtimeSocket implements RealtimeSocket {
  _IoRealtimeSocket(this.socket);
  final WebSocket socket;
  @override
  Stream<dynamic> get messages => socket;
  @override
  void send(String message) => socket.add(message);
  @override
  Future<void> close() async => socket.close();
}

Future<RealtimeSocket> _openSocket(Uri uri) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  var accepting = true;
  try {
    final pending =
        WebSocket.connect(
          // Uri.port for wss is 0 in this pinned Dart runtime. Its WebSocket
          // upgrader copies that to HTTPS, so make the TLS port explicit.
          uri.replace(port: 443).toString(),
          customClient: _NoRedirectClient(client),
          compression: CompressionOptions.compressionOff,
          maxPayloadLength: 128 * 1024,
        ).then((socket) {
          if (!accepting) {
            unawaited(
              SystemRealtimeClient._closeSocket(_IoRealtimeSocket(socket)),
            );
            throw TimeoutException('实时连接超时');
          }
          return socket;
        });
    final socket = await pending.timeout(const Duration(seconds: 10));
    return _IoRealtimeSocket(socket);
  } finally {
    accepting = false;
    // An upgraded socket is detached from HttpClient and owned by our wrapper.
    client.close(force: true);
  }
}

/// WebSocket.connect uses only openUrl. Disable HTTP redirect following before
/// the upgrade so a redirect can never move the later auth frame to another host.
class _NoRedirectClient implements HttpClient {
  _NoRedirectClient(this.inner);
  final HttpClient inner;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    final request = await inner.openUrl(method, url);
    request.followRedirects = false;
    return request;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
