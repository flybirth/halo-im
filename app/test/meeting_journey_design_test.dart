import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/theme.dart';
import 'package:linkx_flutter/ui/meeting_pages.dart';
import 'package:linkx_flutter/ui/native_media_view.dart';

import 'support/fakes.dart';

const _scheduled = <String, dynamic>{
  'meeting_id': 'scheduled-41',
  'meeting_code': '123456789',
  'title': '新版体验交流',
  'status': 'scheduled',
  'scheduled_start_at': '2035-05-12 10:00:00',
  'max_participants': 20,
  'scheduled_duration_minutes': 60,
};
const _active = <String, dynamic>{
  'meeting_id': 'active-42',
  'meeting_code': '298765432',
  'title': '产品例会',
  'status': 'active',
  'started_at': '2035-05-11 20:00:00',
};
const _history = <String, dynamic>{
  'meeting_id': 'ended-40',
  'meeting_code': '345678912',
  'title': '上周工作同步',
  'status': 'ended',
  'started_at': '2035-05-05 10:00:00',
};

/// UI-only fixture: every HTTP request stays on the fake adapter and all known
/// media/permission channels are observed without providing an engine.
class _JourneyFixture {
  _JourneyFixture() {
    api = ApiFixture((request) {
      if (request.path.endsWith('/config')) {
        return ok({
          'permissions': {'can_join': 1, 'can_start': 1, 'can_schedule': 1},
        });
      }
      if (request.path.endsWith('/my-rooms')) {
        // Deliberately unsorted; active should be presented before scheduled.
        return ok({
          'data': [_scheduled, _history, _active],
        });
      }
      if (request.path.endsWith('/records')) {
        return ok({
          'data': [_history],
        });
      }
      throw StateError(
        'Unexpected journey request: ${request.method} ${request.path}',
      );
    });
  }

  late final ApiFixture api;
  late final AppController app;
  final nativeCalls = <String>[];

