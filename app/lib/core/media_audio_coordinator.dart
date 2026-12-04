// LiveKit is pinned to 2.12.0. Its public session-ownership APIs are marked
// experimental; using them is required because this version disables the
// flutter_webrtc audio manager at registration. Keep covered by the handoff
// tests and re-audit their semantics before upgrading the SDK.
// ignore_for_file: experimental_member_use

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:livekit_client/livekit_client.dart' as lk;

import 'api_error.dart';
import '../notifications/shell_push_channel.dart';

/// Serializes the process-wide audio session shared by live viewing and calls.
///
/// LiveKit 2.12 disables flutter_webrtc's native audio management at plugin
/// registration. Receive-only WebRTC must therefore use LiveKit's session
/// manager too, even though it does not connect to a LiveKit room.
class MediaAudioCoordinator {
  factory MediaAudioCoordinator({
    Future<void> Function()? startPlayback,
    Future<void> Function()? stopPlayback,
    Future<void> Function(bool useLiveKit)? prepareCall,
    Duration transitionTimeout = const Duration(seconds: 10),
  }) {
    final native = _LiveKitPlaybackAudio();
    return MediaAudioCoordinator._(
      startPlayback ?? native.start,
      stopPlayback ?? native.stop,
      prepareCall ?? native.prepareCall,
      transitionTimeout,
    );
  }

  MediaAudioCoordinator._(
    this._startPlayback,
    this._stopPlayback,
    this._prepareCall,
    this.transitionTimeout,
  );

  static final instance = MediaAudioCoordinator();
  final Future<void> Function() _startPlayback, _stopPlayback;
  final Future<void> Function(bool useLiveKit) _prepareCall;
  final Duration transitionTimeout;
  final _players = <Object, Future<void> Function()>{};
  Future<void> _queue = Future<void>.value();
  MediaAudioLease? _owner, _callReservation;

  void registerPlayback(Object owner, Future<void> Function() suspend) {
    _players[owner] = suspend;
  }

  void unregisterPlayback(Object owner) => _players.remove(owner);

