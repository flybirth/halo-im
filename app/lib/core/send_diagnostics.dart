import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'file_upload_retry_policy.dart';

enum SendStage {
  create,
  queue,
  sdkSend,
  acknowledge,
  inviteRecipient,
  inviteFriendCheck,
  inviteBlacklist,
  inviteGroupMember,
  inviteGroupInfo,
  inviteCreate,
  inviteSend,
  inviteAcknowledge,
}

/// Bounded development diagnostics. Never accept message IDs, account IDs,
/// filenames, paths, URLs, tokens, exception text or arbitrary metadata.
/// The only request correlation ID is generated locally for this span.
class SendDiagnostics {
  SendDiagnostics({this.sink});
  final void Function(Map<String, Object> event)? sink;
  static int _serial = 0;
  final int attempt = ++_serial;
  final String traceId = _newTraceId();
  final Stopwatch _clock = Stopwatch()..start();
  SendStage stage = SendStage.create;
  bool _finished = false;
  bool retry = false;
  int? contentType;

  /// The initial call and each automatic recovery share a trace, with distinct
  /// operation IDs. This does not authorize any retry by itself.
  String operationId(int retryIndex) {
    if (retryIndex < 0 || retryIndex > FileUploadRetryPolicy.maxRetries) {
      throw RangeError.range(
        retryIndex,
        0,
        FileUploadRetryPolicy.maxRetries,
        'retryIndex',
      );
    }
    return '$traceId-$retryIndex';
  }

