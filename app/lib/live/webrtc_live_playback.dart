import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../core/api_error.dart';
import '../core/media_audio_coordinator.dart';
import '../ui/voice_message_tile.dart';
import 'live_controller.dart';
import 'live_watch_playback.dart';
import 'tencent_leb_signaling.dart';

/// Standard receive-only WebRTC; no Tencent native player, package-bound
/// player License, local capture, or high-latency protocol fallback.
class WebRtcLivePlayback extends LiveWatchPlayback
    implements LivePlaybackSourceUpdates {
  WebRtcLivePlayback({
    LebSignaling? signaling,
    Future<RTCPeerConnection> Function(Map<String, dynamic>)? peerFactory,
    RTCVideoRenderer Function()? rendererFactory,
    Future<MediaStream> Function(String)? streamFactory,
    Future<void> Function()? beforePlay,
    MediaAudioCoordinator? audioCoordinator,
    this.connectionTimeout = const Duration(seconds: 15),
    this.disconnectionGrace = const Duration(seconds: 6),
    this.remoteCleanupTimeout = const Duration(seconds: 3),
    this.progressInterval = const Duration(seconds: 2),
    this.stallTimeout = const Duration(seconds: 12),
  }) : _signaling = signaling ?? TencentLebSignaling(),
       _peerFactory = peerFactory ?? createPeerConnection,
       _rendererFactory = rendererFactory ?? RTCVideoRenderer.new,
       _streamFactory = streamFactory ?? createLocalMediaStream,
       _beforePlay = beforePlay ?? VoiceMessageTile.pauseActive,
       _audio = audioCoordinator ?? MediaAudioCoordinator.instance {
    _audio.registerPlayback(this, pause);
  }

  final LebSignaling _signaling;
  final Future<RTCPeerConnection> Function(Map<String, dynamic>) _peerFactory;
  final RTCVideoRenderer Function() _rendererFactory;
  final Future<MediaStream> Function(String) _streamFactory;
  final Future<void> Function() _beforePlay;
  final MediaAudioCoordinator _audio;
  final Duration connectionTimeout, disconnectionGrace, remoteCleanupTimeout;
  final Duration progressInterval, stallTimeout;
  _LiveRun? _run;
  String _url = '';
  bool _closed = false, _requested = false, _signalingClosed = false;
  bool _recoverableError = false;
  int _epoch = 0;
  Future<void> _cleanup = Future<void>.value();
  Future<void>? _closeFuture;
  final _pendingSignals = <Future<void>>{}, _pendingStops = <Future<void>>{};

  @override
  bool get ready => !_closed && _url.isNotEmpty;
  @override
  bool get playing => _run?.connected == true && _requested;
  @override
  bool get buffering =>
      _run != null && (!(_run!.firstMedia) || !(_run!.connected));
  @override
  bool get hasVideo => _run?.firstVideo == true;
  @override
  bool get recoverableError => _recoverableError;
  @override
  double get aspectRatio {
    final value = _run?.renderer?.value;
    if (value == null || value.width <= 0 || value.height <= 0) return 16 / 9;
    return value.rotation % 180 == 0
        ? value.width / value.height
        : value.height / value.width;
  }

  bool get _allowed => !_closed && _requested && canPlay?.call() != false;
  bool _current(_LiveRun run) =>
      _allowed && identical(_run, run) && run.epoch == _epoch;
  void _notify() {
    if (!_closed) notifyListeners();
  }

  @override
  Future<void> open(String url) async {
    if (_closed) return;
    if (playbackIdentity(url).isEmpty) {
      throw const ApiError('此直播暂未提供快直播地址，请稍后重试');
    }
    await pause();
    if (_closed) return;
    _url = url;
    _notify();
  }

  @override
  void updateSource(String url) {
    if (!_closed &&
        playbackIdentity(url).isNotEmpty &&
        playbackIdentity(url) == playbackIdentity(_url)) {
      _url = url;
    }
  }

  @override
  Future<void> resume() async {
    if (!ready || canPlay?.call() == false) return;
    _requested = true;
    if (_run != null) return;
    _recoverableError = false;
    final run = _LiveRun(++_epoch, _url);
    _run = run;
    run.timeout = Timer(connectionTimeout, () {
      if (_current(run)) {
        _fail(run, '直播连接超时，请检查网络后重试', recoverable: true);
      }
    });
    _notify();
    // Do not hold the controller's pause queue behind an HTTP/native future.
    // Every asynchronous boundary checks run ownership before producing media.
    unawaited(_start(run));
  }

  Future<void> _start(_LiveRun run) async {
    try {
      await _cleanup;
      if (!_current(run)) return;
      // The audio device is built once. Media usage plays through the
      // speaker, the same way a video does. A later call cannot change it.
      await prepareLivePlaybackAudio();
      if (!_current(run)) return;
      await _beforePlay();
      if (!_current(run)) return;
      final renderer = _rendererFactory();
      // Assign only after initialization. If cancelled while initializing, the
      // finally block below still disposes this late renderer safely.
      try {
        await renderer.initialize();
      } catch (_) {
        await renderer.dispose().catchError((Object _) {});
        rethrow;
      }
      run.renderer = renderer;
      if (!_current(run)) return;
      renderer.onFirstFrameRendered = () {
        if (!_current(run)) return;
        run.firstVideo = true;
        _firstMedia(run);
      };
      renderer.onResize = () {
        if (_current(run)) _notify();
      };
      final audio = await (run.audioAcquisition = _audio.acquirePlayback(
        isCurrent: () => _current(run),
      ));
      if (!_current(run)) return;
      if (audio == null) {
        // A call reserved the audio session while this run was preparing.
        // Hand the session over without reporting a playback/network failure.
        await pause();
        return;
      }
      final peer = await _peerFactory({
        'iceServers': <Object>[],
        'sdpSemantics': 'unified-plan',
        'bundlePolicy': 'max-bundle',
        'rtcpMuxPolicy': 'require',
      });
      run.peer = peer;
      if (!_current(run)) return;
      peer.onTrack = (event) {
        event.track.enabled = _current(run);
        run.tracks.add(event.track);
        if (_current(run)) unawaited(_track(run, event.track));
      };
      peer.onConnectionState = (state) {
        if (!_current(run)) return;
        switch (state) {
          case RTCPeerConnectionState.RTCPeerConnectionStateConnected:
            run.connected = true;
            run.disconnectTimer?.cancel();
            run.disconnectTimer = null;
            if (!run.expectsVideo && run.hasAudio) _firstMedia(run);
            _notify();
          case RTCPeerConnectionState.RTCPeerConnectionStateDisconnected:
            run.connected = false;
            run.disconnectTimer ??= Timer(disconnectionGrace, () {
              if (_current(run) && !run.connected) {
                _fail(run, '网络连接已中断，请点击重试', recoverable: true);
              }
            });
            _notify();
          case RTCPeerConnectionState.RTCPeerConnectionStateFailed:
          case RTCPeerConnectionState.RTCPeerConnectionStateClosed:
            _fail(run, '快直播连接暂时中断，请点击重试', recoverable: true);
          default:
            break;
        }
      };
      // No getUserMedia, no send track, no capture permissions for watching.
      await peer.addTransceiver(
        kind: RTCRtpMediaType.RTCRtpMediaTypeAudio,
        init: RTCRtpTransceiverInit(direction: TransceiverDirection.RecvOnly),
      );
      if (!_current(run)) return;
      await peer.addTransceiver(
        kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
        init: RTCRtpTransceiverInit(direction: TransceiverDirection.RecvOnly),
      );
      if (!_current(run)) return;
      final offer = await peer.createOffer({'voiceActivityDetection': false});
      if (!_current(run)) return;
      await peer.setLocalDescription(
        RTCSessionDescription(prepareLebOfferSdp(offer.sdp ?? ''), 'offer'),
      );
      if (!_current(run)) return;
      final local = await peer.getLocalDescription();
      if (!_current(run)) return;
      if (local?.sdp == null || local!.sdp!.isEmpty) {
        throw const ApiError('无法建立直播连接，请重试');
      }
      // The server is ICE-lite. As in the official LEB web plugin, send the
      // offer immediately; no public STUN/TURN or slow gathering wait needed.
      final session = await _requestSession(run, local.sdp!);
      if (session == null || !_current(run)) return;
      run.expectsVideo = _answerHasVideo(session.answerSdp);
      await peer.setRemoteDescription(
        RTCSessionDescription(session.answerSdp, 'answer'),
      );
      if (!_current(run)) return;
      if (!run.expectsVideo && run.connected && run.hasAudio) _firstMedia(run);
    } catch (error) {
      if (_current(run)) {
        _fail(
          run,
          error is ApiError ? error.message : '快直播暂时无法连接，请点击重试',
          recoverable: error is ApiError && error.retryable,
        );
      }
    } finally {
      if (!_current(run)) await _release(run);
    }
  }

  Future<LebSession?> _requestSession(_LiveRun run, String offer) async {
    if (!_current(run) || _signalingClosed) return null;
    // Track only the network phase, not native initialization: a renderer or
    // peer that completes late is independently released in _start's finally.
    final done = Completer<void>();
    _pendingSignals.add(done.future);
    try {
      final session = await _signaling.start(
        run.url,
        offer,
        cancelToken: run.cancel,
      );
      if (!_current(run)) {
        _queueRemoteStop(session);
        return null;
      }
      run.session = session;
      return session;
    } finally {
      _pendingSignals.remove(done.future);
      done.complete();
    }
  }

  void _queueRemoteStop(LebSession session) {
    // The final close has a fixed budget. A network operation that ignores
    // cancellation beyond that budget must not call a disposed HTTP client.
    if (_signalingClosed) return;
    final stop = Future<void>.sync(() => _signaling.stop(session))
        .timeout(remoteCleanupTimeout, onTimeout: () {})
        .catchError((Object _) {});
    _pendingStops.add(stop);
    unawaited(
      stop.then<void>((_) {
        _pendingStops.remove(stop);
      }),
    );
  }

  Future<void> _drainRemoteCleanup() async {
    while (!_signalingClosed &&
        (_pendingSignals.isNotEmpty || _pendingStops.isNotEmpty)) {
      // A cancelled start can still acknowledge a session while we drain.
      // _requestSession queues its stop before completing the tracked future.
      await Future.wait([..._pendingSignals, ..._pendingStops]);
    }
  }

  Future<void> _track(_LiveRun run, MediaStreamTrack track) async {
    try {
      final stream = await (run.streamFuture ??= _streamFactory(
        'linkx-live-${run.epoch}',
      ));
      run.stream = stream;
      if (!_current(run)) {
        track.enabled = false;
        await _release(run);
        return;
      }
      await stream.addTrack(track);
      if (!_current(run)) return;
      if (track.kind == 'audio') {
        run.hasAudio = true;
      }
      // Use the awaitable setter so exceptions are caught, not emitted by a
      // renderer's asynchronous property setter after the page has closed.
      await run.renderer!.setSrcObject(stream: stream);
      if (!_current(run)) return;
      if (!run.expectsVideo && run.connected && run.hasAudio) _firstMedia(run);
      _notify();
    } catch (_) {
      if (_current(run)) _fail(run, '直播画面暂时不可用，请点击重试');
    }
  }

  void _firstMedia(_LiveRun run) {
    if (!_current(run)) return;
    run.firstMedia = true;
    run.timeout?.cancel();
    run.progressTimer ??= Timer.periodic(progressInterval, (_) {
      if (_current(run) && run.connected && !run.statsBusy) {
        unawaited(_checkProgress(run));
      }
    });
    _notify();
  }

  Future<void> _checkProgress(_LiveRun run) async {
    final peer = run.peer;
    if (peer == null || !_current(run)) return;
    run.statsBusy = true;
    try {
      // Stats are optional and do not block pause/close. Keep ownership until
      // the actual native request settles: a Dart timeout cannot cancel it and
      // would otherwise let periodic ticks accumulate more native requests.
      final reports = await peer.getStats();
      if (!_current(run) || !run.connected) return;
      num bytes = 0, frames = 0, videoBytes = 0, audioBytes = 0;
      var hasBytes = false, hasFrames = false;
      for (final report in reports) {
        if (report.type != 'inbound-rtp') continue;
        final data = report.values;
        final received = data['bytesReceived'];
        final decoded = data['framesDecoded'];
        if (received is num) {
          hasBytes = true;
          bytes += received;
          if (data['kind'] == 'audio') audioBytes += received;
        }
        if (decoded is num) {
          hasFrames = true;
          frames += decoded;
          if (received is num) videoBytes += received;
        }
      }
      final now = run.progressClock.elapsed;
      if (hasBytes) {
        if (audioBytes > 0 && run.lastAudioBytes == null) {
          run.lastAudioBytes = audioBytes;
          // One reminder once packets exist. The voice unit has reset the
          // port by then. Later reminders would race 连麦 taking the session.
          unawaited(_audio.retainPlaybackRoute());
        } else if (audioBytes > 0) {
          run.lastAudioBytes = audioBytes;
        }
        if (run.lastBytes == null || bytes != run.lastBytes) {
          run.lastPacketProgress = now;
        } else if (now - run.lastPacketProgress >= stallTimeout) {
          _fail(run, '直播数据暂时中断，请重试', recoverable: true);
          return;
        }
        run.lastBytes = bytes;
      }
      if (hasFrames) {
        if (run.lastFrames == null ||
            frames != run.lastFrames ||
            run.lastVideoBytes == null ||
            videoBytes <= run.lastVideoBytes!) {
          run.decodeStallSince = null;
        } else {
          // Only count a continuous window of new video packets without a
          // decoded frame. A static source may resume with its first packet
          // arriving just before decoding; earlier silence is not a stall.
          run.decodeStallSince ??= now;
          if (now - run.decodeStallSince! >= stallTimeout) {
            _fail(run, '直播画面暂时停滞，请重试', recoverable: true);
          }
        }
        run.lastFrames = frames;
        run.lastVideoBytes = videoBytes;
      }
    } catch (_) {
      // Stats are optional on some platforms. An unavailable diagnostic must
      // never stop otherwise healthy media or leak native/SDP details.
    } finally {
      run.statsBusy = false;
    }
  }

  void _fail(_LiveRun run, String message, {bool recoverable = false}) {
    if (!identical(_run, run) || _closed) return;
    _run = null;
    _requested = false;
    _recoverableError = recoverable;
    ++_epoch;
    _silence(run);
    _cleanup = _release(run);
    // Only controlled messages, never SDP, server diagnostics or signed URLs.
    final safe =
        RegExp(
          r'://|txSecret|txTime|usersig|\n',
          caseSensitive: false,
        ).hasMatch(message)
        ? '快直播暂时无法连接，请点击重试'
        : message;
    onError?.call(safe);
    _notify();
  }

  void _silence(_LiveRun run) {
    run.cancel.cancel();
    run.timeout?.cancel();
    run.disconnectTimer?.cancel();
    run.progressTimer?.cancel();
    for (final track in run.tracks) {
      try {
        track.enabled = false;
      } catch (_) {
        /* Already released. */
      }
    }
    run.tracks.clear();
  }

  Future<void> _release(_LiveRun run) {
    _silence(run);
    final next = run.cleanup.then((_) async {
      final peer = run.peer;
      run.peer = null;
      if (peer != null) {
        peer.onTrack = null;
        peer.onConnectionState = null;
        try {
          await peer.close();
        } catch (_) {
          /* Best effort. */
        }
        try {
          await peer.dispose();
        } catch (_) {
          /* Best effort. */
        }
      }
      final renderer = run.renderer;
      run.renderer = null;
      if (renderer != null) {
        renderer.onFirstFrameRendered = null;
        renderer.onResize = null;
        try {
          await renderer.setSrcObject(stream: null);
        } catch (_) {
          /* Released. */
        }
        try {
          await renderer.dispose();
        } catch (_) {
          /* Released. */
        }
      }
      final stream = run.stream;
      run.stream = null;
      if (stream != null) {
        try {
          await stream.dispose();
        } catch (_) {
          /* Released. */
        }
      }
      final audio = run.audioAcquisition;
      run.audioAcquisition = null;
      if (audio != null) {
        try {
          // Wait for an in-flight acquire too. The call-side coordinator has
          // already reserved ownership, and must not race a late activation.
          final lease = await audio;
          await lease?.release();
        } catch (_) {
          /* Failed acquisitions do not own a session. */
        }
      }
      final session = run.session;
      run.session = null;
      if (session != null) _queueRemoteStop(session);
    });
    return run.cleanup = next.catchError((Object _) {});
  }

  @override
  Future<void> pause() {
    _requested = false;
    ++_epoch;
    final run = _run;
    _run = null;
    if (run != null) _cleanup = _release(run);
    _notify();
    return _cleanup;
  }

  @override
  Future<void> close() => _closeFuture ??= _close();

  Future<void> _close() async {
    _closed = true;
    await pause();
    _audio.unregisterPlayback(this);
    _url = '';
    try {
      // Local media is already released. Only final disposal waits for the
      // bounded, best-effort remote stop; pause/resume never waits for HTTP.
      await _drainRemoteCleanup().timeout(
        remoteCleanupTimeout,
        onTimeout: () {},
      );
    } finally {
      _signalingClosed = true;
      _signaling.close();
      super.dispose();
    }
  }

  @override
  Widget buildView({bool fill = false}) {
    final renderer = _run?.renderer;
    if (renderer == null) return const SizedBox.expand();
    // Size the texture to the fitted frame. RTCVideoView's own FittedBox
    // leaves a landscape share as a left sliver when the stage is a tall
    // phone, because the platform texture does not follow that scale.
    return ValueListenableBuilder<RTCVideoValue>(
      valueListenable: renderer,
      builder: (context, value, _) {
        return LayoutBuilder(
          builder: (context, constraints) {
            final maxWidth = constraints.maxWidth;
            final maxHeight = constraints.maxHeight;
            final aspect = value.width > 0 && value.height > 0
                ? value.aspectRatio
                : 16 / 9;
            final fitted = _fittedVideoSize(
              maxWidth,
              maxHeight,
              aspect,
              cover: fill,
            );
            return ClipRect(
              child: Center(
                child: SizedBox(
                  width: fitted.width,
                  height: fitted.height,
                  child: RTCVideoView(
                    renderer,
                    objectFit:
                        RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

/// Largest size of [aspect] (width / height) that fits, or the smallest that
/// covers. Zero or unbounded constraints fall back to a 16:9 frame.
Size _fittedVideoSize(
  double maxWidth,
  double maxHeight,
  double aspect, {
  bool cover = false,
}) {
  final safeAspect = aspect.isFinite && aspect > 0 ? aspect : 16 / 9;
  final widthBound = maxWidth.isFinite && maxWidth > 0 ? maxWidth : 16.0;
  final heightBound = maxHeight.isFinite && maxHeight > 0
      ? maxHeight
      : widthBound / safeAspect;
  final boxAspect = widthBound / heightBound;
  final limitByWidth = cover ? boxAspect > safeAspect : boxAspect < safeAspect;
  if (limitByWidth) {
    return Size(widthBound, widthBound / safeAspect);
  }
  return Size(heightBound * safeAspect, heightBound);
}

class _LiveRun {
  _LiveRun(this.epoch, this.url);
  final int epoch;
  final String url;
  final cancel = CancelToken();
  RTCPeerConnection? peer;
  RTCVideoRenderer? renderer;
  MediaStream? stream;
  Future<MediaStream>? streamFuture;
  Future<MediaAudioLease?>? audioAcquisition;
  LebSession? session;
  final tracks = <MediaStreamTrack>{};
  bool connected = false, firstMedia = false, firstVideo = false;
  bool expectsVideo = true, hasAudio = false;
  Timer? timeout, disconnectTimer, progressTimer;
  num? lastAudioBytes;
  final progressClock = Stopwatch()..start();
  bool statsBusy = false;
  num? lastBytes, lastFrames, lastVideoBytes;
  Duration lastPacketProgress = Duration.zero;
  Duration? decodeStallSince;
  Future<void> cleanup = Future<void>.value();
}

/// Android builds the WebRTC player as a voice call unless this runs
/// before the first peer. Those attributes cannot be changed later, and
/// voice-call audio comes out of the earpiece.
Future<void> prepareLivePlaybackAudio() async {
  if (!WebRTC.platformIsAndroid || WebRTC.initialized) return;
  await WebRTC.initialize(
    options: {
      'androidAudioConfiguration': AndroidAudioConfiguration(
        manageAudioFocus: true,
        androidAudioMode: AndroidAudioMode.normal,
        androidAudioFocusMode: AndroidAudioFocusMode.gain,
        androidAudioStreamType: AndroidAudioStreamType.music,
        androidAudioAttributesUsageType: AndroidAudioAttributesUsageType.media,
        androidAudioAttributesContentType: AndroidAudioAttributesContentType.movie,
      ).toMap(),
    },
  );
}

bool _answerHasVideo(String sdp) {
  final sections = sdp.split(RegExp(r'(?=m=)'));
  return sections.any(
    (section) =>
        section.startsWith('m=video ') &&
        !section.startsWith('m=video 0 ') &&
        !section.contains('a=inactive') &&
        !section.contains('a=recvonly'),
  );
}
