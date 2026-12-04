import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/live/live_controller.dart';

import 'support/fakes.dart';

class FakePlayback implements LivePlayback, LivePlaybackSourceUpdates {
  final urls = <String>[];
  final sourceUpdates = <String>[];
  final resumedSources = <String>[];
  String source = '';
  int pauses = 0, closes = 0, resumes = 0;
  Completer<void>? pending;
  Completer<void>? pendingResume;
  final commands = <String>[];
  bool failPause = false, failResume = false;
  bool Function(String url)? fail;
  @override
  Future<void> open(String url) async {
    urls.add(url);
    source = url;
    await pending?.future;
    if (fail?.call(url) == true) throw StateError('media unavailable');
  }

  @override
  Future<void> pause() async {
    pauses++;
    if (failPause) throw StateError('native pause failed');
    commands.add('pause');
  }

  @override
  Future<void> resume() async {
    resumes++;
    resumedSources.add(source);
    await pendingResume?.future;
    if (failResume) throw StateError('native play failed');
    commands.add('play');
  }

  @override
  Future<void> close() async {
    closes++;
  }

  @override
  void updateSource(String url) {
    source = url;
    sourceUpdates.add(url);
  }
}

void main() {
  Future<(LiveController, FakePlayback, ApiFixture)> setup(
    Handler handler,
  ) async {
    final fixture = ApiFixture(handler);
    await fixture.vault.save(session());
    final player = FakePlayback();
    final controller = LiveController(
      api: fixture.api,
      streamId: 'stream',
      playback: player,
    );
    addTearDown(controller.dispose);
    return (controller, player, fixture);
  }

  test('signed URL refresh does not remount healthy video', () async {
    var tick = 0;
    final (live, player, _) = await setup(
      (request) => request.path.endsWith('/status')
          ? ok({
              'status': 'live',
              'playback_url': 'webrtc://live.example.test/stream?sig=${++tick}',
            })
          : ok({'messages': []}),
    );
    for (var i = 0; i < 6; i++) {
      await live.refresh();
    }
    expect(player.urls.length, 1);
    expect(player.pauses, 0);
    await live.refresh(retryPlayback: true);
    expect(player.urls.length, 2);
    expect(player.urls.last, contains('sig=7'));
  });
  test('a screen presenter change reopens the same playback url', () async {
    var presenter = '';
    final (live, player, _) = await setup(
      (request) => request.path.endsWith('/status')
          ? ok({
              'status': 'live',
              'playback_url': 'webrtc://live.example.test/a',
              'screen_presenter_id': presenter,
            })
          : ok([]),
    );
    await live.refresh();
    expect(player.urls, hasLength(1));
    await live.refresh();
    expect(player.urls, hasLength(1));
    presenter = 'host';
    await live.refresh();
    expect(player.urls, hasLength(2));
    presenter = '';
    await live.refresh();
    expect(player.urls, hasLength(3));
  });
  test('status failure never pauses or destroys current media', () async {
    var fail = false;
    final (live, player, _) = await setup(
      (request) => request.path.endsWith('/status')
          ? fail
                ? reply({}, status: 502)
                : ok({
                    'status': 'live',
                    'playback_url': 'webrtc://live.example.test/a',
                  })
          : ok([]),
    );
    await live.refresh();
    fail = true;
    await live.refresh();
    expect(player.urls.length, 1);
    expect(player.pauses, 0);
    expect(player.closes, 0);
    expect(live.error, isNotEmpty);
  });
  test(
    'uses only signed WebRTC and never falls back to supplied HLS or FLV',
    () async {
      var signature = 0;
      final (live, player, _) = await setup(
        (request) => request.path.endsWith('/status')
            ? ok({
                'status': 'live',
                'playback_url':
                    'webrtc://live.example.test/a?sig=${++signature}',
                'playback_hls_url':
                    'https://live.example.test/a.m3u8?sig=$signature',
                'playback_flv_url':
                    'https://live.example.test/a.flv?sig=$signature',
              })
            : ok([]),
      );
      player.fail = (_) => true;
      await live.refresh();
      expect(player.urls, ['webrtc://live.example.test/a?sig=1']);
      expect(live.playbackError, isNotEmpty);
      await live.refresh();
      await live.refresh();
      expect(player.urls, hasLength(1));
      await live.refresh(retryPlayback: true);
      expect(player.urls, hasLength(2));
      expect(player.urls.last, 'webrtc://live.example.test/a?sig=4');
    },
  );
  test('failed fast live is retried only by explicit user request', () async {
    final (live, player, _) = await setup(
      (request) => request.path.endsWith('/status')
          ? ok({
              'status': 'live',
              'playback_url': 'webrtc://live.example.test/a',
              'playback_flv_url': 'https://live.example.test/a.flv',
            })
          : ok([]),
    );
    player.fail = (_) => true;
    await live.refresh();
    await live.refresh();
    await live.refresh();
    expect(player.urls, ['webrtc://live.example.test/a']);
    expect(live.playbackError, isNotEmpty);
    await live.refresh(retryPlayback: true);
    expect(player.urls, hasLength(2));
  });
  test(
    'runtime media error remains visible without a hidden format fallback',
    () async {
      final (live, player, _) = await setup(
        (request) => request.path.endsWith('/status')
            ? ok({
                'status': 'live',
                'playback_url': 'webrtc://live.example.test/a?token=one',
                'playback_flv_url': 'https://live.example.test/a.flv?token=two',
              })
            : ok([]),
      );
      await live.refresh();
      live.failedPlayback('real media error');
      await Future<void>.delayed(Duration.zero);
      expect(player.urls.single, 'webrtc://live.example.test/a?token=one');
      expect(live.playbackError, isNotEmpty);
      expect(player.commands.last, 'pause');
      await live.refresh();
      expect(player.urls, hasLength(1));
    },
  );
  test('ending pauses playback and cannot send new chat', () async {
    final (live, player, fixture) = await setup((_) => ok({'status': 'ended'}));
    await live.refresh();
    expect(await live.send('do not send'), isFalse);
    expect(player.pauses, 1);
    expect(fixture.adapter.requests.length, 1);
  });
  test('late media open after dispose is closed', () async {
    final fixture = ApiFixture(
      (_) => ok({
        'status': 'live',
        'playback_url': 'webrtc://live.example.test/a',
      }),
    );
    await fixture.vault.save(session());
    final player = FakePlayback()..pending = Completer<void>();
    final live = LiveController(
      api: fixture.api,
      streamId: 'id',
      playback: player,
    );
    final work = live.refresh();
    while (player.urls.isEmpty) {
      await Future<void>.delayed(Duration.zero);
    }
    live.dispose();
    player.pending!.complete();
    await work;
    expect(player.closes, greaterThanOrEqualTo(1));
  });
  test(
    'chat deduplicates by ID and does not affect player on failure',
    () async {
      var fail = false;
      final (live, player, _) = await setup(
        (_) => fail
            ? reply({}, status: 502)
            : ok({
                'messages': [
                  {'id': 1, 'content': 'old'},
                  {'id': 1, 'content': 'new'},
                  {'id': 2, 'content': 'two'},
                ],
              }),
      );
      await live.refreshChat();
      await live.refreshChat();
      expect(live.chat.length, 2);
      expect(live.chat.first['content'], 'new');
      fail = true;
      await live.refreshChat();
      expect(live.chat.length, 2);
      expect(live.chatError, isNotEmpty);
      expect(player.closes, 0);
    },
  );
  test('rejects unsafe playback URLs', () {
    for (final url in [
      'http://example.test/a',
      'https://example.test/a',
      'https://user:secret@example.test/a',
      'webrtc://user:secret@example.test/a',
      'webrtc:///a',
      'webrtc://example.test/a b',
      'webrtc://example.test/a\n',
      'javascript:alert(1)',
      '',
    ]) {
      expect(playbackIdentity(url), '');
    }
    expect(
      playbackIdentity('webrtc://example.test/a?signature=1'),
      playbackIdentity('webrtc://example.test/a?signature=2'),
    );
    expect(
      playbackIdentity('webrtc://example.test/a'),
      isNot(playbackIdentity('webrtc://example.test/b')),
    );
  });

  test('no HLS-only snapshot can be presented as fast live', () async {
    final (live, player, _) = await setup(
      (request) => request.path.endsWith('/status')
          ? ok({
              'status': 'live',
              'playback_hls_url': 'https://live.example.test/a.m3u8',
              'playback_flv_url': 'https://live.example.test/a.flv',
            })
          : ok([]),
    );
    await live.refresh();
    expect(player.urls, isEmpty);
    expect(live.playbackError, '此直播暂未提供快直播地址，请稍后重试');
    expect(player.resumes, 0);
  });

  test('WebRTC candidates retain the exact server signature', () {
    const url =
        'webrtc://live.example.test/live/a?txSecret=ab%2Bcd&txTime=ABC123';
    expect(
      livePlaybackCandidates({
        'playback_url': url,
        'playback_hls_url': 'https://live.example.test/live/a.m3u8',
      }),
      [url],
    );
    expect(
      livePlaybackCandidates({'playback_url': 'https://live.example.test/a'}),
      isEmpty,
    );
  });

  for (final blocker in ['background', 'covered', 'call', 'paused']) {
    test(
      'initial request cannot create a media session while $blocker',
      () async {
        var signature = 0;
        final (live, player, _) = await setup(
          (request) => request.path.endsWith('/status')
              ? ok({
                  'status': 'live',
                  'playback_url':
                      'webrtc://live.example.test/a?sig=${++signature}',
                })
              : ok([]),
        );
        switch (blocker) {
          case 'background':
            await live.foreground(false);
          case 'covered':
            await live.visible(false);
          case 'call':
            await live.interrupted(true);
          case 'paused':
            await live.setPlaybackRequested(false);
        }
        await live.refresh();
        await live.refresh(retryPlayback: true);
        expect(player.urls, isEmpty);
        expect(player.resumes, 0);
        switch (blocker) {
          case 'background':
            await live.foreground(true);
          case 'covered':
            await live.visible(true);
          case 'call':
            await live.interrupted(false);
          case 'paused':
            await live.setPlaybackRequested(true);
        }
        for (var i = 0; i < 10; i++) {
          await Future<void>.delayed(Duration.zero);
        }
        expect(player.urls, hasLength(1));
        expect(player.resumes, 1);
        expect(live.playbackError, isEmpty);
      },
    );
  }

  test(
    'an in-flight status response cannot open media after page is covered',
    () async {
      final response = Completer<ResponseBody>();
      final (live, player, _) = await setup(
        (request) =>
            request.path.endsWith('/status') ? response.future : ok([]),
      );
      final loading = live.refresh();
      await live.visible(false);
      response.complete(
        ok({'status': 'live', 'playback_url': 'webrtc://live.example.test/a'}),
      );
      await loading;
      expect(live.live, isTrue);
      expect(player.urls, isEmpty);
      expect(player.resumes, 0);
    },
  );

  test(
    'native failure during open is not erased by late open completion',
    () async {
      final (live, player, _) = await setup(
        (request) => request.path.endsWith('/status')
            ? ok({
                'status': 'live',
                'playback_url': 'webrtc://live.example.test/a',
              })
            : ok([]),
      );
      player.pending = Completer<void>();
      final loading = live.refresh();
      while (player.urls.isEmpty) {
        await Future<void>.delayed(Duration.zero);
      }
      live.failedPlayback('快直播授权不可用，请联系管理员');
      player.pending!.complete();
      await loading;
      expect(live.playbackError, '快直播授权不可用，请联系管理员');
      expect(player.resumes, 0);
      await live.refresh();
      expect(player.urls, hasLength(1));
      await live.refresh(retryPlayback: true);
      expect(player.urls, hasLength(2));
      expect(live.playbackError, isEmpty);
    },
  );

  test('playback errors never expose signed URLs or native English', () async {
    final (live, player, _) = await setup(
      (request) => request.path.endsWith('/status')
          ? ok({
              'status': 'live',
              'playback_url': 'webrtc://live.example.test/a',
            })
          : ok([]),
    );
    await live.refresh();
    live.failedPlayback(
      '连接失败 webrtc://live.example.test/a?txSecret=private&txTime=123',
    );
    expect(live.playbackError, '快直播连接暂时中断，请点击重试');
    expect(live.playbackError, isNot(contains('private')));
    live.failedPlayback('SDK Network Error 123');
    expect(live.playbackError, isNot(contains('SDK')));
    expect(player.urls, hasLength(1));
  });

  test('explicit retry during an in-flight refresh is not lost', () async {
    var tick = 0;
    final (live, player, _) = await setup(
      (request) => request.path.endsWith('/status')
          ? ok({
              'status': 'live',
              'playback_url': 'webrtc://live.example.test/a?sig=${++tick}',
            })
          : ok([]),
    );
    player.pending = Completer<void>();
    player.fail = (_) => true;
    final loading = live.refresh();
    while (player.urls.isEmpty) {
      await Future<void>.delayed(Duration.zero);
    }
    await live.refresh(retryPlayback: true);
    player.pending!.complete();
    await loading;
    for (var i = 0; i < 10; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(player.urls, hasLength(2));
    expect(player.urls.last, 'webrtc://live.example.test/a?sig=2');
  });

  test(
    'source change while manually paused is prepared only on user resume',
    () async {
      var source = 'a';
      final (live, player, _) = await setup(
        (request) => request.path.endsWith('/status')
            ? ok({
                'status': 'live',
                'playback_url': 'webrtc://live.example.test/$source',
              })
            : ok([]),
      );
      await live.refresh();
      await live.setPlaybackRequested(false);
      source = 'b';
      await live.refresh();
      expect(player.urls, ['webrtc://live.example.test/a']);
      await live.setPlaybackRequested(true);
      expect(player.urls, [
        'webrtc://live.example.test/a',
        'webrtc://live.example.test/b',
      ]);
    },
  );

  test(
    'source identity changes do not reuse a failure from an older stream',
    () async {
      var source = 'a';
      final (live, player, _) = await setup(
        (request) => request.path.endsWith('/status')
            ? ok({
                'status': 'live',
                'playback_url': 'webrtc://live.example.test/$source',
              })
            : ok([]),
      );
      player.fail = (url) => url.endsWith('/a');
      await live.refresh();
      source = 'b';
      await live.refresh();
      player.fail = null;
      source = 'a';
      await live.refresh();
      expect(player.urls, [
        'webrtc://live.example.test/a',
        'webrtc://live.example.test/b',
        'webrtc://live.example.test/a',
      ]);
      expect(live.playbackError, isEmpty);
    },
  );

  test('signature refresh updates the next connection without remounting', () async {
    var signature = 0;
    final (live, player, _) = await setup(
      (request) => request.path.endsWith('/status')
          ? ok({
              'status': 'live',
              'playback_url':
                  'webrtc://live.example.test/a?txSecret=signature${++signature}',
            })
          : ok([]),
    );
    await live.refresh();
    await live.refresh();
    expect(player.urls, hasLength(1));
    expect(player.sourceUpdates.last, contains('signature2'));
    await live.foreground(false);
    await live.foreground(true);
    expect(player.urls, hasLength(1));
    expect(player.resumedSources.last, contains('signature3'));
  });

  test(
    'failed status refresh on return cannot resume with an old signature',
    () async {
      var fail = false;
      final (live, player, _) = await setup(
        (request) => request.path.endsWith('/status')
            ? fail
                  ? reply({}, status: 502)
                  : ok({
                      'status': 'live',
                      'playback_url':
                          'webrtc://live.example.test/a?txSecret=old',
                    })
            : ok([]),
      );
      await live.refresh();
      expect(player.resumes, 1);
      await live.visible(false);
      fail = true;
      await live.visible(true);
      expect(player.resumes, 1);
      expect(player.commands.last, 'pause');
      expect(live.error, isNotEmpty);
      fail = false;
      await live.refresh();
      expect(player.resumes, 2);
    },
  );

  test(
    'status requested before interruption cannot authorize resume',
    () async {
      final held = Completer<ResponseBody>();
      var tick = 0;
      final (live, player, _) = await setup((request) {
        if (!request.path.endsWith('/status')) return ok([]);
        ++tick;
        if (tick == 2) return held.future;
        return ok({
          'status': 'live',
          'playback_url':
              'webrtc://live.example.test/a?txSecret=signature$tick',
        });
      });
      await live.refresh();
      final pending = live.refresh();
      while (tick < 2) {
        await Future<void>.delayed(Duration.zero);
      }
      await live.interrupted(true);
      await live.interrupted(false);
      expect(player.resumes, 1);
      held.complete(
        ok({
          'status': 'live',
          'playback_url':
              'webrtc://live.example.test/a?txSecret=staleSignature',
        }),
      );
      await pending;
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(player.resumedSources, [
        'webrtc://live.example.test/a?txSecret=signature1',
        'webrtc://live.example.test/a?txSecret=signature3',
      ]);
      expect(player.urls, hasLength(1));
    },
  );

  test(
    'manual pause survives background, covered route and call recovery',
    () async {
      final (live, player, _) = await setup(
        (request) => request.path.endsWith('/status')
            ? ok({
                'status': 'live',
                'playback_url': 'webrtc://live.example.test/a',
              })
            : ok([]),
      );
      await live.refresh();
      expect(player.resumes, 1);
      await live.setPlaybackRequested(false);
      await live.foreground(false);
      await live.foreground(true);
      await live.visible(false);
      await live.visible(true);
      await live.interrupted(true);
      await live.interrupted(false);
      await Future<void>.delayed(Duration.zero);
      expect(live.wantsPlayback, isFalse);
      expect(player.resumes, 1);
      await live.setPlaybackRequested(true);
      expect(player.resumes, 2);
    },
  );

  test(
    'playing stream resumes only after all interruption reasons are gone',
    () async {
      final (live, player, _) = await setup(
        (request) => request.path.endsWith('/status')
            ? ok({
                'status': 'live',
                'playback_url': 'webrtc://live.example.test/a',
              })
            : ok([]),
      );
      await live.refresh();
      final initial = player.resumes;
      await live.interrupted(true);
      await live.visible(false);
      await live.foreground(false);
      await live.interrupted(false);
      await live.foreground(true);
      expect(player.resumes, initial);
      expect(live.playbackAllowed, isFalse);
      await live.visible(true);
      expect(live.playbackAllowed, isTrue);
      expect(player.resumes, greaterThan(initial));
      expect(player.urls, hasLength(1));
    },
  );

  test('late media initialization cannot play during a call', () async {
    final (live, player, _) = await setup(
      (request) => request.path.endsWith('/status')
          ? ok({
              'status': 'live',
              'playback_url': 'webrtc://live.example.test/a',
            })
          : ok([]),
    );
    player.pending = Completer<void>();
    final loading = live.refresh();
    while (player.urls.isEmpty) {
      await Future<void>.delayed(Duration.zero);
    }
    await live.interrupted(true);
    player.pending!.complete();
    await loading;
    expect(player.resumes, 0);
    await live.setPlaybackRequested(true);
    expect(player.resumes, 0);
    await live.interrupted(false);
    expect(player.resumes, 1);
  });

  test(
    'late native play completion is followed by the newer interruption pause',
    () async {
      final (live, player, _) = await setup(
        (request) => request.path.endsWith('/status')
            ? ok({
                'status': 'live',
                'playback_url': 'webrtc://live.example.test/a',
              })
            : ok([]),
      );
      player.pendingResume = Completer<void>();
      final loading = live.refresh();
      while (player.resumes == 0) {
        await Future<void>.delayed(Duration.zero);
      }
      await live.interrupted(true);
      player.pendingResume!.complete();
      await loading;
      expect(player.commands, ['play', 'pause']);
      expect(live.playbackAllowed, isFalse);
    },
  );

  test('native play and pause errors stay inside the playback state', () async {
    final (live, player, _) = await setup(
      (request) => request.path.endsWith('/status')
          ? ok({
              'status': 'live',
              'playback_url': 'webrtc://live.example.test/a',
            })
          : ok([]),
    );
    player.failResume = true;
    await live.refresh();
    expect(live.playbackError, isNotEmpty);
    expect(player.commands.last, 'pause');
    expect(player.resumes, 1);
    expect(player.pauses, 1);
    player.failPause = true;
    await live.foreground(false);
    expect(live.playbackError, isNotEmpty);
  });

  test('holding playback pauses without opening the stream again', () async {
    final (live, player, _) = await setup(
      (request) => request.path.endsWith('/status')
          ? ok({
              'status': 'live',
              'playback_url': 'webrtc://live.example.test/a',
            })
          : ok([]),
    );
    await live.refresh();
    expect(player.urls.length, 1);
    expect(live.wantsPlayback, isTrue);
    await live.setHoldPlayback(true);
    expect(live.holdingPlayback, isTrue);
    expect(live.wantsPlayback, isTrue);
    await live.refresh();
    expect(player.urls.length, 1);
    expect(player.pauses, greaterThan(0));
    await live.setHoldPlayback(false);
    expect(live.holdingPlayback, isFalse);
    expect(player.urls.length, 1);
  });
}
