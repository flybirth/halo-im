import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/core/file_upload_retry_policy.dart';

void main() {
  final origin = Uri.parse('https://im.test.invalid');
  PlatformException failure(String message, {String code = '10005'}) =>
      PlatformException(code: code, message: message);
  bool allows(Object error, {int retries = 0, Uri? api}) =>
      FileUploadRetryPolicy.allows(
        error: error,
        apiOrigin: api ?? origin,
        retriesUsed: retries,
      );
  String post(String route, String tail) =>
      'Post "https://im.test.invalid/object/$route": $tail';

  test('permits three recoveries for the four upload control routes', () {
    for (final route in [
      'part_limit',
      'initiate_multipart_upload',
      'auth_sign',
      'complete_multipart_upload',
    ]) {
      final error = failure(post(route, 'unexpected EOF'));
      expect(allows(error), isTrue);
      expect(allows(error, retries: 1), isTrue);
      expect(allows(error, retries: 2), isTrue);
      expect(allows(error, retries: 3), isFalse);
      expect(allows(error, retries: -1), isFalse);
    }
    expect(FileUploadRetryPolicy.maxRetries, 3);
    expect(FileUploadRetryPolicy.delay, const Duration(milliseconds: 700));
  });

  test(
    'accepts real Go native transport wrappers and precise transient tails',
    () {
      for (final code in ['10000', '10001', '10005']) {
        for (final prefix in [
          '',
          'ApiPost http.Client.Do failed ',
          '10000 Network error ApiPost http.Client.Do failed ',
          'error *url.Error not implement CodeError: ',
        ]) {
          for (final tail in [
            'EOF',
            'unexpected EOF',
            'http: server closed idle connection',
            'net/http: timeout awaiting response headers',
            'net/http: TLS handshake timeout',
            'context deadline exceeded',
            'context deadline exceeded (Client.Timeout exceeded while awaiting headers)',
            'net/http: request canceled (Client.Timeout exceeded while awaiting headers)',
            'read tcp 10.0.2.16:1234->192.0.2.1:443: read: connection reset by peer',
            'write tcp [::1]:1234->[2001:db8::1]:443: write: broken pipe',
            'dial tcp 192.0.2.1:443: connect: connection refused',
            'read tcp 10.0.2.16:1234->192.0.2.1:443: i/o timeout',
          ]) {
            expect(
              allows(failure('$prefix${post('auth_sign', tail)}', code: code)),
              isTrue,
              reason: '$code $prefix $tail',
            );
          }
        }
      }
    },
  );

  test('requires the exact active API origin and any API path prefix', () {
    final prefixed = Uri.parse('https://im.test.invalid:8443/im-api/');
    expect(
      allows(
        failure(
          'Post "https://im.test.invalid:8443/im-api/object/auth_sign": EOF',
        ),
        api: prefixed,
      ),
      isTrue,
    );
    for (final url in [
      'https://storage.test.invalid/object/auth_sign',
      'https://im.test.invalid.attacker.invalid/object/auth_sign',
      'https://im.test.invalid:8443/object/auth_sign',
      'http://im.test.invalid/object/auth_sign',
      'https://user@im.test.invalid/object/auth_sign',
      'https://im.test.invalid/object/auth_sign?token=private',
      'https://im.test.invalid/object/auth_sign#private',
      'https://im.test.invalid/object/auth_sign/',
      'https://im.test.invalid/object/auth_sign_extra',
      'https://im.test.invalid/object/%61uth_sign',
      'https://im.test.invalid/not-upload/object/auth_sign',
    ]) {
      expect(allows(failure('Post "$url": unexpected EOF')), isFalse);
    }
    expect(allows(failure(post('auth_sign', 'EOF')), api: prefixed), isFalse);
  });

  test('recognizes the actual CodeError-to-stackError-to-10005 native wrapper', () {
    for (final route in [
      'part_limit',
      'initiate_multipart_upload',
      'auth_sign',
      'complete_multipart_upload',
    ]) {
      final wrapped =
          'Error: 10000 Network error ApiPost http.Client.Do failed '
          '${post(route, 'unexpected EOF')} |'
          ' -> network.ApiPost() /build/sdk/pkg/network/http_client.go:107'
          ' -> file.(*File).authSign() /build/sdk/internal/third/file/upload.go:247';
      expect(allows(failure(wrapped)), isTrue);
      expect(allows(failure(wrapped, code: '403')), isFalse);
      expect(
        allows(
          failure(wrapped.replaceFirst('unexpected EOF', '403 Forbidden')),
        ),
        isFalse,
      );
    }
    for (final message in [
      'Error: 403 Forbidden ApiPost http.Client.Do failed ${post('auth_sign', 'EOF')} | -> network.ApiPost() /build/source.go:107',
      'Error: 10000 Network error ApiPost http.Client.Do failed ${post('auth_sign', 'EOF')} | response body',
      'Error: 10000 Network error ApiPost http.Client.Do failed ${post('auth_sign', 'EOF')} | -> network.ApiPost() /build/source.go:107\nprivate',
    ]) {
      expect(allows(failure(message)), isFalse);
    }
  });

  test('never treats SDK, application timeout or ACK uncertainty as upload failure', () {
    for (final error in [
      failure('unknown network error 10005'),
      failure('connection reset by peer'),
      failure('unexpected EOF'),
      failure('send message acknowledgement timeout'),
      failure('Post "https://im.test.invalid/msg/send_msg": unexpected EOF'),
      failure('Put "https://im.test.invalid/object/auth_sign": unexpected EOF'),
      failure(
        'POST https://im.test.invalid/object/auth_sign failed, status code 503',
      ),
      TimeoutException(post('auth_sign', 'unexpected EOF')),
      StateError(post('auth_sign', 'unexpected EOF')),
      const SocketException('connection reset by peer'),
    ]) {
      expect(allows(error), isFalse);
    }
  });

  test('authentication, permissions, parsing and TLS validation errors never retry', () {
    for (final code in [
      '401',
      '403',
      '500',
      '10003',
      '10002',
      '10006',
      '10101',
    ]) {
      expect(allows(failure(post('auth_sign', 'EOF'), code: code)), isFalse);
    }
    for (final tail in [
      '401 Unauthorized unexpected EOF',
      '403 Forbidden',
      'json.Unmarshal failed: unexpected EOF',
      'invalid character in JSON',
      'x509: certificate signed by unknown authority',
      'tls: failed to verify certificate: unexpected EOF',
      'context canceled',
      'net/http: request canceled',
      'permission denied',
      'dial tcp im.test.invalid: no such host',
    ]) {
      expect(allows(failure(post('auth_sign', tail))), isFalse);
    }
  });

  test('quoted URL or transient words inside response bodies cannot match', () {
    final raw = post('complete_multipart_upload', 'unexpected EOF');
    for (final message in [
      'json.Unmarshal failed: $raw',
      'server response body $raw',
      '401 Unauthorized: $raw',
      '$raw\nstack trace',
      '$raw; status code 401',
      '${post('auth_sign', 'read tcp 127.0.0.1:443: permission denied')} unexpected EOF',
      '${' ' * 16385}$raw',
    ]) {
      expect(allows(failure(message)), isFalse);
    }
  });
}
