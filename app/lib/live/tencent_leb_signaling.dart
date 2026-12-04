import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';

import '../core/api_error.dart';

class LebSession {
  const LebSession({
    required this.answerSdp,
    required this.streamUrl,
    required this.signalOrigin,
    required this.serverSignature,
  });
  final String answerSdp, streamUrl, signalOrigin, serverSignature;
}

abstract interface class LebSignaling {
  Future<LebSession> start(
    String streamUrl,
    String offerSdp, {
    required CancelToken cancelToken,
  });
  Future<void> stop(LebSession session);
  void close();
}

/// Standard WebRTC signaling used by Tencent's published trtc-sdk-v5@5.19.1,
/// plugins/lebplayer/lebplayer.esm.js (ISC). This is NOT a WHEP/SRS endpoint.
/// Protocol reference: https://cloud.tencent.com/document/product/267/59017
/// Package: https://www.npmjs.com/package/trtc-sdk-v5/v/5.19.1
///
/// Owns its HTTP client. Never pass the business API client here: a fresh client
/// is intentional, so bearer tokens, cookies and logging interceptors cannot
/// accompany signed stream URLs/SDP to a signaling endpoint.
class TencentLebSignaling implements LebSignaling {
  TencentLebSignaling({Dio? dio}) : _dio = dio ?? Dio() {
    _dio.interceptors.clear();
    _dio.options = BaseOptions(
      connectTimeout: const Duration(seconds: 5),
      sendTimeout: const Duration(seconds: 5),
      receiveTimeout: const Duration(seconds: 5),
      followRedirects: false,
      maxRedirects: 0,
      responseType: ResponseType.plain,
      validateStatus: (status) =>
          status != null && status >= 200 && status < 600,
      headers: const {'content-type': 'text/plain;charset=utf-8'},
    );
    // Dio's default IO adapter validates TLS with the platform trust store.
    // Never install a badCertificateCallback or custom permissive adapter.
  }

  final Dio _dio;
  bool _closed = false;
  static const _schedulers = [
    'webrtc-signal-scheduler.tlivesource.com',
    'bak-webrtc-signal-scheduler.tlivesource.com',
  ];
  static const _fallbacks = [
    'overseas-webrtc.tlivewebrtc.com',
    'oswebrtc-lint.tliveplay.com',
  ];
  final _random = Random.secure();

  static bool _trustedSignalHost(String host) {
    if (host.length > 253 ||
        !RegExp(r'^[a-zA-Z0-9](?:[a-zA-Z0-9.-]*[a-zA-Z0-9])?$')
            .hasMatch(host)) {
      return false;
    }
    if (host
        .split('.')
        .any(
          (label) =>
              label.isEmpty ||
              label.length > 63 ||
              label.startsWith('-') ||
              label.endsWith('-'),
        )) {
      return false;
    }
    final lower = host.toLowerCase();
    return const [
      'tliveplay.com',
      'tlivewebrtc.com',
      'tlivesource.com',
      'liveplay.myqcloud.com',
    ].any((suffix) => lower.endsWith('.$suffix'));
  }

  static bool _validStream(String value) {
    final uri = Uri.tryParse(value);
    return uri != null &&
        uri.scheme == 'webrtc' &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty &&
        !uri.hasFragment &&
        uri.pathSegments.length >= 2 &&
        uri.pathSegments.last.isNotEmpty &&
        value.length <= 16384;
  }

  String _id() =>
      List.generate(16, (_) => _random.nextInt(16).toRadixString(16)).join();
  void _check(CancelToken token) {
    if (_closed || token.isCancelled) throw const ApiError('播放已取消');
  }

