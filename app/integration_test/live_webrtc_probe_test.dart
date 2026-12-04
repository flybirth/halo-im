// Opt-in, receive-only native/network probe. Does not read the account vault,
// log in, publish, capture media, send messages, or change backend state.
import 'dart:convert';
import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:integration_test/integration_test.dart';
import 'package:linkx_flutter/live/tencent_leb_signaling.dart';
import 'package:linkx_flutter/live/webrtc_live_playback.dart';
import 'package:linkx_flutter/core/media_audio_coordinator.dart';
import 'package:linkx_flutter/live/live_controller.dart';

import '../test/support/fakes.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('receive-only live playback, pause, resume and exit', (
    tester,
  ) async {
    final events = <Map<String, Object>>[];
    void emit(String event, [Map<String, Object> facts = const {}]) {
      final row = <String, Object>{'event': event, ...facts};
      events.add(row);
      binding.reportData = {
        'schema': 1,
        'real_native_webrtc': true,
        'receive_only': true,
        'business_status_fixture': true,
        'events': events,
      };
      // Only fixed labels and numeric stats, never URL, SDP, peer address,
      // server text, signature or exception.toString().
      debugPrint('LINKX_LIVE_PROBE ${jsonEncode(row)}');
    }

    expect(Platform.isAndroid, isTrue);
    expect(const bool.fromEnvironment('LINKX_LIVE_PROBE'), isTrue);
    expect(const String.fromEnvironment('LINKX_ENVIRONMENT'), 'test');
    expect(
      const String.fromEnvironment('LINKX_TEST_ORIGIN'),
      'https://test.linkx.buzz',
    );
    const source = String.fromEnvironment('LINKX_LIVE_PROBE_URL');
    final uri = Uri.tryParse(source);
    // This probe is restricted to the test stream explicitly supplied by the
    // user, not a hidden diagnostic entry point in the distributable app.
    expect(uri?.scheme, 'webrtc');
    expect(uri?.host, 'zbbf.iesdtpd.cn');
    expect(uri?.path, '/live/1490141561_test');
    final dio = Dio();
    final signaling = TencentLebSignaling(dio: dio);
    dio.interceptors.add(
      InterceptorsWrapper(
        onResponse: (response, handler) {
          final kind = response.requestOptions.path.endsWith('/signal_query')
              ? 'scheduler'
              : response.requestOptions.path.endsWith('/pullstream')
              ? 'pull'
              : 'stop';
          final facts = <String, Object>{'status': response.statusCode ?? 0};
          try {
            final data = jsonDecode(response.data as String);
            if (data is Map && data['errcode'] is num) {
              facts['service_code'] = data['errcode'] as num;
              if (data['errcode'] != 0) {
                final message = '${data['errmsg'] ?? ''}'.toLowerCase();
                // Fixed diagnostic categories only, never the server text.
                for (final category in const [
                  'timeout',
                  'auth',
                  'limit',
                  'sdp',
                  'session',
                  'invalid',
                  'busy',
                  'not found',
                  'expired',
                  'stream',
                ]) {
                  if (message.contains(category)) {
                    facts['service_${category.replaceAll(' ', '_')}'] = true;
                  }
                }
              }
            }
            if (kind == 'pull' && data is Map && data['remotesdp'] is Map) {
              final sdp = '${data['remotesdp']['sdp'] ?? ''}';
              facts['has_video_section'] = sdp.contains('m=video ');
              facts['has_h264'] = sdp.toLowerCase().contains('h264/');
              facts['has_opus'] = sdp.toLowerCase().contains('opus/');
            }
          } catch (_) {
            /* Fixed metrics only. */
          }
          emit(kind, facts);
          handler.next(response);
        },
      ),
    );
    RTCPeerConnection? activePeer;
    var errors = 0, creates = 0;
    var interrupted = false, foreground = true;
    var backgroundTransitions = 0;
    var audioEnergy = 0.0;
    var statusReads = 0;
    final business = ApiFixture((request) {
      if (request.path.endsWith('/live/status')) {
        statusReads++;
        return ok({'status': 'live', 'playback_url': source});
      }
      if (request.path.endsWith('/live/chat')) return ok([]);
      throw StateError('Unexpected business request in receive-only probe');
    });
    // In-memory identity only: no real account, vault or backend request.
    business.vault.session = session(user: 'isolated-live-probe');
    final playback = WebRtcLivePlayback(
      signaling: signaling,
      beforePlay: () async {},
      peerFactory: (configuration) async {
        creates++;
        return activePeer = await createPeerConnection(configuration);
      },
    );
    final live = LiveController(
      api: business.api,
      streamId: 'isolated-live-probe',
      playback: playback,
    );
    playback.onError = (message) {
      errors++;
      emit('media_error', {'recoverable': playback.recoverableError});
      live.failedPlayback(message, recoverable: playback.recoverableError);
    };
    playback.canPlay = () => live.playbackAllowed && live.wantsPlayback;
    Future<void> stats(String stage) async {
      final reports = await activePeer!.getStats();
      emit('${stage}_summary', {
        'inbound_reports': reports.where((r) => r.type == 'inbound-rtp').length,
      });
      for (final report in reports.where((r) => r.type == 'inbound-rtp')) {
        final values = <String, Object>{};
        for (final key in [
          'bytesReceived',
          'packetsReceived',
          'packetsLost',
          'framesDecoded',
          'framesDropped',
          'jitter',
          'totalAudioEnergy',
          'totalSamplesReceived',
          'concealedSamples',
          'silentConcealedSamples',
          'audioLevel',
          'jitterBufferDelay',
          'jitterBufferEmittedCount',
          'freezeCount',
          'totalFreezesDuration',
          'totalDecodeTime',
        ]) {
          if (report.values[key] is num) {
            values[key] = report.values[key] as num;
          }
        }
        final energy = report.values['totalAudioEnergy'];
        if (energy is num && energy > audioEnergy) {
          audioEnergy = energy.toDouble();
        }
        emit(stage, values);
      }
    }

    Future<void> waitFor(bool Function() done, Duration timeout) async {
      final clock = Stopwatch()..start();
      var nextSample = 3;
      while (!done() && clock.elapsed < timeout) {
        await tester.pump(const Duration(milliseconds: 100));
        if (activePeer != null &&
            errors == 0 &&
            clock.elapsed.inSeconds >= nextSample) {
          nextSample += 3;
          emit('connection_sample', {'connected': playback.playing});
          try {
            await stats('waiting_stats').timeout(const Duration(seconds: 1));
          } catch (_) {
            emit('stats_unavailable');
          }
        }
      }
    }

    try {
      await tester.pumpWidget(
        MaterialApp(
          home: _ProbeLifecycle(
            onState: (state) {
              foreground = state == AppLifecycleState.resumed;
              if (state == AppLifecycleState.paused) backgroundTransitions++;
              emit('lifecycle', {'foreground': foreground});
              unawaited(live.foreground(foreground));
            },
            child: Scaffold(
              backgroundColor: Colors.black,
              body: ListenableBuilder(
                listenable: playback,
                builder: (_, _) => Stack(
                  children: [
                    Positioned.fill(child: playback.buildView()),
                    if (playback.buffering)
                      const Center(child: CircularProgressIndicator()),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      final startup = Stopwatch()..start();
      await live.refresh();
      await waitFor(
        () => playback.hasVideo || errors > 0,
        const Duration(seconds: 25),
      );
      emit('first_attempt', {
        'first_frame': playback.hasVideo,
        'connected': playback.playing,
        'elapsed_ms': startup.elapsedMilliseconds,
        'errors': errors,
      });
      expect(
        errors,
        0,
        reason: 'Real media setup failed; see sanitized service code.',
      );
      expect(
        playback.hasVideo,
        isTrue,
        reason: 'No real video frame received.',
      );
      await tester.pump(const Duration(seconds: 2));
      await stats('initial_stats');
      emit('sustained_playback_begin');
      for (var sample = 0; sample < 4; sample++) {
        await tester.pump(const Duration(seconds: 5));
        if (foreground && !interrupted && errors == 0) {
          await stats('sustained_stats');
        }
      }
      emit('sustained_playback_end', {
        'errors': errors,
        'received_non_silent_audio': audioEnergy > 0,
      });
      expect(errors, 0);
      // External adb lifecycle exercise can overlap the end of this sampling
      // window. Wait for foreground restoration before testing user controls;
      // the production controller intentionally rejects play while backgrounded.
      await waitFor(
        () => foreground && playback.hasVideo,
        const Duration(seconds: 30),
      );
      expect(foreground && playback.hasVideo, isTrue);
      emit('background_restoration', {
        'background_transitions': backgroundTransitions,
        'first_frame': playback.hasVideo,
      });
      await live.setPlaybackRequested(false);
      await tester.pump();
      emit('paused', {
        'playing': playback.playing,
        'has_video': playback.hasVideo,
      });
      expect(playback.playing, isFalse);
      expect(playback.hasVideo, isFalse);
      await live.setPlaybackRequested(true);
      await waitFor(
        () => playback.hasVideo || errors > 0,
        const Duration(seconds: 25),
      );
      emit('resumed', {
        'first_frame': playback.hasVideo,
        'peer_creates': creates,
        'errors': errors,
      });
      expect(errors, 0);
      expect(playback.hasVideo, isTrue);
      expect(creates, greaterThanOrEqualTo(2));
      await stats('resumed_stats');
      // Close the actual native peer to inject a transport failure. The
      // production controller must fetch fresh status and recover itself;
      // no direct resume/manual retry is invoked by this test.
      final beforeRecoveryPeers = creates;
      final beforeRecoveryStatus = statusReads;
      final beforeRecoveryErrors = errors;
      await activePeer!.close();
      await waitFor(
        () => creates > beforeRecoveryPeers && playback.hasVideo,
        const Duration(seconds: 35),
      );
      emit('automatic_transport_recovery', {
        'first_frame': playback.hasVideo,
        'new_peers': creates - beforeRecoveryPeers,
        'fresh_status_reads': statusReads - beforeRecoveryStatus,
        'reported_transport_failures': errors - beforeRecoveryErrors,
        'business_status_fixture': true,
      });
      expect(creates, greaterThan(beforeRecoveryPeers));
      expect(statusReads, greaterThan(beforeRecoveryStatus));
      expect(playback.hasVideo, isTrue);
      final expectedErrors = errors;
      // Exercise actual process-wide native audio handoff without initiating
      // a call or touching a real account/room; the call connection is simulated.
      interrupted = true;
      await live.interrupted(true);
      final callLease = await MediaAudioCoordinator.instance.acquireCall(
        useLiveKit: true,
      );
      try {
        expect(playback.playing, isFalse);
        expect(playback.hasVideo, isFalse);
        await tester.pump(const Duration(milliseconds: 500));
        emit('native_audio_handoff', {
          'live_stopped': !playback.playing,
          'simulated_call': true,
        });
      } finally {
        await callLease.release();
        interrupted = false;
        await live.interrupted(false);
      }
      await waitFor(
        () => playback.hasVideo || errors > expectedErrors,
        const Duration(seconds: 25),
      );
      expect(playback.hasVideo, isTrue);
      expect(errors, expectedErrors);
      emit('handoff_resume', {
        'first_frame': playback.hasVideo,
        'peer_creates': creates,
      });
      for (var cycle = 0; cycle < 3; cycle++) {
        await live.setPlaybackRequested(false);
        await live.setPlaybackRequested(true);
        await waitFor(
          () => playback.hasVideo || errors > expectedErrors,
          const Duration(seconds: 25),
        );
        expect(playback.hasVideo, isTrue);
        expect(errors, expectedErrors);
        await tester.pump(const Duration(seconds: 2));
        emit('pause_resume_cycle', {
          'cycle': cycle + 1,
          'peer_creates': creates,
        });
        await stats('cycle_stats');
      }
    } finally {
      // Unmount before disposing ChangeNotifier, same ownership as route exit.
      await tester.pumpWidget(const SizedBox.shrink());
      live.dispose();
      await playback.close();
      await tester.pump(const Duration(milliseconds: 300));
      emit('closed', {'playing': playback.playing, 'ready': playback.ready});
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}

class _ProbeLifecycle extends StatefulWidget {
  const _ProbeLifecycle({required this.onState, required this.child});
  final void Function(AppLifecycleState) onState;
  final Widget child;
  @override
  State<_ProbeLifecycle> createState() => _ProbeLifecycleState();
}

class _ProbeLifecycleState extends State<_ProbeLifecycle>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      widget.onState(state);
  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
