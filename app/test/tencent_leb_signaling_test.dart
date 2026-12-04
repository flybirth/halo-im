import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/core/api_error.dart';
import 'package:linkx_flutter/live/tencent_leb_signaling.dart';

import 'support/fakes.dart';

const stream =
    'webrtc://live.example.test/live/event?txSecret=private-signature&txTime=123';
const offer = 'v=0\r\nm=audio 9 UDP/TLS/RTP/SAVPF 111\r\n';
const answer = 'v=0\r\na=sendonly\r\n';

Map<String, dynamic> scheduled([
  String host = 'overseas-webrtc.tliveplay.com',
]) => {
  'errcode': 0,
  'data': {'signal_domain': host, 'cache_time': 60},
};
Map<String, dynamic> accepted() => {
  'errcode': 0,
  'remotesdp': {'type': 'answer', 'sdp': answer},
  'svrsig': 'private-server-signature',
};

Matcher classifiedError({required bool retryable}) => isA<ApiError>()
    .having((e) => e.retryable, 'retryable', retryable)
    .having(
      (e) => e.message,
      'sanitized feedback',
      allOf(
        isNot(contains('private')),
        isNot(contains('webrtc://')),
        isNot(contains('txSecret')),
        isNot(contains('v=0')),
      ),
    );

class Fixture {
  Fixture(Handler handler, {Dio? client}) {
    dio = client ?? Dio();
    adapter = FakeAdapter(handler);
    dio.httpClientAdapter = adapter;
    signal = TencentLebSignaling(dio: dio);
  }
  late final Dio dio;
  late final FakeAdapter adapter;
  late final TencentLebSignaling signal;
  final token = CancelToken();
  Future<LebSession> start() => signal.start(stream, offer, cancelToken: token);
  List<RequestOptions> get pull =>
      adapter.requests.where((r) => r.path.endsWith('/pullstream')).toList();
}