  @override
  Future<LebSession> start(
    String streamUrl,
    String offerSdp, {
    required CancelToken cancelToken,
  }) async {
    _check(cancelToken);
    if (!_validStream(streamUrl) ||
        !offerSdp.startsWith('v=0') ||
        offerSdp.length > 262144) {
      throw const ApiError('低延迟播放信息无效，请重试');
    }
    final source = Uri.parse(streamUrl);
    String? scheduled;
    for (final scheduler in _schedulers) {
      _check(cancelToken);
      try {
        final result = await _post('https://$scheduler/signal_query', {
          'domain': source.host,
          'requestid': _id(),
          'client_type': 'Web',
          'client_info': 'Halo standard WebRTC',
        }, cancelToken: cancelToken);
        final data = result['data'];
        if (result['errcode'] == 0 &&
            data is Map &&
            data['signal_domain'] is String) {
          final host = data['signal_domain'] as String;
          if (_trustedSignalHost(host)) scheduled = host.toLowerCase();
        }
        if (scheduled != null) break;
      } catch (_) {
        _check(cancelToken);
        // Scheduler lookup contains only the public hostname, not auth or SDP.
      }
    }
    final origins = <String>{?scheduled, ..._fallbacks};
    for (final host in origins) {
      _check(cancelToken);
      try {
        final origin = 'https://$host';
        final result = await _post('$origin/webrtc/v1/pullstream', {
          'sessionId': _id(),
          'streamurl': streamUrl,
          'clientinfo': 'Halo standard WebRTC',
          'localsdp': {'type': 'offer', 'sdp': offerSdp},
        }, cancelToken: cancelToken);
        // A service rejection (expired auth, missing stream, etc.) is terminal.
        // Replaying the same bad authorization across CDNs cannot repair it.
        if (result['errcode'] != 0) {
          throw const _TerminalSignalError('直播暂时无法连接，请刷新后重试');
        }
        final remote = result['remotesdp'];
        final signature = result['svrsig'];
        if (remote is! Map ||
            remote['type'] != 'answer' ||
            remote['sdp'] is! String ||
            !(remote['sdp'] as String).startsWith('v=0') ||
            (remote['sdp'] as String).length > 262144 ||
            signature is! String ||
            signature.isEmpty ||
            signature.length > 16384) {
          throw const _TerminalSignalError('直播响应不完整，请稍后重试');
        }
        final session = LebSession(
          answerSdp: remote['sdp'] as String,
          streamUrl: streamUrl,
          signalOrigin: origin,
          serverSignature: signature,
        );
        if (_closed || cancelToken.isCancelled) {
          await stop(session);
          throw const _TerminalSignalError('播放已取消');
        }
        return session;
      } on _TerminalSignalError catch (error) {
        throw ApiError(error.message);
      } on DioException catch (error) {
        _check(cancelToken);
        if (!const {
          DioExceptionType.connectionTimeout,
          DioExceptionType.sendTimeout,
          DioExceptionType.receiveTimeout,
          DioExceptionType.connectionError,
        }.contains(error.type)) {
          throw const ApiError('直播安全连接失败，请检查网络设置后重试');
        }
        // Network/5xx failure only: at most three sequential candidates. Never
        // use promiseAny: its successful losers would leave billable sessions.
      } on ApiError catch (error) {
        _check(cancelToken);
        if (!error.retryable) rethrow;
      } catch (_) {
        _check(cancelToken);
        throw const ApiError('直播响应异常，请稍后重试');
      }
    }
    throw const ApiError('低延迟直播连接失败，请检查网络后重试', retryable: true);
  }

  Future<Map<String, dynamic>> _post(
    String url,
    Map<String, dynamic> body, {
    CancelToken? cancelToken,
  }) async {
    final response = await _dio.post<String>(
      url,
      data: jsonEncode(body),
      cancelToken: cancelToken,
      options: Options(
        sendTimeout: const Duration(seconds: 3),
        receiveTimeout: const Duration(seconds: 3),
      ),
    );
    final status = response.statusCode ?? 0;
    if (status == 401 || status == 403 || status == 404) {
      throw const _TerminalSignalError('直播暂时无法连接，请刷新后重试');
    }
    if (status >= 300 && status < 400) {
      throw const _TerminalSignalError('直播连接地址异常，请稍后重试');
    }
    if (status != 200) {
      throw ApiError(
        '直播连接暂时不可用',
        retryable: status == 408 || status == 429 || status >= 500,
      );
    }
    final text = response.data ?? '';
    if (text.length > 524288) throw const _TerminalSignalError('直播响应异常，请稍后重试');
    dynamic value;
    try {
      value = jsonDecode(text);
    } on FormatException {
      throw const _TerminalSignalError('直播响应异常，请稍后重试');
    }
    if (value is! Map<String, dynamic>) {
      throw const _TerminalSignalError('直播响应异常，请稍后重试');
    }
    return value;
  }

  @override
  Future<void> stop(LebSession session) async {
    if (_closed) return;
    final uri = Uri.tryParse(session.signalOrigin);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort ||
        uri.path.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        !_trustedSignalHost(uri.host) ||
        !_validStream(session.streamUrl) ||
        session.serverSignature.isEmpty) {
      return;
    }
    try {
      await _post('${session.signalOrigin}/webrtc/v1/stopstream', {
        'streamurl': session.streamUrl,
        'svrsig': session.serverSignature,
      });
    } catch (_) {
      // PC has already closed. Remote stop is bounded and best effort, and must
      // never resurrect media or expose signatures in an error toast/log.
    }
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _dio.close(force: true);
  }
}

class _TerminalSignalError implements Exception {
  const _TerminalSignalError(this.message);
  final String message;
}

/// Tencent's official LEB plugin requests in-band H264 parameter sets. Apply
/// the same negotiation without hard-coding the Opus payload number to 111.
String prepareLebOfferSdp(String sdp) {
  final lines = sdp.split(RegExp(r'\r?\n'));
  final h264 = <String>{}, opus = <String>{};
  for (final line in lines) {
    final match = RegExp(
      r'^a=rtpmap:(\d+)\s+(H264|opus)/',
      caseSensitive: false,
    ).firstMatch(line);
    if (match == null) continue;
    (match[2]!.toLowerCase() == 'h264' ? h264 : opus).add(match[1]!);
  }
  return lines
      .map((line) {
        final match = RegExp(r'^a=fmtp:(\d+)\s').firstMatch(line);
        if (match == null) return line;
        if (h264.contains(match[1]) &&
            !line.contains('sps-pps-idr-in-keyframe=')) {
          return '$line;sps-pps-idr-in-keyframe=1';
        }
        if (opus.contains(match[1]) &&
            !RegExp(r'(?:^|[;\s])stereo=').hasMatch(line)) {
          return '$line;stereo=1';
        }
        return line;
      })
      .join('\r\n');
}