  Future<void> initialize() async {
    await api.vault.save(session());
    final im = OpenImService(api.origins, 2)
      ..ready = true
      ..userId = 'user-a';
    app = AppController(api: api.api, vault: api.vault, im: im)
      ..authenticated = true;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final channels = [
      im.sdk.channel,
      const MethodChannel('linkx/media'),
      const MethodChannel('linkx/screen-share'),
      const MethodChannel('TencentRTCffi'),
      const MethodChannel('TXCloudVideoViewChannel'),
      const MethodChannel('FlutterWebRTC.Method'),
      const MethodChannel('flutter.baseflow.com/permissions/methods'),
    ];
    for (final channel in channels) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        nativeCalls.add('${channel.name}:${call.method}');
        throw StateError(
          'Preparation must not start native media or permissions',
        );
      });
    }
    addTearDown(() {
      for (final channel in channels) {
        messenger.setMockMethodCallHandler(channel, null);
      }
      im.dispose();
      app.dispose();
    });
  }

  void expectNotJoined() {
    expect(
      api.adapter.requests.where((request) => request.method != 'GET'),
      isEmpty,
    );
    expect(nativeCalls, isEmpty);
    expect(app.meetingActive, isFalse);
    expect(find.byType(MeetingRoomPage), findsNothing);
    expect(find.byType(NativeMediaView), findsNothing);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    for (final font in {
      'Geist Sans': 'Geist.ttf',
      'Noto Sans SC': 'NotoSansSC.ttf',
      'Chakra Petch': 'ChakraPetch-Medium.ttf',
    }.entries) {
      await (FontLoader(
        font.key,
      )..addFont(rootBundle.load('assets/fonts/${font.value}'))).load();
    }
  });

  Future<_JourneyFixture> mount(
    WidgetTester tester,
    Widget Function(AppController) page, {
    Size size = const Size(390, 844),
    double scale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    final fixture = _JourneyFixture();
    await fixture.initialize();
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('meeting-journey-preview'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: LinkxTheme.light,
          locale: const Locale('zh', 'CN'),
          supportedLocales: const [Locale('zh', 'CN')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: page(fixture.app),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return fixture;
  }

  Future<void> golden(WidgetTester tester, String name) => expectLater(
    find.byKey(const ValueKey('meeting-journey-preview')),
    matchesGoldenFile('goldens/$name.png'),
  );

  Future<void> scrollTo(WidgetTester tester, Finder target) async {
    await tester.scrollUntilVisible(
      target,
      180,
      maxScrolls: 40,
      scrollable: find
          .descendant(
            of: find.byType(ListView).first,
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
  }

  testWidgets('meeting home separates active upcoming and collapsed history', (
    tester,
  ) async {
    final fixture = await mount(tester, (app) => MeetingCenterPage(app: app));
    expect(find.text('产品例会'), findsOneWidget);
    expect(find.text('新版体验交流'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('产品例会')).dy,
      lessThan(tester.getTopLeft(find.text('新版体验交流')).dy),
    );
    expect(find.text('上周工作同步'), findsNothing);
    await golden(tester, 'meeting-journey-home');
    await tester.ensureVisible(find.text('往期会议'));
    await tester.tap(find.text('往期会议'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('上周工作同步'));
    await tester.pumpAndSettle();
    expect(find.text('已结束'), findsOneWidget);
    await golden(tester, 'meeting-journey-history');
    fixture.expectNotJoined();
    expect(tester.takeException(), isNull);
  });

  testWidgets('home remains scrollable on small screens at double text size', (
    tester,
  ) async {
    final fixture = await mount(
      tester,
      (app) => MeetingCenterPage(app: app),
      size: const Size(320, 640),
      scale: 2,
    );
    expect(tester.takeException(), isNull);
    await scrollTo(tester, find.text('新版体验交流'));
    await tester.pumpAndSettle();
    await scrollTo(tester, find.text('往期会议'));
    await tester.tap(find.text('往期会议'));
    await tester.pumpAndSettle();
    await scrollTo(tester, find.text('上周工作同步'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    fixture.expectNotJoined();
  });

  testWidgets(
    'host starts on read-only preparation without POST or media calls',
    (tester) async {
      final fixture = await mount(tester, (app) => MeetingCenterPage(app: app));
      await tester.ensureVisible(find.text('开始会议'));
      final requestsBefore = fixture.api.adapter.requests.length;
      await tester.tap(find.text('开始会议'));
      await tester.pumpAndSettle();
      expect(find.byType(MeetingJoinPage), findsOneWidget);
      expect(find.text('入会准备'), findsOneWidget);
      expect(find.text('新版体验交流'), findsOneWidget);
      final field = tester.widget<TextField>(
        find.widgetWithText(TextField, '会议号'),
      );
      expect(field.readOnly, isTrue);
      expect(field.controller!.text, '123456789');
      expect(find.text('粘贴'), findsNothing);
      expect(fixture.api.adapter.requests.length, requestsBefore);
      await golden(tester, 'meeting-journey-host-preparation');
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
      fixture.expectNotJoined();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'join page has a readable phone baseline and does not acquire media',
    (tester) async {
      final fixture = await mount(
        tester,
        (app) => MeetingJoinPage(app: app, code: '123456789'),
      );
      expect(
        tester
            .widget<TextField>(find.widgetWithText(TextField, '会议号'))
            .readOnly,
        isFalse,
      );
      await golden(tester, 'meeting-journey-join');
      expect(fixture.api.adapter.requests, isEmpty);
      fixture.expectNotJoined();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'join accepts editing and keeps its action above keyboard at 320px and 2x text',
    (tester) async {
      final fixture = await mount(
        tester,
        (app) => MeetingJoinPage(app: app),
        size: const Size(320, 640),
        scale: 2,
      );
      final code = find.widgetWithText(TextField, '会议号');
      await tester.enterText(code, '123456789');
      tester.view.viewInsets = const FakeViewPadding(bottom: 260);
      await tester.pumpAndSettle();
      final join = find.widgetWithText(FilledButton, '加入会议');
      expect(tester.getBottomLeft(join).dy, lessThanOrEqualTo(380));
      expect(tester.getSize(join).height, greaterThanOrEqualTo(44));
      final displayName = find.widgetWithText(TextField, '会议中显示名称');
      await scrollTo(tester, displayName);
      await tester.enterText(displayName, '林晓');
      await tester.pumpAndSettle();
      await golden(tester, 'meeting-journey-join-small-keyboard');
      expect(tester.takeException(), isNull);
      expect(fixture.api.adapter.requests, isEmpty);
      fixture.expectNotJoined();
    },
  );

  testWidgets(
    'host preparation tolerates long title and double text on small phone',
    (tester) async {
      final fixture = await mount(
        tester,
        (app) => MeetingJoinPage(
          app: app,
          code: '123456789',
          hostMeetingId: 'scheduled-41',
          meetingTitle: '新版体验交流与产品设计讨论会议',
        ),
        size: const Size(320, 568),
        scale: 2,
      );
      tester.view.viewInsets = const FakeViewPadding(bottom: 220);
      await tester.pumpAndSettle();
      await scrollTo(tester, find.widgetWithText(TextField, '会议号'));
      final codeField = tester.widget<TextField>(
        find.widgetWithText(TextField, '会议号'),
      );
      expect(codeField.readOnly, isTrue);
      await scrollTo(tester, find.text('入会时开启摄像头'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SwitchListTile>(
              find.widgetWithText(SwitchListTile, '入会时开启摄像头'),
            )
            .value,
        isFalse,
      );
      expect(tester.takeException(), isNull);
      expect(fixture.api.adapter.requests, isEmpty);
      fixture.expectNotJoined();
    },
  );

  testWidgets(
    'appointment form has deterministic visual baseline without saving on open',
    (tester) async {
      final fixture = await mount(
        tester,
        (app) => MeetingCreatePage(
          app: app,
          schedule: true,
          existing: Map<String, dynamic>.from(_scheduled),
        ),
      );
      expect(find.text('预约会议'), findsOneWidget);
      expect(find.text('新版体验交流'), findsOneWidget);
      expect(find.text('开始时间（本地时间）'), findsOneWidget);
      await golden(tester, 'meeting-journey-schedule');
      expect(fixture.api.adapter.requests, isEmpty);
      fixture.expectNotJoined();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'new appointment remains editable and scrollable with keyboard and large text',
    (tester) async {
      final fixture = await mount(
        tester,
        (app) => MeetingCreatePage(app: app, schedule: true),
        size: const Size(320, 640),
        scale: 2,
      );
      await tester.enterText(find.widgetWithText(TextField, '会议主题'), '团队产品交流');
      tester.view.viewInsets = const FakeViewPadding(bottom: 260);
      await tester.pumpAndSettle();
      await scrollTo(tester, find.text('保存预约'));
      await tester.pumpAndSettle();
      expect(
        tester.getBottomLeft(find.widgetWithText(FilledButton, '保存预约')).dy,
        lessThanOrEqualTo(380),
      );
      expect(tester.takeException(), isNull);
      expect(fixture.api.adapter.requests, isEmpty);
      fixture.expectNotJoined();
    },
  );
}
