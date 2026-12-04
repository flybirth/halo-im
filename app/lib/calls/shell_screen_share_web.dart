import 'dart:async';
import 'dart:js_interop';

import 'package:dart_webrtc/dart_webrtc.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:web/web.dart' as web;

import '../core/api_error.dart';

@JS('haloCreateScreenCapture')
external _Capture _createCapture(JSFunction onStopped);

extension type _Capture(JSObject _) implements JSObject {
  external JSPromise<web.MediaStream> get ready;
  external JSPromise<JSAny?> stop();
}

class ShellScreenShare {
  _Capture? _capture;
  LocalParticipant? _participant;
  String? _trackSid;
  int _generation = 0;

  Future<void> start(
    LocalParticipant participant,
    void Function() onStopped,
  ) async {
    final generation = ++_generation;
    final capture = _createCapture(
      (() {
        if (generation == _generation) onStopped();
      }).toJS,
    );
    _capture = capture;
    bool current() => generation == _generation;
    try {
      final stream = MediaStreamWeb(await capture.ready.toDart, 'halo-screen');
      if (!current()) throw const ApiError('屏幕共享已取消');
      // This stream comes from the shell's Android projection. LiveKit's
      // mobile Web helper rejects getDisplayMedia, so publish the track directly.
      // ignore: invalid_use_of_internal_member
      final track = LocalVideoTrack(
        TrackSource.screenShareVideo,
        stream,
        stream.getVideoTracks().single,
        const ScreenShareCaptureOptions(),
      );
      final publication = await participant.publishVideoTrack(track);
      if (!current()) {
        await participant.removePublishedTrack(publication.sid);
        throw const ApiError('屏幕共享已取消');
      }
      _participant = participant;
      _trackSid = publication.sid;
    } catch (_) {
      if (current()) await stop();
      throw const ApiError('屏幕共享未启动，请检查授权后重试');
    }
  }

  Future<void> stop() async {
    ++_generation;
    final capture = _capture;
    final participant = _participant;
    final trackSid = _trackSid;
    _capture = null;
    _participant = null;
    _trackSid = null;
    try {
      await capture?.stop().toDart;
    } finally {
      if (trackSid != null) await participant?.removePublishedTrack(trackSid);
    }
  }
}
