import 'package:flutter/services.dart';

/// A deliberately narrow recovery policy for the pinned OpenIM uploader.
///
/// A matching error identifies a failed upload-control request, which occurs
/// before the native SDK sends the chat message. Unknown send/ACK failures are
/// not evidence that resending is safe.
///
/// Call only after the native send Future has actually failed (never a Dart
/// timeout/watchdog). The caller must additionally verify a file message, the
/// same active session/recipient/origin, no ACK/remote URL, an unchanged local
/// file and the original clientMsgID before and after [delay]. Retry that same
/// message without creating or queueing a second message.
///
/// The native uploader already asks for up to 20 part URLs at the start and
/// skips parts it has stored. It drops those URLs after one minute and asks
/// again. That later sign request is the call that gets cut off. Three
/// recoveries reuse the same message; they do not start a second file message.
abstract final class FileUploadRetryPolicy {
  static const maxRetries = 3;
  static const delay = Duration(milliseconds: 700);

  static bool allows({
    required Object error,
    required Uri apiOrigin,
    required int retriesUsed,
  }) {
    if (retriesUsed < 0 || retriesUsed >= maxRetries) return false;
    if (error is! PlatformException ||
        !const {'10000', '10001', '10005'}.contains(error.code)) {
      return false;
    }
    final raw = error.message;
    if (raw == null || raw.isEmpty || raw.length > 16384) return false;
    var native = raw;
    // ApiPost wraps ErrNetwork in tools/errs.stackError. The native message
    // queue does not unwrap CodeError, so this exact network wrapper can arrive
    // with outer code 10005. Handle its source-defined shape, not arbitrary
    // exception prefixes or strings copied from a response body.
    const networkPrefix = '10000 Network error ApiPost http.Client.Do failed ';
    if (native.startsWith('Error: $networkPrefix')) {
      final separator = native.indexOf(' |');
      if (separator < 0) return false;
      final stack = native.substring(separator + 2);
      if (!RegExp(r'^(?: -> [^|\r\n]+?\(\) [^|\r\n]+:[0-9]{1,8})*$')
          .hasMatch(stack)) {
        return false;
      }
      native = native.substring('Error: '.length, separator);
    }
    if (native.startsWith(networkPrefix)) {
      native = native.substring('10000 Network error '.length);
    }
    // Go's *url.Error has this shape. Only the known native wrappers are
    // accepted: a route/EOF quoted inside JSON, a body, or another exception
    // cannot accidentally authorize an automatic message retry.
    final match = RegExp(
      r'^(?:ApiPost http\.Client\.Do failed |error \*url\.Error not implement CodeError: )?Post "([^"\r\n]+)": ([^\r\n]+)$',
    ).firstMatch(native);
    if (match == null) return false;

    final rawUrl = match.group(1)!;
    final uri = Uri.tryParse(rawUrl);
    if (uri == null ||
        uri.scheme != 'https' ||
        apiOrigin.scheme != 'https' ||
        uri.userInfo.isNotEmpty ||
        apiOrigin.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        apiOrigin.hasQuery ||
        apiOrigin.hasFragment ||
        uri.host.isEmpty ||
        uri.host.toLowerCase() != apiOrigin.host.toLowerCase() ||
        uri.port != apiOrigin.port ||
        rawUrl.contains('%') ||
        rawUrl.contains('\\')) {
      return false;
    }
    final prefix = apiOrigin.path.replaceFirst(RegExp(r'/+$'), '');
    final routes = {
      '$prefix/object/part_limit',
      '$prefix/object/initiate_multipart_upload',
      '$prefix/object/auth_sign',
      '$prefix/object/complete_multipart_upload',
    };
    if (!routes.contains(uri.path)) return false;

    // These are transport failures, not HTTP/API responses. Do not use a
    // generic contains('timeout'/'EOF') test: response JSON and permission
    // errors can contain those words but must never take this recovery path.
    final tail = match.group(2)!;
    if (const {
      'EOF',
      'unexpected EOF',
      'http: server closed idle connection',
      'net/http: timeout awaiting response headers',
      'net/http: TLS handshake timeout',
      'context deadline exceeded',
      'context deadline exceeded (Client.Timeout exceeded while awaiting headers)',
      'net/http: request canceled (Client.Timeout exceeded while awaiting headers)',
    }.contains(tail)) {
      return true;
    }
    // Go net.OpError prints the operation and optional socket endpoints. The
    // endpoint syntax is restricted; it is inspected but never returned/logged.
    return RegExp(
      r'^(?:read|write|dial) tcp(?:[46])? [a-zA-Z0-9.:%\[\]<>\-]+: (?:read: |write: |connect: )?(?:connection reset by peer|connection refused|broken pipe|i/o timeout)$',
    ).hasMatch(tail);
  }
}