  Future<T> _serialized<T>(Future<T> Function() action) {
    final result = _queue.then((_) => action());
    // A caller's timeout must NOT unlock this queue: a late native response
    // could otherwise apply playback settings after a new call took over.
    _queue = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<MediaAudioLease?> acquirePlayback({
    required bool Function() isCurrent,
  }) {
    final lease = MediaAudioLease._(this, false);
    final work = _serialized<MediaAudioLease?>(() async {
      if (lease._released || _callReservation != null || !isCurrent()) {
        return null;
      }
      await _recoverReleasedPlayback();
      if (lease._released || _callReservation != null || !isCurrent()) {
        return null;
      }
      // Never silently steal audio from another player or a call.
      if (_owner != null) return null;
      _owner = lease;
      try {
        await _startPlayback();
      } catch (_) {
        lease._released = true;
        await _releaseOwned(lease);
        throw const ApiError('音频服务暂时不可用，请稍后重试');
      }
      if (lease._released || _callReservation != null || !isCurrent()) {
        lease._released = true;
        await _releaseOwned(lease);
        return null;
      }
      return lease;
    });
    return work.timeout(
      transitionTimeout,
      onTimeout: () {
        // The queued operation still owns its native work, and releases it
        // when that work finishes. No late, unclaimed lease can escape.
        lease._released = true;
        throw const ApiError('音频服务响应超时，请稍后重试');
      },
    );
  }

  /// WebRTC applies its call route when the remote track starts and drops
  /// playback back to the earpiece. Say the speaker preference again while
  /// this live lease still owns the session. A reserved call or 连麦 already
  /// owns the handoff, so a late reminder must not retune that session.
  Future<void> retainPlaybackRoute() {
    return _serialized(() async {
      final owner = _owner;
      if (_callReservation != null ||
          owner == null ||
          owner._call ||
          owner._released) {
        return;
      }
      try {
        await _startPlayback();
      } catch (_) {
        // A failed reminder must not drop a stream that is already playing.
      }
    });
  }

  Future<MediaAudioLease> acquireCall({
    required bool useLiveKit,
    bool Function()? isCurrent,
  }) {
    if (_callReservation != null) {
      return Future.error(const ApiError('另一场通话正在使用音频，请稍后重试'));
    }
    final lease = MediaAudioLease._(this, true);
    // Reserve synchronously, before awaiting pause, so a pending live start
    // cannot acquire audio between the pause and the call's native connect.
    _callReservation = lease;
    final players = List<Future<void> Function()>.of(_players.values);
    final work = () async {
      // Do not hold the native queue while awaiting players: pause itself
      // releases a playback lease through that same queue.
      await Future.wait(players.map((pause) => Future<void>.sync(pause)));
      return _serialized<MediaAudioLease>(() async {
        if (lease._released || isCurrent?.call() == false) {
          throw const ApiError('通话已取消');
        }
        await _recoverReleasedPlayback();
        if (lease._released || isCurrent?.call() == false) {
          throw const ApiError('通话已取消');
        }
        if (_owner != null) {
          throw const ApiError('直播音频尚未释放，请稍后重试');
        }
        _owner = lease;
        await _prepareCall(useLiveKit);
        if (lease._released || isCurrent?.call() == false) {
          throw const ApiError('通话已取消');
        }
        return lease;
      });
    }();
    return work
        .timeout(
          transitionTimeout,
          onTimeout: () {
            lease._released = true;
            throw const ApiError('音频服务响应超时，请稍后重试');
          },
        )
        .catchError((Object error, StackTrace stack) {
          // Queue cleanup without waiting for a potentially late native call.
          // The reservation is removed only when this queue has drained.
          unawaited(lease.release().catchError((Object _) {}));
          Error.throwWithStackTrace(error, stack);
        });
  }

  Future<void> _releaseOwned(MediaAudioLease lease) async {
    if (!identical(_owner, lease)) return;
    if (!lease._call) {
      // Keep ownership if native cleanup fails; a call must not assume that
      // playback relinquished the shared audio session in that case.
      await _stopPlayback();
    }
    if (identical(_owner, lease)) _owner = null;
  }

  Future<void> _recoverReleasedPlayback() async {
    final owner = _owner;
    // A failed stop retains the lease for safety, but must not poison this
    // process forever. The next explicit acquisition may retry that stop once.
    // Never reclaim an active player or call, and never advance past a failure.
    if (owner != null && !owner._call && owner._released) {
      await _releaseOwned(owner);
    }
  }

  Future<void> _release(MediaAudioLease lease) {
    lease._released = true;
    return _serialized(() async {
      await _releaseOwned(lease);
      if (identical(_callReservation, lease)) _callReservation = null;
    });
  }
}

class MediaAudioLease {
  MediaAudioLease._(this._coordinator, this._call);
  final MediaAudioCoordinator _coordinator;
  final bool _call;
  bool _released = false;
  Future<void>? _releaseFuture;

