import 'dart:async';
import 'dart:io';

import 'realtime_socket.dart';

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

Future<RealtimeSocket> openRealtimeSocket(Uri uri) async {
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
              socket.close().then<void>((_) {}, onError: (Object _) {}),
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