  static String _newTraceId() {
    String generate(Random random) {
      final value = List.generate(
        16,
        (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      return 'lxfs_$value';
    }

    try {
      return generate(Random.secure());
    } catch (_) {
      // Correlation only, never a credential: platforms without a secure RNG
      // must still be able to send. No account, message or device data is used.
      return generate(Random());
    }
  }

  void enter(SendStage value) {
    stage = value;
    _emit('start');
  }

  void succeeded() {
    if (_finished) return;
    _emit('success');
    _finished = true;
    _clock.stop();
  }

  /// A completed upload request failed before message dispatch. This is not a
  /// new message attempt and must not finish the original diagnostic span.
  void recoveringUpload(Object error, {int? progress, int attempt = 1}) {
    if (_finished) return;
    _emit('recovering', {
      'automatic_retry': attempt.clamp(1, FileUploadRetryPolicy.maxRetries),
      ..._networkFacts(error),
      if (progress != null) 'progress': progress.clamp(0, 100),
    });
  }

  void failed(Object error, StackTrace stack, {int? progress}) {
    if (_finished) return;
    final numeric =
        error is PlatformException &&
            RegExp(r'^-?[0-9]{1,6}$').hasMatch(error.code)
        ? int.tryParse(error.code)
        : null;
    final site = RegExp(
      r'package:linkx_flutter/([a-zA-Z0-9_/]+\.dart):([0-9]{1,6}):[0-9]+',
    ).firstMatch(stack.toString());
    _emit('failure', {
      'category': _category(error),
      ..._networkFacts(error),
      'code': ?numeric,
      if (progress != null) 'progress': progress.clamp(0, 100),
      if (site != null) 'site': '${site[1]}:${site[2]}',
    });
    _finished = true;
    _clock.stop();
  }

  Map<String, Object> _networkFacts(Object error) {
    if (error is! PlatformException ||
        !const {'10000', '10001', '10005'}.contains(error.code)) {
      return const {};
    }
    final head = _nativeHead(error.message);
    // Only native HTTP error envelopes establish a request method or route.
    // A route, EOF or HTTP-looking string inside a stack/response body is not
    // evidence that that request failed.
    final transport = RegExp(
      r'^(?:10000 Network error )?'
      r'(?:ApiPost http\.Client\.Do failed |error \*url\.Error not implement CodeError: )?'
      r'(Post|Put|Get) "([^"\r\n]+)": ([^\r\n]+)$',
      caseSensitive: false,
    ).firstMatch(head);
    final putStatus = RegExp(
      r'^PUT (https?://[^\s]+) failed, status code ([1-5][0-9]{2})(?:, body(?: .*)?)?$',
      caseSensitive: false,
    ).firstMatch(head);
    if (transport == null && putStatus == null) return const {};
    final method = transport?.group(1)?.toLowerCase() ?? 'put';
    final uri = Uri.tryParse(transport?.group(2) ?? putStatus!.group(1)!);
    if (uri == null ||
        !const {'https', 'http'}.contains(uri.scheme) ||
        uri.host.isEmpty) {
      return const {};
    }
    final facts = <String, Object>{};
    if (transport != null) {
      final reason = _transportReason(transport.group(3)!);
      if (reason != null) facts['reason'] = reason;
    }
    facts['http_method'] = method;

    // Routes are from openim-sdk-core v3.8.3-patch.15 pkg/api/api.go.
    // Only the request URL path counts, not query values, response or stack.
    final operation = method == 'post'
        ? RegExp(
            r'/object/(part_limit|initiate_multipart_upload|auth_sign|complete_multipart_upload)$',
          ).firstMatch(uri.path)?.group(1)
        : null;
    if (operation != null) {
      facts['operation'] = operation;
      facts['upload_phase'] = const {
        'part_limit': 'part_limit',
        'initiate_multipart_upload': 'initiate',
        'auth_sign': 'sign',
        'complete_multipart_upload': 'complete',
      }[operation]!;
    } else if (stage == SendStage.sdkSend &&
        const {102, 103, 104, 105}.contains(contentType) &&
        method == 'put') {
      // For native media send the direct signed PUT is the part-transfer leg.
      // This says where the request failed, not that the upload was committed.
      facts['upload_phase'] = 'part_put';
    }

    if (putStatus != null) {
      facts['http_status'] = int.parse(putStatus.group(2)!);
    }
    return facts;
  }

  static String _nativeHead(String? message) {
    final raw = message ?? '';
    var head = raw.substring(0, raw.length.clamp(0, 16384));
    // tools/errs/stack.Error appends ` | -> function() source:line`.
    // Never inspect that suffix (or multiline exception stacks) as a cause.
    final delimiter = head.indexOf(' |');
    if (delimiter >= 0) head = head.substring(0, delimiter);
    head = head.split(RegExp(r'[\r\n]')).first.trim();
    if (head.startsWith('Error: ')) head = head.substring(7);
    return head;
  }

  static String _classificationText(String head) {
    // Raw bodies, quoted request/response data and URLs are not a cause.
    // In particular a customer's hostname or JSON must not select a category.
    var text = head
        .split(
          RegExp(r',\s*body\b|\b(?:response )?body\s*:', caseSensitive: false),
        )
        .first;
    // Also remove an incomplete quoted tail from a truncated native message.
    text = text.replaceAll(RegExp(r'"(?:\\.|[^"\\])*(?:"|$)'), ' ');
    text = text.replaceAll(RegExp(r'https?://[^\s]+'), ' ');
    text = text.replaceAll(RegExp(r'(?:[a-zA-Z]:[\\/]|/)[^\s,;()]+'), ' ');
    return text.toLowerCase();
  }

  static String? _transportReason(String cause) {
    // Match the transport cause, never an arbitrary quoted string/body/stack.
    // End-anchored native forms avoid interpreting a hostname/path as a reason.
    final text = cause.toLowerCase();
    if (text.contains('"') || RegExp(r'(?:^|[ ,])body\b').hasMatch(text)) {
      return null;
    }
    for (final entry in const {
      r'(?:^|: )(?:read: |write: |connect: )?connection reset by peer$':
          'connection_reset',
      r'(?:^|: )(?:connect: )?connection refused$': 'connection_refused',
      r'(?:^|: )(?:write: )?broken pipe$': 'broken_pipe',
      r'^unexpected eof$': 'unexpected_eof',
      r'(?:^|: )no such host$': 'dns',
      r'(?:^|: )(?:connect: )?network is unreachable$': 'network_unreachable',
      r'^(?:http: )?server closed idle connection$': 'closed_idle_connection',
      r'^(?:net/http: )?tls handshake timeout$': 'tls_handshake',
      r'(?:^|: )i/o timeout$': 'io_timeout',
      r'^context deadline exceeded(?: \(client\.timeout exceeded while awaiting headers\))?$':
          'deadline',
      r'(?:^|\()client\.timeout exceeded while awaiting headers\)?$':
          'client_timeout',
      r'^(?:net/http: )?timeout awaiting response headers$':
          'response_headers_timeout',
      r'^(?:net/http: )?request canceled(?: \(client\.timeout exceeded while awaiting headers\))?$':
          'request_canceled',
      r'^context canceled$': 'request_canceled',
      r'(?:^|: )(?:read: |write: )?connection aborted$': 'connection_aborted',
      r'(?:^|: )(?:connect: )?no route to host$': 'host_unreachable',
      r'(?:^|: )use of closed network connection$': 'connection_closed',
      r'^eof$': 'eof',
    }.entries) {
      if (RegExp(entry.key).hasMatch(text)) return entry.value;
    }
    return null;
  }

  String _category(Object error) {
    if (stage == SendStage.queue) return 'queue_callback';
    if (stage == SendStage.acknowledge ||
        stage == SendStage.inviteAcknowledge) {
      return 'acknowledgement';
    }
    if (error is TimeoutException) return 'timeout';
    if (error is FileSystemException) return 'local_file';
    if (error is HandshakeException) return 'tls';
    if (error is SocketException) return 'network';
    if (error is FormatException) return 'response_parse';
    if (error is TypeError) return 'response_shape';
    if (error is PlatformException) {
      // The native 10005 wrapper can hide a parsing error as well as a
      // transport error. Inspect the cause, not `network.ApiPost` in its stack.
      var text = _classificationText(_nativeHead(error.message));
      if (RegExp(
        r'json\.unmarshal\s*\(|json\.parse\s*\(|unexpected end of json',
      ).hasMatch(text)) {
        return 'response_parse';
      }
      // Qualified type/function names such as *network.ApiResponse are
      // metadata, not evidence of a failed network operation.
      text = text.replaceAll(RegExp(r'\b[a-z_]\w*(?:\.[a-z_]\w*)+\b'), ' ');
      final reason = _networkFacts(error)['reason'];
      if (reason == 'tls_handshake') return 'tls';
      if (const {
        'io_timeout',
        'deadline',
        'client_timeout',
        'response_headers_timeout',
      }.contains(reason)) {
        return 'timeout';
      }
      if (reason != null) return 'network';
      if (RegExp(
        r'token (?:expired|invalid)|invalid token|unauthori|not logged|login required',
      ).hasMatch(text)) {
        return 'authentication';
      }
      if (RegExp(r'permission|forbidden|not.?friend|not.?member|blacklist')
          .hasMatch(text)) {
        return 'permission';
      }
      if (RegExp(r'timeout|timed out|deadline exceeded').hasMatch(text)) {
        return 'timeout';
      }
      if (RegExp(r'no such file|file not found|cannot open|open file')
          .hasMatch(text)) {
        return 'local_file';
      }
      if (RegExp(r'certificate|tls|ssl handshake').hasMatch(text)) return 'tls';
      if (RegExp(r'connection|socket|network|dial tcp|no such host')
          .hasMatch(text)) {
        return 'network';
      }
      if (RegExp(r'upload|multipart|object storage').hasMatch(text)) {
        return 'upload';
      }
      return 'sdk';
    }
    if (error is StateError) return 'state';
    return 'unknown';
  }

  void _emit(String outcome, [Map<String, Object> extra = const {}]) {
    final event = <String, Object>{
      'attempt': attempt,
      'trace_id': traceId,
      'stage': stage.name,
      'outcome': outcome,
      'retry': retry,
      'elapsed_ms': _clock.elapsedMilliseconds.clamp(0, 600000),
      if (const {
        101,
        102,
        103,
        104,
        105,
        106,
        107,
        108,
        109,
        110,
        114,
        115,
      }.contains(contentType))
        'type': contentType!,
      ...extra,
    };
    try {
      if (sink != null) {
        sink!(Map.unmodifiable(event));
      } else if (!kReleaseMode) {
        debugPrintSynchronously('LINKX_SEND ${jsonEncode(event)}');
      }
    } catch (_) {
      // Diagnostics must never change delivery, retry or acknowledgement.
    }
  }
}