  /// Idempotent. A stale lease can never deactivate a newer owner's audio.
  Future<void> release() {
    final existing = _releaseFuture;
    if (existing != null) return existing;
    final release = _coordinator._release(this);
    _releaseFuture = release;
    unawaited(
      release.then<void>(
        (_) {},
        onError: (Object _, StackTrace _) {
          // Only successful disposal is permanently idempotent. A transient
          // platform failure remains retryable without relinquishing ownership.
          if (identical(_releaseFuture, release)) _releaseFuture = null;
        },
      ),
    );
    return release;
  }
}

const _liveSpeakerChannel = MethodChannel('linkx/media');

/// Media mode alone does not move Android off the voice route. Routing has to
/// stay on, with a headset ahead of the loudspeaker, or WebRTC keeps the
/// earpiece and the call volume.
final lk.AudioSessionOptions _androidLivePlayback =
    lk.AudioSessionOptions.mediaPlayback().copyWith(
      android: lk.ValueOrAbsent.value(
        lk.AndroidAudioSessionConfiguration.media.copyWith(
          contentType: const lk.ValueOrAbsent.value(
            lk.AndroidAudioAttributesContentType.movie,
          ),
          forceAudioRouting: const lk.ValueOrAbsent.value(true),
        ),
      ),
    );

Future<void> _setLiveSpeakerLock(bool locked) async {
  if (kIsWeb) {
    try {
      await shellPushChannel()?.invokeMethod<void>('liveSpeaker', locked);
    } catch (_) {}
    return;
  }
  if (!Platform.isIOS && !Platform.isAndroid) return;
  try {
    await _liveSpeakerChannel.invokeMethod<void>('liveSpeaker', {
      'locked': locked,
    });
  } catch (_) {
    // The watch session still has the LiveKit speaker preference.
  }
}

class _LiveKitPlaybackAudio {
  lk.AudioSessionOptions? _callOptions;
  lk.AudioSessionManagementMode? _callManagementMode;

  Future<void> start() async {
    if (kIsWeb) return _setLiveSpeakerLock(true);
    final manager = lk.AudioManager.instance;
    if (manager.managementMode ==
        lk.AudioSessionManagementMode.externalCallSystem) {
      // Do not override a CallKit/Telecom-owned session or activate its engine.
      throw const ApiError('通话正在使用音频，请结束通话后重试');
    }
    _callOptions ??= manager.options;
    _callManagementMode ??= manager.managementMode;
    if (Platform.isIOS) {
      // playAndRecord is the phone-call volume and the receiver. LiveKit's
      // unforced speaker preference also calls overrideOutputAudioPort(.none),
      // which keeps that receiver. Watch uses the native playback session,
      // the same media volume as a video. Manual mode stops LiveKit from
      // putting the call category back when the engine starts.
      if (manager.managementMode != lk.AudioSessionManagementMode.manual) {
        await manager.setAudioSessionManagementMode(
          lk.AudioSessionManagementMode.manual,
        );
      }
      await _setLiveSpeakerLock(true);
      return;
    }
    if (Platform.isAndroid) {
      // Prefer the loudspeaker before the session is applied, without forcing
      // it over a headset. The native lock repeats that after WebRTC starts
      // playout and puts the route back on the earpiece.
      await manager.setSpeakerOutputPreferred(true);
      await manager.setAudioSessionOptions(_androidLivePlayback);
      await _setLiveSpeakerLock(true);
      return;
    }
    await manager.setAudioSessionOptions(
      const lk.AudioSessionOptions.mediaPlayback(),
    );
    await manager.setSpeakerOutputPreferred(true);
  }

  Future<void> stop() async {
    if (kIsWeb) return _setLiveSpeakerLock(false);
    // Release the watch lock before deactivating. Do not select the receiver.
    // 连麦 and the next playback set their own route.
    await _setLiveSpeakerLock(false);
    await lk.AudioManager.instance.deactivateAudioSession();
  }

  Future<void> prepareCall(bool useLiveKit) async {
    // TRTC and the existing native CallKit coordinator retain full control of
    // their own session. Drop the watch lock before they configure it.
    await _setLiveSpeakerLock(false);
    if (!useLiveKit || _callOptions == null) return;
    final manager = lk.AudioManager.instance;
    try {
      // A following call chooses its own earpiece or speaker. Do not leave
      // the live-playback preference stuck on.
      await manager.setSpeakerOutputPreferred(false);
    } catch (_) {}
    await manager.setAudioSessionOptions(_callOptions!);
    await manager.setAudioSessionManagementMode(_callManagementMode!);
    _callOptions = null;
    _callManagementMode = null;
    // LiveKit Room.connect now resumes its original automatic/manual policy.
  }
}
