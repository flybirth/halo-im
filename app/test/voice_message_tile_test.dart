import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/theme.dart';
import 'package:linkx_flutter/ui/voice_message_tile.dart';

class FakeVoicePlayer extends VoicePlaybackBackend {
  @override
  bool playing = false;
  @override
  bool completed = false;
  @override
  bool buffering = false;
  @override
  Duration position = Duration.zero;
  @override
  Duration? duration = const Duration(seconds: 12);
  Completer<void>? loadGate;
  Completer<void>? pauseGate;
  bool failLoad = false;
  bool failPlay = false;
  int loads = 0, plays = 0, pauses = 0, rewinds = 0;
  bool closed = false;
  @override
  Object? failure;

  @override
  Future<void> load(String url) async {
    loads++;
    if (failLoad) throw StateError('private backend detail');
    await loadGate?.future;
  }

  @override
  Future<void> play() async {
    plays++;
    if (failPlay) throw StateError('private backend detail');
    playing = true;
    notifyListeners();
  }

  @override
  Future<void> pause() async {
    pauses++;
    await pauseGate?.future;
    playing = false;
    if (!closed) notifyListeners();
  }

  @override
  Future<void> rewind() async {
    rewinds++;
    completed = false;
    position = Duration.zero;
    notifyListeners();
  }

  @override
  Future<void> close() async {
    playing = false;
    closed = true;
    dispose();
  }

  void finish() {
    completed = true;
    playing = false;
    position = duration!;
    notifyListeners();
  }
}

Widget fixture(List<Widget> children, {bool reduceMotion = false}) =>
    MaterialApp(
      theme: LinkxTheme.light,
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduceMotion),
        child: Scaffold(body: Column(children: children)),
      ),
    );

VoiceMessageTile tile(
  String key,
  FakeVoicePlayer player, {
  String url = 'https://media.example.test/voice.m4a',
  bool mine = false,
  bool enabled = true,
}) => VoiceMessageTile(
  key: ValueKey(key),
  url: url,
  seconds: 12,
  mine: mine,
  enabled: enabled,
  playerFactory: () => player,
);

