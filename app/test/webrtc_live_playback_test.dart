import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:linkx_flutter/core/api_error.dart';
import 'package:linkx_flutter/core/media_audio_coordinator.dart';
import 'package:linkx_flutter/live/tencent_leb_signaling.dart';
import 'package:linkx_flutter/live/webrtc_live_playback.dart';

const _source =
    'webrtc://live.example.test/live/stream?txSecret=fixture-one&txTime=ABC';
const _offer =
    'v=0\r\nm=audio 9 UDP/TLS/RTP/SAVPF 109\r\n'
    'a=rtpmap:109 opus/48000/2\r\na=fmtp:109 minptime=10\r\n'
    'm=video 9 UDP/TLS/RTP/SAVPF 102\r\n'
    'a=rtpmap:102 H264/90000\r\na=fmtp:102 packetization-mode=1\r\n';
const _answer =
    'v=0\r\nm=audio 9 UDP/TLS/RTP/SAVPF 109\r\n'
    'a=sendonly\r\nm=video 9 UDP/TLS/RTP/SAVPF 102\r\na=sendonly\r\n';

Future<void> _flush() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

class _Signal implements LebSignaling {
  final urls = <String>[], offers = <String>[];
  final tokens = <CancelToken>[];
  final stopped = <LebSession>[];
  Completer<LebSession>? pending;
  Completer<void>? pendingStop;
  Object? error, stopError;
  String answer = _answer;
  int closes = 0, stopsAfterClose = 0;
  @override
  Future<LebSession> start(
    String streamUrl,
    String offerSdp, {
    required CancelToken cancelToken,
  }) async {
    urls.add(streamUrl);
    offers.add(offerSdp);
    tokens.add(cancelToken);
    if (error case final Object value) throw value;
    if (pending != null) return pending!.future;
    return session(streamUrl);
  }

  LebSession session([String url = _source]) => LebSession(
    answerSdp: answer,
    streamUrl: url,
    signalOrigin: 'https://fake.tlivewebrtc.com',
    serverSignature: 'fixture-server-signature',
  );

  @override
  Future<void> stop(LebSession session) async {
    if (closes > 0) stopsAfterClose++;
    stopped.add(session);
    await pendingStop?.future;
    if (stopError case final Object value) throw value;
  }

  @override
  void close() => closes++;
}

class _Transceiver implements RTCRtpTransceiver {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw StateError(
    'unexpected transceiver operation ${invocation.memberName}',
  );
}

class _Peer extends RTCPeerConnection {
  final kinds = <RTCRtpMediaType?>[];
  final directions = <TransceiverDirection?>[];
  final captureTracks = <MediaStreamTrack?>[];
  RTCSessionDescription? local, remote;
  int closes = 0, disposals = 0;
  Completer<void>? localPending, remotePending, closePending;
  void Function()? onClosed;
  Future<List<StatsReport>> Function()? stats;
  int statsCalls = 0;
  @override
  Future<List<StatsReport>> getStats([MediaStreamTrack? track]) async {
    statsCalls++;
    return stats == null ? [] : await stats!();
  }

  @override
  Future<RTCRtpTransceiver> addTransceiver({
    MediaStreamTrack? track,
    RTCRtpMediaType? kind,
    RTCRtpTransceiverInit? init,
  }) async {
    kinds.add(kind);
    directions.add(init?.direction);
    captureTracks.add(track);
    return _Transceiver();
  }

  @override
  Future<RTCSessionDescription> createOffer([
    Map<String, dynamic>? constraints,
  ]) async => RTCSessionDescription(_offer, 'offer');
  @override
  Future<void> setLocalDescription(RTCSessionDescription description) async {
    local = description;
    await localPending?.future;
  }

  @override
  Future<RTCSessionDescription?> getLocalDescription() async => local;
  @override
  Future<void> setRemoteDescription(RTCSessionDescription description) async {
    remote = description;
    await remotePending?.future;
  }

  void connected() => onConnectionState?.call(
    RTCPeerConnectionState.RTCPeerConnectionStateConnected,
  );
  void disconnected() => onConnectionState?.call(
    RTCPeerConnectionState.RTCPeerConnectionStateDisconnected,
  );
  void failed() => onConnectionState?.call(
    RTCPeerConnectionState.RTCPeerConnectionStateFailed,
  );
  void track(_Track value) =>
      onTrack?.call(RTCTrackEvent(streams: const [], track: value));
  @override
  Future<void> close() async {
    closes++;
    await closePending?.future;
    onClosed?.call();
  }

