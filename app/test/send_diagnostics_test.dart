import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/core/send_diagnostics.dart';

void main() {
  test(
    'locally generated trace is stable across one span and its recovery',
    () {
      final events = <Map<String, Object>>[];
      final trace = SendDiagnostics(sink: events.add)
        ..contentType = 105
        ..enter(SendStage.sdkSend);
      expect(trace.traceId, matches(r'^lxfs_[0-9a-f]{32}$'));
      final first = trace.operationId(0);
      final recovery = trace.operationId(1);
      expect(first, '${trace.traceId}-0');
      expect(recovery, '${trace.traceId}-1');
      expect(first, isNot(recovery));
      trace.recoveringUpload(
        PlatformException(
          code: '10005',
          message: 'Post "https://private.invalid/object/auth_sign": EOF',
        ),
      );
      trace.succeeded();
      expect(events, hasLength(3));
      expect(events.map((event) => event['trace_id']).toSet(), {trace.traceId});
      expect(trace.operationId(0), first);
      expect(trace.operationId(1), recovery);
      expect(jsonEncode(events), isNot(contains('private')));
    },
  );

  test('independent spans have independent 128-bit correlation values', () {
    final ids = List.generate(64, (_) => SendDiagnostics().traceId);
    expect(ids.toSet(), hasLength(ids.length));
    expect(ids, everyElement(matches(r'^lxfs_[0-9a-f]{32}$')));
  });

  test('operation IDs reject any retry index outside the supported budget', () {
    final trace = SendDiagnostics();
    for (final index in [-1, -1000, 4, 1000, 1 << 60]) {
      expect(() => trace.operationId(index), throwsRangeError);
    }
    expect(trace.operationId(0), endsWith('-0'));
    expect(trace.operationId(1), endsWith('-1'));
    expect(trace.operationId(2), endsWith('-2'));
    expect(trace.operationId(3), endsWith('-3'));
  });

  test('exception and details cannot supply a correlation ID', () {
    final events = <Map<String, Object>>[];
    final trace = SendDiagnostics(sink: events.add);
    trace.failed(
      PlatformException(
        code: '10005',
        message: 'private lxfs_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
        details: {'trace_id': 'private-customer-message-id'},
      ),
      StackTrace.empty,
    );
    expect(events.single['trace_id'], trace.traceId);
    expect(
      events.single['trace_id'],
      isNot('lxfs_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'),
    );
    expect(jsonEncode(events), isNot(contains('private')));
    expect(jsonEncode(events), isNot(contains('customer')));
  });

  test(
    'send diagnostics expose only fixed categories and bounded SDK code',
    () {
      final events = <Map<String, Object>>[];
      final trace = SendDiagnostics(sink: events.add)..contentType = 105;
      trace.enter(SendStage.sdkSend);
      trace.failed(
        PlatformException(
          code: '10002',
          message: 'upload failed https://secret.test/path?token=secret /private/customer.pdf',
          details: {'account': 'private-user', 'token': 'private-token'},
        ),
        StackTrace.fromString(
          'package:linkx_flutter/im/chat_controller.dart:413:8\n/private/customer.pdf',
        ),
        progress: 1000,
      );
      expect(events.last['category'], 'upload');
      expect(events.last['code'], 10002);
      expect(events.last['progress'], 100);
      expect(events.last['site'], 'im/chat_controller.dart:413');
      expect(jsonEncode(events), isNot(contains('private')));
      expect(jsonEncode(events), isNot(contains('secret')));
      expect(jsonEncode(events), isNot(contains('customer')));
    },
  );

  test('arbitrary codes and exception text never leak through diagnostics', () {
    for (final code in [
      'user-123',
      '1234567890',
      'token=private',
      '10002\nsecret',
    ]) {
      final events = <Map<String, Object>>[];
      final trace = SendDiagnostics(sink: events.add);
      trace.failed(
        PlatformException(code: code, message: 'private-token'),
        StackTrace.empty,
      );
      expect(events.single.containsKey('code'), isFalse);
      expect(jsonEncode(events), isNot(contains('private')));
    }
  });

  test(
    'wrapped network reasons keep neither signed URL nor network address',
    () {
      final events = <Map<String, Object>>[];
      final trace = SendDiagnostics(sink: events.add)..enter(SendStage.sdkSend);
      trace.failed(
        PlatformException(
          code: '10005',
          message: 'Put "https://private.test/secret?signature=private": read tcp 10.0.0.1:123: connection reset by peer',
        ),
        StackTrace.empty,
      );
      expect(events.last['reason'], 'connection_reset');
      expect(events.last['http_method'], 'put');
      expect(jsonEncode(events), isNot(contains('private')));
      expect(jsonEncode(events), isNot(contains('10.0.0.1')));
    },
  );

  test(
    'only one terminal outcome and a throwing diagnostic sink cannot fail send',
    () {
      final events = <Map<String, Object>>[];
      final trace = SendDiagnostics(sink: events.add);
      trace.enter(SendStage.queue);
      trace.failed(StateError('private'), StackTrace.empty);
      trace.failed(StateError('private'), StackTrace.empty);
      trace.succeeded();
      expect(events.where((e) => e['outcome'] == 'failure'), hasLength(1));
      expect(events.last['category'], 'queue_callback');
      expect(
        () =>
            SendDiagnostics(sink: (_) => throw StateError('sink')).succeeded(),
        returnsNormally,
      );
    },
  );

  test(
    'native upload control-plane routes produce only fixed phase values',
    () {
      for (final entry in const {
        'part_limit': 'part_limit',
        'initiate_multipart_upload': 'initiate',
        'auth_sign': 'sign',
        'complete_multipart_upload': 'complete',
      }.entries) {
        final events = <Map<String, Object>>[];
        final trace = SendDiagnostics(sink: events.add)
          ..contentType = 105
          ..enter(SendStage.sdkSend);
        trace.failed(
          PlatformException(
            code: '10000',
            message:
                'ApiPost http.Client.Do failed Post '
                '"https://private.invalid/object/${entry.key}?token=private": '
                'context deadline exceeded (Client.Timeout exceeded while awaiting headers)',
          ),
          StackTrace.empty,
        );
        expect(events.last['upload_phase'], entry.value);
        expect(events.last['operation'], entry.key);
        expect(events.last['http_method'], 'post');
        expect(events.last['reason'], 'deadline');
        expect(events.last.containsKey('http_status'), isFalse);
        expect(jsonEncode(events), isNot(contains('private')));
        expect(jsonEncode(events), isNot(contains('token')));
      }
    },
  );

  test(
    'native doPut status format retains status but not signed URL or body',
    () {
      final events = <Map<String, Object>>[];
      final trace = SendDiagnostics(sink: events.add)
        ..contentType = 105
        ..enter(SendStage.sdkSend);
      trace.failed(
        PlatformException(
          code: '10005',
          message:
              'PUT https://private.invalid/attachment?signature=private '
              'failed, status code 502, body <html>private-user private-token</html>',
        ),
        StackTrace.empty,
      );
      expect(events.last['http_method'], 'put');
      expect(events.last['http_status'], 502);
      expect(events.last['upload_phase'], 'part_put');
      expect(jsonEncode(events), isNot(contains('private')));
      expect(jsonEncode(events), isNot(contains('signature')));
      expect(jsonEncode(events), isNot(contains('html')));
    },
  );

  test('native direct-PUT transport errors identify the leg without inventing status', () {
    for (final entry in const {
      'read: connection reset by peer': 'connection_reset',
      'i/o timeout': 'io_timeout',
      'unexpected EOF': 'unexpected_eof',
      'EOF': 'eof',
      'net/http: request canceled': 'request_canceled',
      'http: server closed idle connection': 'closed_idle_connection',
      'Client.Timeout exceeded while awaiting headers': 'client_timeout',
    }.entries) {
      final events = <Map<String, Object>>[];
      final trace = SendDiagnostics(sink: events.add)
        ..contentType = 105
        ..enter(SendStage.sdkSend);
      trace.failed(
        PlatformException(
          code: '10005',
          message:
              'Put "https://private.invalid/path?signature=private": ${entry.key}',
        ),
        StackTrace.empty,
      );
      expect(events.last['reason'], entry.value);
      expect(events.last['upload_phase'], 'part_put');
      expect(events.last.containsKey('http_status'), isFalse);
      expect(jsonEncode(events), isNot(contains('private')));
    }
  });

  test('generic SDK codes and arbitrary status-like numbers do not invent phase or status', () {
    for (final message in [
      'unknown upload error 10005',
      'file upload part failed 999999',
      'private customer status code 502',
      'PUT https://private.invalid/path failed, status code 9999, body private',
    ]) {
      final events = <Map<String, Object>>[];
      final trace = SendDiagnostics(sink: events.add)..enter(SendStage.sdkSend);
      trace.failed(
        PlatformException(code: '10005', message: message),
        StackTrace.empty,
      );
      expect(events.last.containsKey('upload_phase'), isFalse);
      expect(events.last.containsKey('http_status'), isFalse);
      expect(jsonEncode(events), isNot(contains('private')));
      expect(jsonEncode(events), isNot(contains('9999')));
    }
  });

  Map<String, Object> failure(String message, {String code = '10005'}) {
    final events = <Map<String, Object>>[];
    final trace = SendDiagnostics(sink: events.add)
      ..contentType = 105
      ..enter(SendStage.sdkSend);
    trace.failed(
      PlatformException(
        code: code,
        message: message,
        details: {'token': 'private-details-token'},
      ),
      StackTrace.empty,
    );
    expect(jsonEncode(events), isNot(contains('private')));
    expect(jsonEncode(events), isNot(contains('signature')));
    expect(jsonEncode(events), isNot(contains('token')));
    return events.last;
  }

  void expectNoHttpFacts(Map<String, Object> event) {
    for (final key in [
      'reason',
      'http_method',
      'operation',
      'upload_phase',
      'http_status',
    ]) {
      expect(event.containsKey(key), isFalse, reason: key);
    }
  }

  test('wrapped response parsing errors are not network errors from stack names', () {
    for (final message in [
      'Error: 10006 Internal SDK error api /object/auth_sign '
          'json.Unmarshal("private-network-body", *network.ApiResponse) failed '
          'invalid character | -> network.ApiPost() /private/network/http_client.go:142',
      'Error: 10006 Internal SDK error '
          'json.Unmarshal("private-token", *third.AuthSignResp) failed '
          'unexpected end of JSON input | -> network.ApiPost() /private/core.go:161',
    ]) {
      final event = failure(message);
      expect(event['category'], 'response_parse');
      expectNoHttpFacts(event);
    }
  });

  test(
    'stack-only namespace and transport keywords are not diagnostic evidence',
    () {
      for (final suffix in [
        ' | -> network.ApiPost() /private/object/auth_sign:107',
        ' | -> upload.EOF() /private/connection-reset/object/auth_sign:88',
        '\n -> network.ApiPost() /private/object/auth_sign:107',
        '\r\nPost "https://private.invalid/object/auth_sign": EOF',
      ]) {
        final event = failure('Error: 10005 unknown native failure$suffix');
        expect(event['category'], 'sdk');
        expectNoHttpFacts(event);
      }
    },
  );

  test('unknown qualified types do not turn into a network category', () {
    final event = failure(
      'Error: 10005 unexpected value type *network.ApiResponse '
      '| -> network.ApiPost() /private/core.go:161',
    );
    expect(event['category'], 'sdk');
    expectNoHttpFacts(event);
  });

  test('response bodies cannot invent cause or an upload operation', () {
    for (final message in [
      'unknown failure, body Post "https://private.invalid/object/auth_sign": EOF',
      'unknown failure response body: connection reset by peer /object/auth_sign',
      '{"error":"private network token expired /object/auth_sign unexpected EOF"}',
      '{"error":"private network token expired /object/auth_sign',
      'unknown failure "Post https://private.invalid/object/auth_sign EOF"',
      'unknown failure "private network connection reset',
    ]) {
      final event = failure(message);
      expect(event['category'], 'sdk');
      expectNoHttpFacts(event);
    }
  });

  test('PUT error response body does not masquerade as transport EOF', () {
    final event = failure(
      'PUT https://private.invalid/file?signature=private '
      'failed, status code 403, body network EOF '
      'Post "https://private.invalid/object/auth_sign": unexpected EOF',
    );
    expect(event['http_method'], 'put');
    expect(event['http_status'], 403);
    expect(event['upload_phase'], 'part_put');
    expect(event.containsKey('reason'), isFalse);
    expect(event.containsKey('operation'), isFalse);
    expect(event['category'], 'sdk');
  });

  test('request query and fragment do not create upload-control operation', () {
    for (final url in [
      'https://private.invalid/other?next=/object/auth_sign',
      'https://private.invalid/other#/object/auth_sign',
      'https://private.invalid/object/auth_sign/not-the-route',
    ]) {
      final event = failure('Post "$url": EOF');
      expect(event['http_method'], 'post');
      expect(event['reason'], 'eof');
      expect(event['category'], 'network');
      expect(event.containsKey('operation'), isFalse);
      expect(event.containsKey('upload_phase'), isFalse);
    }
  });

  test('wrapped native EOF keeps its real cause and request phase', () {
    for (final prefix in [
      '',
      'ApiPost http.Client.Do failed ',
      '10000 Network error ApiPost http.Client.Do failed ',
      'Error: 10000 Network error ApiPost http.Client.Do failed ',
      'error *url.Error not implement CodeError: ',
    ]) {
      final event = failure(
        '${prefix}Post "https://private.invalid/imapi/object/auth_sign": '
        'unexpected EOF | -> network.ApiPost() /private/core.go:107',
      );
      expect(event['category'], 'network');
      expect(event['reason'], 'unexpected_eof');
      expect(event['http_method'], 'post');
      expect(event['operation'], 'auth_sign');
      expect(event['upload_phase'], 'sign');
    }
  });

  test(
    'native metadata cannot replace the actual permission or auth cause',
    () {
      for (final entry in const {
        '1002 NoPermissionError': 'permission',
        '1501 token expired': 'authentication',
        '10006 Internal SDK error cannot open file': 'local_file',
      }.entries) {
        final event = failure(
          'Error: ${entry.key} | -> network.ApiPost() '
          '/private/object/auth_sign:107',
        );
        expect(event['category'], entry.value);
        expectNoHttpFacts(event);
      }
    },
  );

  test('known transport cause cannot be replaced by URL or response text', () {
    final event = failure(
      'Post "https://permission-network.private.invalid/object/auth_sign'
      '?token=private&error=connection%20refused": EOF',
    );
    expect(event['category'], 'network');
    expect(event['reason'], 'eof');
    expect(event['operation'], 'auth_sign');
  });

  test('unrecognized native transport cause has no invented reason', () {
    for (final cause in [
      'body contains "unexpected EOF" in private payload',
      'body: connection reset by peer',
      'private response "connection refused"',
    ]) {
      final event = failure(
        'Post "https://private.invalid/object/auth_sign": $cause',
      );
      expect(event['category'], 'sdk');
      expect(event.containsKey('reason'), isFalse);
      expect(event['operation'], 'auth_sign');
    }
  });

  test('a business error message is not an HTTP transport envelope', () {
    final event = failure(
      'Post "https://private.invalid/object/auth_sign": EOF',
      code: '1002',
    );
    expect(event['category'], 'sdk');
    expectNoHttpFacts(event);
  });

  test(
    'multiline PUT response preserves status but ignores all body lines',
    () {
      final event = failure(
        'PUT https://private.invalid/file failed, status code 502, body '
        '<private>\nnetwork EOF /object/auth_sign\n</private>',
      );
      expect(event['http_status'], 502);
      expect(event['upload_phase'], 'part_put');
      expect(event['category'], 'sdk');
      expect(event.containsKey('reason'), isFalse);
      expect(event.containsKey('operation'), isFalse);
    },
  );

  test(
    'known native timeout, TLS, DNS and network causes retain categories',
    () {
      for (final entry in const {
        'net/http: TLS handshake timeout': ('tls', 'tls_handshake'),
        'net/http: timeout awaiting response headers': (
          'timeout',
          'response_headers_timeout',
        ),
        'context deadline exceeded': ('timeout', 'deadline'),
        'dial tcp: lookup private.invalid: no such host': ('network', 'dns'),
        'dial tcp 10.0.0.1:80: connect: network is unreachable': (
          'network',
          'network_unreachable',
        ),
      }.entries) {
        final event = failure(
          'Post "https://private.invalid/object/auth_sign": ${entry.key}',
        );
        expect(event['category'], entry.value.$1);
        expect(event['reason'], entry.value.$2);
        expect(event['operation'], 'auth_sign');
        expect(jsonEncode(event), isNot(contains('10.0.0.1')));
      }
    },
  );

  test('oversized and malformed native errors stay bounded and private', () {
    final event = failure(
      '${List.filled(20000, 'x').join()} private-token '
      'Post "https://private.invalid/object/auth_sign": EOF',
    );
    expect(event['category'], 'sdk');
    expectNoHttpFacts(event);
    expect(jsonEncode(event).length, lessThan(500));
  });
}
