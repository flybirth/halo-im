import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'realtime_socket.dart';

Future<RealtimeSocket> openRealtimeSocket(Uri uri) async {
  final socket = web.WebSocket(uri.toString());
  final result = _BrowserRealtimeSocket(socket);
  try {
    await result.ready.future.timeout(const Duration(seconds: 10));
    final actual = Uri.parse(socket.url);
    if (actual.scheme != uri.scheme ||
        actual.host != uri.host ||
        actual.port != uri.port ||
        actual.path != uri.path) {
      throw StateError('Unexpected realtime endpoint');
    }
    return result;
  } catch (_) {
    await result.close();
    rethrow;
  }
}

class _BrowserRealtimeSocket implements RealtimeSocket {
  _BrowserRealtimeSocket(this._socket) {
    _socket.onopen = ((web.Event _) => ready.complete()).toJS;
    _socket.onmessage = ((web.MessageEvent event) {
      final value = event.data;
      if (value != null && value.isA<JSString>() && !_messages.isClosed) {
        _messages.add((value as JSString).toDart);
      }
    }).toJS;
    _socket.onerror = ((web.Event _) {
      if (!ready.isCompleted) {
        ready.completeError(StateError('Connection failed'));
      }
      _finish();
    }).toJS;
    _socket.onclose = ((web.CloseEvent _) {
      if (!ready.isCompleted) {
        ready.completeError(StateError('Connection closed'));
      }
      _finish();
    }).toJS;
  }

  final web.WebSocket _socket;
  final ready = Completer<void>();
  final _messages = StreamController<String>();

  @override
  Stream<String> get messages => _messages.stream;

  @override
  void send(String message) {
    if (_socket.readyState != web.WebSocket.OPEN) {
      throw StateError('Socket closed');
    }
    _socket.send(message.toJS);
  }

  void _finish() {
    if (!_messages.isClosed) unawaited(_messages.close());
  }

  @override
  Future<void> close() async {
    _socket.onopen = null;
    _socket.onmessage = null;
    _socket.onerror = null;
    _socket.onclose = null;
    _socket.close();
    _finish();
  }
}