void main() {
  test(
    'uses official scheduler then Tencent pull contract, preserving signed URL',
    () async {
      final f = Fixture(
        (r) =>
            reply(r.path.endsWith('/signal_query') ? scheduled() : accepted()),
      );
      addTearDown(f.signal.close);
      final result = await f.start();
      expect(result.answerSdp, answer);
      expect(result.signalOrigin, 'https://overseas-webrtc.tliveplay.com');
      expect(result.streamUrl, stream);
      final query = jsonDecode(f.adapter.requests.first.data as String) as Map;
      expect(query['domain'], 'live.example.test');
      expect(query['requestid'], hasLength(16));
      expect(query.toString(), isNot(contains('private-signature')));
      final body = jsonDecode(f.pull.single.data as String) as Map;
      expect(body['streamurl'], stream);
      expect(body['localsdp'], {'type': 'offer', 'sdp': offer});
      expect(body['sessionId'], hasLength(16));
      expect(body.containsKey('license'), false);
      expect(body.containsKey('packageName'), false);
      expect(body.containsKey('appId'), false);
      for (final request in f.adapter.requests) {
        expect(request.uri.scheme, 'https');
        expect(request.followRedirects, false);
        expect(request.maxRedirects, 0);
        expect(request.headers['content-type'], 'text/plain;charset=utf-8');
      }
    },
  );

  test(
    'never forwards inherited business auth, cookies or interceptors',
    () async {
      var intercepted = false;
      final dio = Dio(
        BaseOptions(
          headers: {'Authorization': 'Bearer secret', 'Cookie': 'secret'},
        ),
      );
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (r, handler) {
            intercepted = true;
            handler.next(r);
          },
        ),
      );
      final f = Fixture(
        (r) =>
            reply(r.path.endsWith('/signal_query') ? scheduled() : accepted()),
        client: dio,
      );
      addTearDown(f.signal.close);
      await f.start();
      expect(intercepted, false);
      for (final request in f.adapter.requests) {
        expect(
          request.headers.keys.map((key) => key.toLowerCase()),
          isNot(contains('authorization')),
        );
        expect(
          request.headers.keys.map((key) => key.toLowerCase()),
          isNot(contains('cookie')),
        );
      }
    },
  );

  test(
    'stop uses only the exact accepted server and server signature',
    () async {
      final f = Fixture(
        (r) =>
            reply(r.path.endsWith('/signal_query') ? scheduled() : accepted()),
      );
      addTearDown(f.signal.close);
      final result = await f.start();
      await f.signal.stop(result);
      final request = f.adapter.requests.last;
      expect(
        request.path,
        'https://overseas-webrtc.tliveplay.com/webrtc/v1/stopstream',
      );
      expect(jsonDecode(request.data as String), {
        'streamurl': stream,
        'svrsig': 'private-server-signature',
      });
    },
  );

  for (final host in [
    'evil.example',
    'overseas-webrtc.tliveplay.com.evil.example',
    'https://overseas-webrtc.tliveplay.com',
    'overseas-webrtc.tliveplay.com:443',
    'evil@overseas-webrtc.tliveplay.com',
    '127.0.0.1',
    'evil..tliveplay.com',
  ]) {
    test('untrusted scheduler host is never sent a stream: $host', () async {
      final f = Fixture(
        (r) => reply(
          r.path.endsWith('/signal_query') ? scheduled(host) : accepted(),
        ),
      );
      addTearDown(f.signal.close);
      await f.start();
      expect(f.pull.single.uri.host, 'overseas-webrtc.tlivewebrtc.com');
      expect(f.adapter.requests.every((r) => r.uri.scheme == 'https'), true);
    });
  }

  test('scheduler outage uses bounded backup then official fallback', () async {
    final f = Fixture(
      (r) => r.path.endsWith('/signal_query')
          ? reply({}, status: 503)
          : reply(accepted()),
    );
    addTearDown(f.signal.close);
    await f.start();
    expect(f.adapter.requests, hasLength(3));
    expect(f.pull.single.uri.host, 'overseas-webrtc.tlivewebrtc.com');
  });

  test(
    'transport errors try sequential candidates at most three times',
    () async {
      final f = Fixture(
        (r) => r.path.endsWith('/signal_query')
            ? reply(scheduled())
            : reply({}, status: 502),
      );
      addTearDown(f.signal.close);
      await expectLater(f.start(), throwsA(classifiedError(retryable: true)));
      expect(f.pull, hasLength(3));
      expect(f.pull.map((r) => r.uri.host).toSet(), hasLength(3));
    },
  );

  for (final type in [
    DioExceptionType.connectionTimeout,
    DioExceptionType.sendTimeout,
    DioExceptionType.receiveTimeout,
    DioExceptionType.connectionError,
  ]) {
    test('pull $type exhausts bounded endpoints and is retryable', () async {
      final f = Fixture((r) {
        if (r.path.endsWith('/signal_query')) return reply(scheduled());
        throw DioException(
          requestOptions: r,
          type: type,
          message: 'private transport detail: $stream $offer',
          error: StateError('private platform detail'),
        );
      });
      addTearDown(f.signal.close);
      await expectLater(f.start(), throwsA(classifiedError(retryable: true)));
      expect(f.pull, hasLength(3));
      expect(f.pull.map((r) => r.uri.host).toSet(), hasLength(3));
    });
  }

  test(
    'temporary connection failure can recover on the next endpoint',
    () async {
      var attempts = 0;
      final f = Fixture((r) {
        if (r.path.endsWith('/signal_query')) return reply(scheduled());
        if (++attempts == 1) {
          throw DioException(
            requestOptions: r,
            type: DioExceptionType.connectionError,
          );
        }
        return reply(accepted());
      });
      addTearDown(f.signal.close);
      final session = await f.start();
      expect(f.pull, hasLength(2));
      expect(session.signalOrigin, 'https://overseas-webrtc.tlivewebrtc.com');
    },
  );

  for (final type in [
    DioExceptionType.badCertificate,
    DioExceptionType.unknown,
    DioExceptionType.badResponse,
  ]) {
    test(
      'pull $type is terminal and never replays signed credentials',
      () async {
        final f = Fixture((r) {
          if (r.path.endsWith('/signal_query')) return reply(scheduled());
          throw DioException(
            requestOptions: r,
            type: type,
            message: 'private certificate/server details: $stream $offer',
          );
        });
        addTearDown(f.signal.close);
        await expectLater(
          f.start(),
          throwsA(classifiedError(retryable: false)),
        );
        expect(f.pull, hasLength(1));
      },
    );
  }

  for (final status in [408, 429, 500, 502, 503, 504, 599]) {
    test('HTTP $status is transient with a bounded endpoint budget', () async {
      final f = Fixture(
        (r) => r.path.endsWith('/signal_query')
            ? reply(scheduled())
            : ResponseBody.fromString('private: $stream $offer', status),
      );
      addTearDown(f.signal.close);
      await expectLater(f.start(), throwsA(classifiedError(retryable: true)));
      expect(f.pull, hasLength(3));
    });
  }

  for (final status in [400, 405, 409, 422]) {
    test(
      'HTTP $status is not classified as a transient transport failure',
      () async {
        final f = Fixture(
          (r) => r.path.endsWith('/signal_query')
              ? reply(scheduled())
              : ResponseBody.fromString('private: $stream $offer', status),
        );
        addTearDown(f.signal.close);
        await expectLater(
          f.start(),
          throwsA(classifiedError(retryable: false)),
        );
        expect(f.pull, hasLength(1));
      },
    );
  }

  for (final body in [
    '{"errcode":0,"private":',
    '<html>private proxy page</html>',
    '[]',
    'null',
    '"private string, not a response object"',
  ]) {
    test('invalid JSON/object response is terminal: $body', () async {
      final f = Fixture(
        (r) => r.path.endsWith('/signal_query')
            ? reply(scheduled())
            : ResponseBody.fromString(body, 200),
      );
      addTearDown(f.signal.close);
      await expectLater(f.start(), throwsA(classifiedError(retryable: false)));
      expect(f.pull, hasLength(1));
    });
  }

  test(
    'service auth/stream rejection is terminal and hides remote raw details',
    () async {
      final f = Fixture(
        (r) => reply(
          r.path.endsWith('/signal_query')
              ? scheduled()
              : {'errcode': -50004, 'errmsg': '$stream leaked SDP $offer'},
        ),
      );
      addTearDown(f.signal.close);
      await expectLater(
        f.start(),
        throwsA(
          isA<ApiError>()
              .having((e) => e.retryable, 'retryable', false)
              .having(
                (e) => e.message,
                'safe text',
                allOf(
                  isNot(contains('private')),
                  isNot(contains('webrtc://')),
                  isNot(contains('v=0')),
                ),
              ),
        ),
      );
      expect(f.pull, hasLength(1));
    },
  );

  for (final status in [301, 302, 307, 401, 403, 404]) {
    test('HTTP $status does not redirect/replay signed credentials', () async {
      final f = Fixture(
        (r) => r.path.endsWith('/signal_query')
            ? reply(scheduled())
            : ResponseBody.fromString(
                '',
                status,
                headers: {
                  'location': ['https://evil.example/steal'],
                },
              ),
      );
      addTearDown(f.signal.close);
      await expectLater(f.start(), throwsA(classifiedError(retryable: false)));
      expect(f.pull, hasLength(1));
    });
  }

  test('invalid remote SDP is a terminal clean error', () async {
    final f = Fixture(
      (r) => reply(
        r.path.endsWith('/signal_query')
            ? scheduled()
            : {
                'errcode': 0,
                'remotesdp': {'type': 'offer', 'sdp': answer},
                'svrsig': 'signature',
              },
      ),
    );
    addTearDown(f.signal.close);
    await expectLater(f.start(), throwsA(classifiedError(retryable: false)));
    expect(f.pull, hasLength(1));
  });

  test('already-cancelled request makes no network calls', () async {
    final f = Fixture((r) => reply(accepted()));
    addTearDown(f.signal.close);
    f.token.cancel('do not display private cancellation reason');
    await expectLater(
      f.start(),
      throwsA(isA<ApiError>().having((e) => e.message, 'safe', '播放已取消')),
    );
    expect(f.adapter.requests, isEmpty);
  });

  test(
    'cancellation during scheduling prevents any signed pull request',
    () async {
      final pending = Completer<ResponseBody>();
      final f = Fixture((r) => pending.future);
      addTearDown(f.signal.close);
      final start = f.start();
      final assertion = expectLater(start, throwsA(isA<ApiError>()));
      await Future<void>.delayed(Duration.zero);
      f.token.cancel();
      pending.complete(reply(scheduled()));
      await assertion;
      expect(f.pull, isEmpty);
    },
  );

  test('unsafe stop endpoint receives no signed stream', () async {
    final f = Fixture((r) => reply({}));
    addTearDown(f.signal.close);
    for (final origin in [
      'http://overseas-webrtc.tliveplay.com',
      'https://evil.example',
      'https://overseas-webrtc.tliveplay.com/path',
      'https://user@overseas-webrtc.tliveplay.com',
    ]) {
      await f.signal.stop(
        LebSession(
          answerSdp: answer,
          streamUrl: stream,
          signalOrigin: origin,
          serverSignature: 'secret',
        ),
      );
    }
    expect(f.adapter.requests, isEmpty);
  });

  test(
    'stop network failure is bounded and never surfaces native text',
    () async {
      final f = Fixture((r) => reply({}, status: 503));
      addTearDown(f.signal.close);
      await f.signal.stop(
        const LebSession(
          answerSdp: answer,
          streamUrl: stream,
          signalOrigin: 'https://overseas-webrtc.tliveplay.com',
          serverSignature: 'secret',
        ),
      );
      expect(f.adapter.requests, hasLength(1));
      expect(
        f.adapter.requests.single.receiveTimeout,
        const Duration(seconds: 3),
      );
    },
  );

  test(
    'rejects non-WebRTC, user info and malformed offers before network',
    () async {
      final f = Fixture((r) => reply(accepted()));
      addTearDown(f.signal.close);
      for (final url in [
        'https://live.example.test/live/stream.m3u8',
        'webrtc://user:secret@live.example.test/live/event',
        'webrtc://live.example.test',
      ]) {
        await expectLater(
          f.signal.start(url, offer, cancelToken: f.token),
          throwsA(isA<ApiError>()),
        );
      }
      await expectLater(
        f.signal.start(stream, 'invalid', cancelToken: f.token),
        throwsA(isA<ApiError>()),
      );
      expect(f.adapter.requests, isEmpty);
    },
  );

  test('close is idempotent and later starts cannot connect', () async {
    final f = Fixture((r) => reply(accepted()));
    f.signal.close();
    f.signal.close();
    await expectLater(f.start(), throwsA(isA<ApiError>()));
    expect(f.adapter.requests, isEmpty);
  });

  test('SDP hints target actual H264 and Opus payloads and are idempotent', () {
    const sdp =
        'v=0\r\na=rtpmap:96 H264/90000\r\na=fmtp:96 packetization-mode=1\r\n'
        'a=rtpmap:109 opus/48000/2\r\na=fmtp:109 minptime=10\r\n'
        'a=rtpmap:111 VP8/90000\r\na=fmtp:111 test=1\r\n';
    final prepared = prepareLebOfferSdp(sdp);
    expect(
      prepared,
      contains('a=fmtp:96 packetization-mode=1;sps-pps-idr-in-keyframe=1'),
    );
    expect(prepared, contains('a=fmtp:109 minptime=10;stereo=1'));
    expect(prepared, contains('a=fmtp:111 test=1\r\n'));
    expect(prepareLebOfferSdp(prepared), prepared);
  });
}