  @override
  Future<void> dispose() async => disposals++;
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('unexpected peer operation ${invocation.memberName}');
}

class _Renderer implements RTCVideoRenderer {
  int initializations = 0, disposals = 0;
  Completer<void>? pending;
  Object? error;
  final sources = <MediaStream?>[];
  @override
  RTCVideoValue value = const RTCVideoValue(width: 1280, height: 720);
  @override
  Function? onResize;
  @override
  Function? onFirstFrameRendered;
  @override
  Future<void> initialize() async {
    initializations++;
    await pending?.future;
    if (error case final Object value) throw value;
  }

  @override
  Future<void> setSrcObject({MediaStream? stream, String? trackId}) async {
    sources.add(stream);
  }

  @override
  Future<void> dispose() async => disposals++;
  @override
  dynamic noSuchMethod(Invocation invocation) => throw StateError(
    'unexpected renderer operation ${invocation.memberName}',
  );
}

class _Stream extends MediaStream {
  _Stream() : super('fake-stream', 'local');
  final tracks = <MediaStreamTrack>[];
  Completer<void>? adding;
  int disposals = 0;
  @override
  Future<void> addTrack(
    MediaStreamTrack track, {
    bool addToNative = true,
  }) async {
    tracks.add(track);
    await adding?.future;
  }

  @override
  List<MediaStreamTrack> getTracks() => tracks;
  @override
  List<MediaStreamTrack> getAudioTracks() =>
      tracks.where((track) => track.kind == 'audio').toList();
  @override
  List<MediaStreamTrack> getVideoTracks() =>
      tracks.where((track) => track.kind == 'video').toList();
  @override
  Future<void> dispose() async => disposals++;
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('unexpected stream operation ${invocation.memberName}');
}

class _Track extends MediaStreamTrack {
  _Track(this.kind);
  @override
  final String kind;
  @override
  bool enabled = true;
  @override
  String get id => 'remote-$kind';
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('unexpected track operation ${invocation.memberName}');
}

class _Fixture {
  _Fixture({
    Duration timeout = const Duration(seconds: 15),
    Duration grace = const Duration(milliseconds: 30),
    Duration remoteCleanupTimeout = const Duration(milliseconds: 150),
    MediaAudioCoordinator? audioCoordinator,
    Duration progressInterval = const Duration(seconds: 2),
    Duration stallTimeout = const Duration(seconds: 12),
  }) {
    audio =
        audioCoordinator ??
        MediaAudioCoordinator(
          startPlayback: () async {
            audioEvents.add('playback-start');
            await pendingAudioStart?.future;
          },
          stopPlayback: () async {
            audioEvents.add('playback-stop');
            await pendingAudioStop?.future;
          },
          prepareCall: (liveKit) async {
            audioEvents.add('call-ready:$liveKit');
          },
        );
    player =
        WebRtcLivePlayback(
            signaling: signaling,
            peerFactory: (config) async {
              configurations.add(config);
              audioEvents.add('peer-create');
              if (pendingPeer != null) return pendingPeer!.future;
              final peer = _Peer()
                ..onClosed = () => audioEvents.add('peer-closed');
              peers.add(peer);
              return peer;
            },
            rendererFactory: () {
              final renderer = _Renderer()..pending = pendingRenderer;
              renderers.add(renderer);
              return renderer;
            },
            streamFactory: (_) async {
              if (pendingStream != null) return pendingStream!.future;
              final stream = _Stream();
              streams.add(stream);
              return stream;
            },
            beforePlay: () async {
              beforePlays++;
              await pendingBeforePlay?.future;
            },
            audioCoordinator: audio,
            connectionTimeout: timeout,
            disconnectionGrace: grace,
            remoteCleanupTimeout: remoteCleanupTimeout,
            progressInterval: progressInterval,
            stallTimeout: stallTimeout,
          )
          ..onError = errors.add
          ..canPlay = () => allowed;
  }