void main() {
  setUpAll(() async {
    for (final font in {
      'MaterialIcons': 'fonts/MaterialIcons-Regular.otf',
      'Geist Sans': 'assets/fonts/Geist.ttf',
      'Noto Sans SC': 'assets/fonts/NotoSansSC.ttf',
      'Chakra Petch': 'assets/fonts/ChakraPetch-Medium.ttf',
    }.entries) {
      await (FontLoader(font.key)..addFont(rootBundle.load(font.value))).load();
    }
  });

  testWidgets('play, pause and resume preserve actual position', (
    tester,
  ) async {
    final player = FakeVoicePlayer();
    await tester.pumpWidget(fixture([tile('one', player)]));
    await tester.tap(find.byKey(const ValueKey('one')));
    await tester.pumpAndSettle();
    expect(player.playing, isTrue);
    expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
    player.position = const Duration(seconds: 4);
    await tester.tap(find.byKey(const ValueKey('one')));
    await tester.pumpAndSettle();
    expect(player.playing, isFalse);
    await tester.tap(find.byKey(const ValueKey('one')));
    await tester.pumpAndSettle();
    expect(player.plays, 2);
    expect(player.loads, 1);
    expect(player.position.inSeconds, 4);
    expect(player.rewinds, 0);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('completed voice rewinds and replays', (tester) async {
    final player = FakeVoicePlayer();
    await tester.pumpWidget(fixture([tile('one', player)]));
    await tester.tap(find.byKey(const ValueKey('one')));
    await tester.pumpAndSettle();
    player.finish();
    await tester.pump();
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('one')));
    await tester.pumpAndSettle();
    expect(player.rewinds, 1);
    expect(player.plays, 2);
  });

  testWidgets('invalid or insecure URLs never create a player', (tester) async {
    var created = 0;
    await tester.pumpWidget(
      fixture([
        VoiceMessageTile(
          url: 'http://media.example.test/voice.m4a',
          seconds: 12,
          playerFactory: () {
            created++;
            return FakeVoicePlayer();
          },
        ),
      ]),
    );
    await tester.tap(find.byType(VoiceMessageTile));
    await tester.pumpAndSettle();
    expect(created, 0);
    expect(find.text('语音暂时无法播放，请再试一次'), findsOneWidget);
    expect(find.byIcon(Icons.refresh_rounded), findsOneWidget);
  });

  testWidgets('load failure is localized and retry creates a fresh player', (
    tester,
  ) async {
    final first = FakeVoicePlayer()..failLoad = true;
    final second = FakeVoicePlayer();
    var count = 0;
    await tester.pumpWidget(
      fixture([
        VoiceMessageTile(
          url: 'https://media.example.test/voice.m4a',
          seconds: 12,
          playerFactory: () => count++ == 0 ? first : second,
        ),
      ]),
    );
    await tester.tap(find.byType(VoiceMessageTile));
    await tester.pumpAndSettle();
    expect(first.closed, isTrue);
    expect(find.textContaining('private'), findsNothing);
    await tester.tap(find.byType(VoiceMessageTile));
    await tester.pumpAndSettle();
    expect(second.playing, isTrue);
  });

  testWidgets('asynchronous play failure is caught and releases player', (
    tester,
  ) async {
    final player = FakeVoicePlayer()..failPlay = true;
    await tester.pumpWidget(fixture([tile('one', player)]));
    await tester.tap(find.byKey(const ValueKey('one')));
    await tester.pumpAndSettle();
    expect(player.closed, isTrue);
    expect(find.byIcon(Icons.refresh_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('slow first load cannot start after switching to another voice', (
    tester,
  ) async {
    final first = FakeVoicePlayer()..loadGate = Completer<void>();
    final second = FakeVoicePlayer();
    await tester.pumpWidget(fixture([tile('one', first), tile('two', second)]));
    await tester.tap(find.byKey(const ValueKey('one')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('two')));
    await tester.pumpAndSettle();
    expect(second.playing, isTrue);
    first.loadGate!.complete();
    await tester.pumpAndSettle();
    expect(first.plays, 0);
    expect(second.plays, 1);
  });

  testWidgets('late decoder failure is presented in Chinese', (tester) async {
    final player = FakeVoicePlayer();
    await tester.pumpWidget(fixture([tile('one', player)]));
    await tester.tap(find.byKey(const ValueKey('one')));
    await tester.pumpAndSettle();
    player.failure = StateError('decoder private details');
    player.notifyListeners();
    await tester.pumpAndSettle();
    expect(player.closed, isTrue);
    expect(find.byIcon(Icons.refresh_rounded), findsOneWidget);
    expect(find.text('语音暂时无法播放，请再试一次'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('rapid switches wait for all older pause operations', (
    tester,
  ) async {
    final first = FakeVoicePlayer();
    final second = FakeVoicePlayer();
    final third = FakeVoicePlayer();
    await tester.pumpWidget(
      fixture([tile('one', first), tile('two', second), tile('three', third)]),
    );
    await tester.tap(find.byKey(const ValueKey('one')));
    await tester.pumpAndSettle();
    first.pauseGate = Completer<void>();
    await tester.tap(find.byKey(const ValueKey('two')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('three')));
    await tester.pump();
    expect(first.playing, isTrue);
    expect(second.plays, 0);
    expect(third.plays, 0);
    first.pauseGate!.complete();
    await tester.pumpAndSettle();
    expect(first.playing, isFalse);
    expect(second.plays, 0);
    expect(third.playing, isTrue);
  });

  testWidgets('static pause used by recorder cancels pending playback', (
    tester,
  ) async {
    final player = FakeVoicePlayer()..loadGate = Completer<void>();
    await tester.pumpWidget(fixture([tile('one', player)]));
    await tester.tap(find.byKey(const ValueKey('one')));
    await tester.pump();
    await VoiceMessageTile.pauseActive();
    player.loadGate!.complete();
    await tester.pumpAndSettle();
    expect(player.plays, 0);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('background pauses without automatically resuming', (
    tester,
  ) async {
    final player = FakeVoicePlayer();
    await tester.pumpWidget(fixture([tile('one', player)]));
    await tester.tap(find.byKey(const ValueKey('one')));
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pumpAndSettle();
    expect(player.playing, isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(player.plays, 1);
  });

  testWidgets(
    'disabled voice cannot play and active voice pauses on disabling',
    (tester) async {
      final player = FakeVoicePlayer();
      await tester.pumpWidget(fixture([tile('one', player, enabled: false)]));
      await tester.tap(find.byType(VoiceMessageTile));
      await tester.pumpAndSettle();
      expect(player.loads, 0);
      await tester.pumpWidget(fixture([tile('one', player)]));
      await tester.tap(find.byType(VoiceMessageTile));
      await tester.pumpAndSettle();
      expect(player.playing, isTrue);
      await tester.pumpWidget(fixture([tile('one', player, enabled: false)]));
      await tester.pumpAndSettle();
      expect(player.playing, isFalse);
      await tester.pumpWidget(fixture([tile('one', player)]));
      await tester.pumpAndSettle();
      expect(player.plays, 1);
    },
  );

  testWidgets('disabling a pending voice load prevents delayed playback', (
    tester,
  ) async {
    final player = FakeVoicePlayer()..loadGate = Completer<void>();
    await tester.pumpWidget(fixture([tile('one', player)]));
    await tester.tap(find.byType(VoiceMessageTile));
    await tester.pump();
    await tester.pumpWidget(fixture([tile('one', player, enabled: false)]));
    player.loadGate!.complete();
    await tester.pumpAndSettle();
    expect(player.plays, 0);
  });

  testWidgets('covered route pauses and returning does not auto-resume', (
    tester,
  ) async {
    final player = FakeVoicePlayer();
    await tester.pumpWidget(fixture([tile('one', player)]));
    await tester.tap(find.byType(VoiceMessageTile));
    await tester.pumpAndSettle();
    final navigator = Navigator.of(
      tester.element(find.byType(VoiceMessageTile)),
    );
    unawaited(
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('其他页面')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(player.playing, isFalse);
    navigator.pop();
    await tester.pumpAndSettle();
    expect(player.plays, 1);
    await tester.tap(find.byType(VoiceMessageTile));
    await tester.pumpAndSettle();
    expect(player.plays, 2);
  });

  testWidgets('inactive tab ticker mode pauses voice without auto-resuming', (
    tester,
  ) async {
    final player = FakeVoicePlayer();
    Widget page(bool enabled) =>
        fixture([TickerMode(enabled: enabled, child: tile('one', player))]);
    await tester.pumpWidget(page(true));
    await tester.tap(find.byType(VoiceMessageTile));
    await tester.pumpAndSettle();
    expect(player.playing, isTrue);
    await tester.pumpWidget(page(false));
    await tester.pumpAndSettle();
    expect(player.playing, isFalse);
    await tester.pumpWidget(page(true));
    await tester.pumpAndSettle();
    expect(player.plays, 1);
  });

  testWidgets('disposed loading tile never starts late', (tester) async {
    final player = FakeVoicePlayer()..loadGate = Completer<void>();
    await tester.pumpWidget(fixture([tile('one', player)]));
    await tester.tap(find.byKey(const ValueKey('one')));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    player.loadGate!.complete();
    await tester.pump();
    expect(player.closed, isTrue);
    expect(player.plays, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reduced motion uses static loading affordance', (tester) async {
    final player = FakeVoicePlayer()..loadGate = Completer<void>();
    await tester.pumpWidget(fixture([tile('one', player)], reduceMotion: true));
    await tester.tap(find.byKey(const ValueKey('one')));
    await tester.pumpAndSettle();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byIcon(Icons.more_horiz), findsOneWidget);
    expect(
      tester.widget<AnimatedContainer>(find.byType(AnimatedContainer)).duration,
      Duration.zero,
    );
    player.loadGate!.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('narrow bubble remains accessible with large text', (
    tester,
  ) async {
    final player = FakeVoicePlayer();
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: LinkxTheme.light,
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2.4)),
          child: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(width: 190, child: tile('one', player)),
            ),
          ),
        ),
      ),
    );
    expect(
      tester.getSize(find.byType(VoiceMessageTile)).height,
      greaterThanOrEqualTo(48),
    );
    expect(tester.takeException(), isNull);
    final semantics = tester.ensureSemantics();
    expect(find.bySemanticsLabel('语音消息，12 秒'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('received and sent voices golden uses bundled production fonts', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 330);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final idle = FakeVoicePlayer();
    final playing = FakeVoicePlayer();
    Widget bubble(Widget child, {bool mine = false}) => Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: mine ? const Color(0xFFE6EEFF) : Colors.white,
          border: Border.all(
            color: mine ? const Color(0xFFDBE6FC) : LinkxTheme.line,
          ),
          borderRadius: BorderRadius.circular(16),
        ),
        child: child,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: LinkxTheme.light,
        home: Scaffold(
          appBar: AppBar(title: const Text('语音消息')),
          body: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                bubble(tile('one', idle)),
                const SizedBox(height: 20),
                bubble(tile('two', playing, mine: true), mine: true),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('two')));
    await tester.pumpAndSettle();
    playing.position = const Duration(seconds: 5);
    playing.notifyListeners();
    await tester.pump();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/voice-message-bubbles.png'),
    );
  });
}
