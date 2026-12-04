import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/ui/call_page.dart';

import 'support/fakes.dart';

Future<void> _mount(
  WidgetTester tester,
  Handler handler, {
  bool outgoing = false,
  bool video = false,
}) async {
  final fixture = ApiFixture(handler);
  fixture.vault.session = session();
  final app = AppController(
    api: fixture.api,
    vault: fixture.vault,
    presentCallUi: true,
    im: OpenImService(fixture.origins, 5)
      ..userId = 'user-a'
      ..ready = true,
  );
  final permission = Completer<int>();
  const channel = MethodChannel('flutter.baseflow.com/permissions/methods');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  if (outgoing) {
    messenger.setMockMethodCallHandler(channel, (_) => permission.future);
    unawaited(app.calls.start(userId: 'peer', name: 'Peer', withVideo: video));
  } else {
    await tester.runAsync(app.calls.synchronize);
  }
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    app.calls.dispose();
    app.im.dispose();
    app.dispose();
    if (outgoing) {
      permission.complete(2);
      await tester.pump();
      messenger.setMockMethodCallHandler(channel, null);
    }
  });
  await tester.pumpWidget(
    MaterialApp(
      builder: (_, child) => CallOverlay(app: app, child: child!),
      home: const Scaffold(body: Text('Chat')),
    ),
  );
}

void main() {
  for (final video in [false, true]) {
    testWidgets('H5 shows outgoing ${video ? 'video' : 'voice'} controls', (
      tester,
    ) async {
      await _mount(
        tester,
        (_) => ok({'status': 'idle'}),
        outgoing: true,
        video: video,
      );
      await tester.pump();
      expect(find.byType(CallPage), findsOneWidget);
      expect(find.byTooltip('挂断').hitTestable(), findsOneWidget);
    });

    testWidgets('H5 displays an incoming ${video ? 'video' : 'voice'} call', (
      tester,
    ) async {
      await _mount(
        tester,
        (_) => ok({
          'status': 'ringing',
          'roomName': 'fixture-room',
          'peerID': 'peer',
          'callType': video ? 'c100' : 'c101',
        }),
      );
      await tester.pump();
      await tester.pump();

      expect(find.byType(CallPage), findsOneWidget);
      expect(find.text(video ? '邀请你视频通话' : '邀请你语音通话'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump(const Duration(milliseconds: 1));
    });
  }
}