  final signaling = _Signal();
  final peers = <_Peer>[], renderers = <_Renderer>[], streams = <_Stream>[];
  final configurations = <Map<String, dynamic>>[];
  final errors = <String>[];
  final audioEvents = <String>[];
  Completer<RTCPeerConnection>? pendingPeer;
  Completer<MediaStream>? pendingStream;
  Completer<void>? pendingRenderer, pendingBeforePlay;
  Completer<void>? pendingAudioStart, pendingAudioStop;
  late final MediaAudioCoordinator audio;
  late WebRtcLivePlayback player;
  bool allowed = true;
  int beforePlays = 0;

  Future<void> start() async {
    await player.open(_source);
    await player.resume();
    await _flush();
  }

  Future<void> close() async {
    await player.close();
    await _flush();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final nativeCalls = <String>[];
  setUp(() {
    nativeCalls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('FlutterWebRTC.Method'), (
          call,
        ) async {
          nativeCalls.add(call.method);
          throw StateError('native operation is not allowed in this test');
        });
  });
  tearDown(() {
    expect(nativeCalls, isEmpty, reason: 'watching must not call capture APIs');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('FlutterWebRTC.Method'),
          null,
        );
  });

  test(
    'open prepares only; resume is receive-only and requests no capture',
    () async {
      final f = _Fixture();
      addTearDown(f.close);
      await f.player.open(_source);
      expect(f.player.ready, isTrue);
      expect(f.peers, isEmpty);
      expect(f.signaling.urls, isEmpty);
      await f.player.resume();
      await _flush();
      final peer = f.peers.single;
      expect(peer.kinds, [
        RTCRtpMediaType.RTCRtpMediaTypeAudio,
        RTCRtpMediaType.RTCRtpMediaTypeVideo,
      ]);
      expect(peer.directions, [
        TransceiverDirection.RecvOnly,
        TransceiverDirection.RecvOnly,
      ]);
      expect(peer.captureTracks, [null, null]);
      expect(f.configurations.single['iceServers'], isEmpty);
      expect(f.signaling.urls, [_source]);
      expect(f.signaling.offers.single, contains('sps-pps-idr-in-keyframe=1'));
      expect(f.signaling.offers.single, contains('stereo=1'));
      expect(f.beforePlays, 1);
      await f.player.resume();
      await _flush();
      expect(f.peers, hasLength(1));
    },
  );

  test('remote track attaches; actual first frame ends buffering', () async {
    final f = _Fixture();
    addTearDown(f.close);
    await f.start();
    final peer = f.peers.single, renderer = f.renderers.single;
    peer.connected();
    peer.track(_Track('audio'));
    peer.track(_Track('video'));
    await _flush();
    expect(f.streams, hasLength(1));
    expect(f.streams.single.tracks, hasLength(2));
    expect(renderer.sources, everyElement(same(f.streams.single)));
    expect(f.player.playing, isTrue);
    expect(f.player.buffering, isTrue);
    expect(f.player.hasVideo, isFalse);
    renderer.onFirstFrameRendered?.call();
    expect(f.player.buffering, isFalse);
    expect(f.player.hasVideo, isTrue);
    expect(f.player.aspectRatio, closeTo(16 / 9, 0.0001));
    renderer.value = const RTCVideoValue(
      width: 1280,
      height: 720,
      rotation: 90,
    );
    renderer.onResize?.call();
    expect(f.player.aspectRatio, closeTo(9 / 16, 0.0001));
  });

  test(
    'audio-only answer needs audio and connection, not a video frame',
    () async {
      final f = _Fixture();
      addTearDown(f.close);
      f.signaling.answer =
          'v=0\r\nm=audio 9 UDP/TLS/RTP/SAVPF 109\r\na=sendonly\r\n';
      await f.start();
      f.peers.single.track(_Track('audio'));
      await _flush();
      expect(f.player.buffering, isTrue);
      f.peers.single.connected();
      expect(f.player.buffering, isFalse);
      expect(f.player.hasVideo, isFalse);
    },
  );

  test(
    'pause disables tracks, cancels signaling and releases only once',
    () async {
      final f = _Fixture();
      addTearDown(f.close);
      await f.start();
      final peer = f.peers.single, renderer = f.renderers.single;
      final audio = _Track('audio');
      peer.connected();
      peer.track(audio);
      await _flush();
      await f.player.pause();
      await f.player.pause();
      expect(audio.enabled, isFalse);
      expect(peer.closes, 1);
      expect(peer.disposals, 1);
      expect(peer.onTrack, isNull);
      expect(renderer.disposals, 1);
      expect(renderer.sources.last, isNull);
      expect(f.streams.single.disposals, 1);
      expect(f.signaling.stopped, hasLength(1));
      expect(f.signaling.tokens.single.isCancelled, isTrue);
      expect(f.player.playing, isFalse);
      expect(f.player.buffering, isFalse);
    },
  );

  test('signature rotation does not reconnect until pause/resume', () async {
    final f = _Fixture();
    addTearDown(f.close);
    await f.start();
    const latest =
        'webrtc://live.example.test/live/stream?txSecret=fixture-new&txTime=DEF';
    f.player.updateSource(latest);
    await f.player.resume();
    await _flush();
    expect(f.signaling.urls, [_source]);
    await f.player.pause();
    await f.player.resume();
    await _flush();
    expect(f.signaling.urls, [_source, latest]);
    expect(f.peers, hasLength(2));
  });

  test(
    'source updates cannot replace the stream identity or protocol',
    () async {
      final f = _Fixture();
      addTearDown(f.close);
      await f.start();
      f.player.updateSource('webrtc://other.example.test/live/other');
      f.player.updateSource('https://live.example.test/live/stream.m3u8');
      await f.player.pause();
      await f.player.resume();
      await _flush();
      expect(f.signaling.urls, [_source, _source]);
      await expectLater(
        f.player.open('https://live.example.test/live/stream.m3u8'),
        throwsA(isA<ApiError>()),
      );
    },
  );

  test(
    'visibility guard does not create a peer or unpause on its own',
    () async {
      final f = _Fixture()..allowed = false;
      addTearDown(f.close);
      await f.start();
      expect(f.peers, isEmpty);
      expect(f.signaling.urls, isEmpty);
      f.allowed = true;
      await _flush();
      expect(f.peers, isEmpty);
      await f.player.resume();
      await _flush();
      expect(f.peers, hasLength(1));
    },
  );

  test('pause during beforePlay never allocates native resources', () async {
    final f = _Fixture()..pendingBeforePlay = Completer<void>();
    addTearDown(f.close);
    await f.start();
    await f.player.pause();
    f.pendingBeforePlay!.complete();
    await _flush();
    expect(f.renderers, isEmpty);
    expect(f.peers, isEmpty);
    expect(f.signaling.urls, isEmpty);
  });

  test(
    'late renderer initialization after close is disposed without a peer',
    () async {
      final f = _Fixture()..pendingRenderer = Completer<void>();
      addTearDown(f.close);
      await f.start();
      final renderer = f.renderers.single;
      await f.player.close();
      f.pendingRenderer!.complete();
      await _flush();
      expect(renderer.disposals, 1);
      expect(f.peers, isEmpty);
      expect(f.errors, isEmpty);
    },
  );

  test('late peer after pause is closed without signaling', () async {
    final f = _Fixture()..pendingPeer = Completer<RTCPeerConnection>();
    addTearDown(f.close);
    await f.start();
    await f.player.pause();
    final peer = _Peer();
    f.pendingPeer!.complete(peer);
    await _flush();
    expect(peer.closes, 1);
    expect(peer.disposals, 1);
    expect(f.signaling.urls, isEmpty);
    expect(f.errors, isEmpty);
  });

  test(
    'late accepted signaling session after pause is explicitly stopped',
    () async {
      final f = _Fixture();
      addTearDown(f.close);
      f.signaling.pending = Completer<LebSession>();
      await f.start();
      await f.player.pause();
      final session = f.signaling.session();
      f.signaling.pending!.complete(session);
      await _flush();
      expect(f.signaling.stopped, [session]);
      expect(f.peers.single.remote, isNull);
      expect(f.peers.single.closes, 1);
      expect(f.errors, isEmpty);
    },
  );

  test(
    'late stream created after pause is disposed and cannot attach',
    () async {
      final f = _Fixture()..pendingStream = Completer<MediaStream>();
      addTearDown(f.close);
      await f.start();
      final audio = _Track('audio');
      f.peers.single.track(audio);
      await _flush();
      await f.player.pause();
      final stream = _Stream();
      f.pendingStream!.complete(stream);
      await _flush();
      expect(audio.enabled, isFalse);
      expect(stream.disposals, 1);
      expect(stream.tracks, isEmpty);
      expect(f.renderers.single.sources.whereType<MediaStream>(), isEmpty);
    },
  );

  test(
    'stale peer callbacks cannot interrupt or attach to a replacement',
    () async {
      final f = _Fixture();
      addTearDown(f.close);
      await f.start();
      final staleState = f.peers.single.onConnectionState!;
      final staleTrack = f.peers.single.onTrack!;
      final staleFrame = f.renderers.single.onFirstFrameRendered!;
      await f.player.pause();
      await f.player.resume();
      await _flush();
      staleState(RTCPeerConnectionState.RTCPeerConnectionStateFailed);
      final track = _Track('audio');
      staleTrack(RTCTrackEvent(streams: const [], track: track));
      staleFrame();
      await _flush();
      expect(track.enabled, isFalse);
      expect(f.errors, isEmpty);
      expect(f.peers.last.closes, 0);
      expect(f.player.hasVideo, isFalse);
    },
  );

  test('first-frame timeout releases a connected but blank stream', () async {
    final f = _Fixture(timeout: const Duration(milliseconds: 80));
    addTearDown(f.close);
    await f.start();
    f.peers.single.connected();
    f.peers.single.track(_Track('audio'));
    await Future<void>.delayed(const Duration(milliseconds: 120));
    await _flush();
    expect(f.errors.single, contains('超时'));
    expect(f.peers.single.closes, 1);
    expect(f.player.playing, isFalse);
    expect(f.player.buffering, isFalse);
  });

  test('a rendered frame cancels the first-frame timeout', () async {
    final f = _Fixture(timeout: const Duration(milliseconds: 80));
    addTearDown(f.close);
    await f.start();
    f.peers.single.connected();
    f.renderers.single.onFirstFrameRendered?.call();
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(f.errors, isEmpty);
    expect(f.player.playing, isTrue);
  });

  test(
    'second disconnection after recovery receives a fresh grace timeout',
    () async {
      final f = _Fixture();
      addTearDown(f.close);
      await f.start();
      final peer = f.peers.single;
      peer.connected();
      f.renderers.single.onFirstFrameRendered?.call();
      peer.disconnected();
      peer.connected();
      peer.disconnected();
      await Future<void>.delayed(const Duration(milliseconds: 70));
      await _flush();
      expect(f.errors.single, contains('中断'));
      expect(peer.closes, 1);
    },
  );

  test(
    'signaling errors expose Chinese feedback without signed URLs',
    () async {
      final f = _Fixture();
      addTearDown(f.close);
      f.signaling.error = const ApiError('连接失败 $_source');
      await f.start();
      expect(f.errors, hasLength(1));
      expect(f.errors.single, isNot(contains('fixture-one')));
      expect(f.errors.single, isNot(contains('webrtc://')));
      expect(f.peers.single.closes, 1);
    },
  );

  test(
    'slow remote stop cannot delay local pause or the next stream',
    () async {
      final f = _Fixture();
      addTearDown(f.close);
      f.signaling.pendingStop = Completer<void>();
      await f.start();
      final previous = f.peers.single;
      await f.player.pause();
      expect(previous.closes, 1);
      expect(previous.disposals, 1);
      expect(f.renderers.single.disposals, 1);
      expect(f.signaling.stopped, hasLength(1));
      expect(f.signaling.pendingStop!.isCompleted, isFalse);
      await f.player.resume();
      await _flush();
      expect(f.peers, hasLength(2));
      expect(f.signaling.urls, hasLength(2));
      f.signaling.pendingStop!.complete();
    },
  );

  test(
    'new stream still waits for local peer release, never remote HTTP',
    () async {
      final f = _Fixture();
      addTearDown(f.close);
      f.signaling.pendingStop = Completer<void>();
      await f.start();
      final previous = f.peers.single;
      previous.closePending = Completer<void>();
      final paused = f.player.pause();
      await f.player.resume();
      await _flush();
      expect(f.peers, hasLength(1));
      expect(previous.disposals, 0);
      previous.closePending!.complete();
      await paused;
      await _flush();
      expect(previous.disposals, 1);
      expect(f.peers, hasLength(2));
      expect(f.signaling.pendingStop!.isCompleted, isFalse);
      f.signaling.pendingStop!.complete();
    },
  );

  test(
    'final close drains pending remote stops before closing signaling',
    () async {
      final f = _Fixture();
      f.signaling.pendingStop = Completer<void>();
      await f.start();
      await f.player.pause();
      var closed = false;
      final closing = f.player.close().then((_) => closed = true);
      final secondClose = f.player.close();
      await _flush();
      expect(f.signaling.closes, 0);
      expect(closed, isFalse);
      expect(f.peers.single.closes, 1);
      f.signaling.pendingStop!.complete();
      await closing;
      await secondClose;
      expect(f.signaling.closes, 1);
      expect(f.signaling.stopsAfterClose, 0);
    },
  );

  test(
    'final close bounds a stuck remote stop without reopening media',
    () async {
      final f = _Fixture(
        remoteCleanupTimeout: const Duration(milliseconds: 40),
      );
      f.signaling.pendingStop = Completer<void>();
      await f.start();
      await f.player.close().timeout(const Duration(milliseconds: 500));
      expect(f.signaling.closes, 1);
      expect(f.signaling.stopped, hasLength(1));
      expect(f.player.playing, isFalse);
      f.signaling.pendingStop!.completeError(StateError('late stop failure'));
      await _flush();
      expect(f.errors, isEmpty);
      expect(f.peers.single.closes, 1);
    },
  );

  test(
    'session arriving during final close is stopped before signaling closes',
    () async {
      final f = _Fixture();
      f.signaling.pending = Completer<LebSession>();
      f.signaling.pendingStop = Completer<void>();
      await f.start();
      final closing = f.player.close();
      await _flush();
      expect(f.signaling.closes, 0);
      final session = f.signaling.session();
      f.signaling.pending!.complete(session);
      await _flush();
      expect(f.signaling.stopped, [session]);
      expect(f.signaling.closes, 0);
      f.signaling.pendingStop!.complete();
      await closing;
      expect(f.signaling.closes, 1);
      expect(f.peers.single.remote, isNull);
    },
  );

  test(
    'session arriving beyond close budget never calls disposed signaling',
    () async {
      final f = _Fixture(
        remoteCleanupTimeout: const Duration(milliseconds: 40),
      );
      f.signaling.pending = Completer<LebSession>();
      await f.start();
      await f.player.close().timeout(const Duration(milliseconds: 500));
      expect(f.signaling.closes, 1);
      f.signaling.pending!.complete(f.signaling.session());
      await _flush();
      expect(f.signaling.stopsAfterClose, 0);
      expect(f.signaling.stopped, isEmpty);
      expect(f.peers.single.closes, 1);
      expect(f.peers.single.remote, isNull);
      expect(f.errors, isEmpty);
    },
  );

  test(
    'remote stop errors stay silent and cannot block the next stream',
    () async {
      final f = _Fixture();
      addTearDown(f.close);
      f.signaling.stopError = StateError('stop failed $_source');
      await f.start();
      await f.player.pause();
      await f.player.resume();
      await _flush();
      expect(f.peers, hasLength(2));
      expect(f.signaling.urls, hasLength(2));
      expect(f.errors, isEmpty);
    },
  );

  test(
    'audio ownership is acquired before peer and released after peer closes',
    () async {
      final f = _Fixture();
      addTearDown(f.close);
      await f.start();
      expect(f.audioEvents, ['playback-start', 'peer-create']);
      await f.player.pause();
      expect(f.audioEvents, [
        'playback-start',
        'peer-create',
        'peer-closed',
        'playback-stop',
      ]);
      await f.player.pause();
      expect(
        f.audioEvents.where((event) => event == 'playback-stop'),
        hasLength(1),
      );
    },
  );

  test(
    'pause during pending audio acquisition waits and never creates a peer',
    () async {
      final f = _Fixture()..pendingAudioStart = Completer<void>();
      addTearDown(f.close);
      await f.start();
      expect(f.audioEvents, ['playback-start']);
      var paused = false;
      final pausing = f.player.pause().then((_) => paused = true);
      await _flush();
      expect(paused, isFalse);
      f.pendingAudioStart!.complete();
      await pausing;
      await _flush();
      expect(f.audioEvents, ['playback-start', 'playback-stop']);
      expect(f.peers, isEmpty);
      expect(f.errors, isEmpty);
    },
  );

  test(
    'incoming call waits for peer close and blocks live from reacquiring audio',
    () async {
      final f = _Fixture();
      addTearDown(f.close);
      await f.start();
      f.peers.single.closePending = Completer<void>();
      final call = f.audio.acquireCall(useLiveKit: false);
      await _flush();
      expect(f.audioEvents, isNot(contains('call-ready:false')));
      f.peers.single.closePending!.complete();
      final lease = await call;
      expect(f.audioEvents, [
        'playback-start',
        'peer-create',
        'peer-closed',
        'playback-stop',
        'call-ready:false',
      ]);
      await f.player.resume();
      await _flush();
      expect(f.peers, hasLength(1));
      expect(f.errors, isEmpty);
      await lease.release();
    },
  );

  test(
    'incoming call waits for late playback activation to be undone',
    () async {
      final f = _Fixture()..pendingAudioStart = Completer<void>();
      addTearDown(f.close);
      await f.start();
      final call = f.audio.acquireCall(useLiveKit: true);
      await _flush();
      expect(f.audioEvents, ['playback-start']);
      f.pendingAudioStart!.complete();
      final lease = await call;
      await _flush();
      expect(f.audioEvents, [
        'playback-start',
        'playback-stop',
        'call-ready:true',
      ]);
      expect(f.peers, isEmpty);
      expect(f.errors, isEmpty);
      await lease.release();
    },
  );

  test('audio release must finish before the next live peer starts', () async {
    final f = _Fixture()..pendingAudioStop = Completer<void>();
    addTearDown(f.close);
    await f.start();
    final paused = f.player.pause();
    await f.player.resume();
    await _flush();
    expect(f.peers, hasLength(1));
    expect(f.audioEvents.last, 'playback-stop');
    f.pendingAudioStop!.complete();
    await paused;
    await _flush();
    expect(f.peers, hasLength(2));
    expect(f.audioEvents.take(6), [
      'playback-start',
      'peer-create',
      'peer-closed',
      'playback-stop',
      'playback-start',
      'peer-create',
    ]);
  });

  test('call handoff suspends every registered live player', () async {
    final events = <String>[];
    final audio = MediaAudioCoordinator(
      startPlayback: () async {
        events.add('start');
      },
      stopPlayback: () async {
        events.add('stop');
      },
      prepareCall: (_) async {
        events.add('call');
      },
    );
    final first = _Fixture(audioCoordinator: audio);
    final second = _Fixture(audioCoordinator: audio)
      ..pendingBeforePlay = Completer<void>();
    addTearDown(first.close);
    addTearDown(second.close);
    await first.start();
    await second.start();
    expect(second.player.buffering, isTrue);
    final call = await audio.acquireCall(useLiveKit: false);
    expect(first.peers.single.closes, 1);
    expect(second.peers, isEmpty);
    expect(first.player.playing, isFalse);
    expect(second.player.playing, isFalse);
    expect(second.player.buffering, isFalse);
    second.pendingBeforePlay!.complete();
    await _flush();
    expect(second.peers, isEmpty);
    expect(events.last, 'call');
    await call.release();
  });

  test('close is idempotent and cannot restart disposed playback', () async {
    final f = _Fixture();
    await f.start();
    await f.player.close();
    await f.player.close();
    await f.player.resume();
    await f.player.open(_source);
    await _flush();
    expect(f.signaling.closes, 1);
    expect(f.peers.single.closes, 1);
    expect(f.renderers.single.disposals, 1);
    expect(f.player.ready, isFalse);
    expect(f.player.playing, isFalse);
    expect(f.errors, isEmpty);
  });

  Future<_Fixture> progressFixture() async {
    final f = _Fixture(
      progressInterval: const Duration(milliseconds: 10),
      stallTimeout: const Duration(milliseconds: 40),
    );
    addTearDown(f.close);
    await f.start();
    f.peers.single.connected();
    f.renderers.single.onFirstFrameRendered?.call();
    return f;
  }

  List<StatsReport> inbound(num bytes, num frames, {num audioBytes = 0}) => [
    StatsReport('v', 'inbound-rtp', 0, {
      'bytesReceived': bytes,
      'framesDecoded': frames,
    }),
    StatsReport('a', 'inbound-rtp', 0, {
      'bytesReceived': audioBytes,
      'totalAudioEnergy': 0,
    }),
  ];

  test(
    'connected but no advancing media triggers bounded recoverable failure',
    () async {
      final f = await progressFixture();
      f.peers.single.stats = () async => inbound(100, 10);
      await Future<void>.delayed(const Duration(milliseconds: 110));
      expect(f.errors, hasLength(1));
      expect(f.player.recoverableError, isTrue);
      expect(f.peers.single.closes, 1);
    },
  );

  test(
    'arriving video packets without decode progress trigger recovery',
    () async {
      final f = await progressFixture();
      var bytes = 100;
      f.peers.single.stats = () async => inbound(bytes += 100, 10);
      await Future<void>.delayed(const Duration(milliseconds: 110));
      expect(f.errors, hasLength(1));
      expect(f.player.recoverableError, isTrue);
    },
  );

  test(
    'static video and silent audio packets are not falsely called stalled',
    () async {
      final f = await progressFixture();
      var audioBytes = 0;
      f.peers.single.stats = () async =>
          inbound(100, 10, audioBytes: audioBytes += 3);
      await Future<void>.delayed(const Duration(milliseconds: 110));
      expect(f.errors, isEmpty);
      expect(f.player.playing, isTrue);
    },
  );

  test(
    'first packet after static video starts a fresh decode window',
    () async {
      final f = await progressFixture();
      var audioBytes = 0;
      f.peers.single.stats = () async =>
          inbound(100, 10, audioBytes: audioBytes += 3);
      await Future<void>.delayed(const Duration(milliseconds: 110));
      expect(f.errors, isEmpty);

      final resumedPacket = Completer<void>();
      var resumedSamples = 0;
      f.peers.single.stats = () async {
        resumedSamples++;
        if (!resumedPacket.isCompleted) resumedPacket.complete();
        return inbound(
          100 + resumedSamples * 100,
          resumedSamples == 1 ? 10 : 10 + resumedSamples,
          audioBytes: audioBytes += 3,
        );
      };
      await resumedPacket.future;
      await _flush();
      expect(f.errors, isEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(resumedSamples, greaterThan(1));
      expect(f.errors, isEmpty);
      expect(f.player.playing, isTrue);
    },
  );

  test('healthy progress and counter resets do not cause recovery', () async {
    final f = await progressFixture();
    var count = 0;
    f.peers.single.stats = () async {
      count = (count + 1) % 4;
      return inbound(count * 100, count);
    };
    await Future<void>.delayed(const Duration(milliseconds: 110));
    expect(f.errors, isEmpty);
  });

  test('unsupported stats never stop otherwise healthy playback', () async {
    final f = await progressFixture();
    f.peers.single.stats = () async => throw StateError('unsupported');
    await Future<void>.delayed(const Duration(milliseconds: 110));
    expect(f.errors, isEmpty);
    expect(f.player.playing, isTrue);
  });

  test(
    'pending stats are not overlapped and late result after pause is ignored',
    () async {
      final f = await progressFixture();
      final pending = Completer<List<StatsReport>>();
      f.peers.single.stats = () => pending.future;
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(f.peers.single.statsCalls, 1);
      await f.player.pause();
      pending.complete(inbound(0, 0));
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(f.peers.single.statsCalls, 1);
      expect(f.errors, isEmpty);
    },
  );

  test('native stats pending beyond two seconds never overlap', () async {
    final f = await progressFixture();
    final pending = Completer<List<StatsReport>>();
    var samples = 0;
    f.peers.single.stats = () async {
      if (++samples == 1) return pending.future;
      return inbound(samples * 100, samples);
    };
    await Future<void>.delayed(const Duration(milliseconds: 2150));
    expect(f.peers.single.statsCalls, 1);
    expect(f.errors, isEmpty);
    expect(f.player.playing, isTrue);
    pending.complete(inbound(100, 1));
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(f.peers.single.statsCalls, greaterThan(1));
    expect(f.errors, isEmpty);
  });
}
