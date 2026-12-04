import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/theme.dart';
import 'package:linkx_flutter/ui/meeting_pages.dart';

import 'support/fakes.dart';

const _all = {'can_start': 1, 'can_join': 1, 'can_schedule': 1};
const _partial = {'can_start': 0, 'can_join': 1, 'can_schedule': 0};

Future<AppController> _app(ApiFixture fixture) async {
  await fixture.vault.save(session());
  final im = OpenImService(fixture.origins, 2)..userId = 'user-a';
  final app = AppController(api: fixture.api, vault: fixture.vault, im: im)
    ..authenticated = true;
  addTearDown(im.dispose);
  return app;
}

Future<void> _show(
  WidgetTester tester,
  ApiFixture fixture, {
  bool records = false,
}) async {
  final app = await _app(fixture);
  await tester.pumpWidget(
    MaterialApp(
      theme: LinkxTheme.light,
      home: records
          ? MeetingCenterPage(app: app, section: 2)
          : MeetingPermissionPage(app: app, permissions: _all),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _fill(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('meeting-permission-start')));
  await tester.enterText(find.byType(TextFormField), '用于团队的每周项目讨论');
  await tester.scrollUntilVisible(
    find.text('提交申请'),
    160,
    scrollable: find.byType(Scrollable).first,
  );
}

void main() {
  testWidgets('all granted is a success summary, never a disabled form', (
    tester,
  ) async {
    final fixture = ApiFixture((request) {
      expect(request.path, endsWith('/meeting/config'));
      return ok({'permissions': _all});
    });
    await _show(tester, fixture);
    expect(find.text('会议功能已开通'), findsOneWidget);
    expect(find.text('已开通'), findsNWidgets(3));
    expect(find.text('返回会议中心'), findsOneWidget);
    expect(find.byType(Checkbox), findsNothing);
    expect(find.byType(TextFormField), findsNothing);
    expect(find.text('提交申请'), findsNothing);
    expect(fixture.adapter.requests, hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'fresh permissions override stale props; only missing flags submit',
    (tester) async {
      final fixture = ApiFixture((request) {
        if (request.path.endsWith('/config')) {
          return ok({'permissions': _partial});
        }
        if (request.method == 'POST') return ok({'status': 'pending'});
        return ok({'data': []});
      });
      await _show(tester, fixture);
      expect(find.text('开通会议功能'), findsOneWidget);
      expect(find.text('已开通'), findsOneWidget);
      expect(find.byType(Checkbox), findsNWidgets(2));
      await _fill(tester);
      await tester.tap(find.text('提交申请'));
      await tester.pumpAndSettle();
      final post = fixture.adapter.requests
          .where((r) => r.method == 'POST')
          .single;
      expect(post.path, endsWith('/permission/apply'));
      expect(post.data, {
        'want_start': 1,
        'want_join': 0,
        'want_schedule': 0,
        'description': '用于团队的每周项目讨论',
      });
      expect(find.text('申请审核中'), findsOneWidget);
      expect(find.text('已开通'), findsOneWidget);
      expect(find.byType(Checkbox), findsNothing);
      expect(find.byType(TextFormField), findsNothing);
      expect(find.text('会议功能已开通'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'pending application is status only and blocks duplicate requests',
    (tester) async {
      final fixture = ApiFixture(
        (request) => request.path.endsWith('/config')
            ? ok({'permissions': _partial})
            : ok({
                'data': [
                  {'status': 'pending', 'want_start': 1},
                ],
              }),
      );
      await _show(tester, fixture);
      expect(find.text('申请审核中'), findsOneWidget);
      expect(find.text('审核中'), findsOneWidget);
      expect(find.text('已开通'), findsOneWidget);
      expect(find.text('未开通'), findsOneWidget);
      expect(find.text('刷新审核状态'), findsOneWidget);
      expect(find.byType(Checkbox), findsNothing);
      expect(find.byType(TextFormField), findsNothing);
      expect(fixture.adapter.requests.every((r) => r.method == 'GET'), isTrue);
    },
  );

  testWidgets('permission load failure is retryable, not an available form', (
    tester,
  ) async {
    var healthy = false;
    final fixture = ApiFixture(
      (_) => healthy ? ok({'permissions': _all}) : reply({}, status: 500),
    );
    await _show(tester, fixture);
    expect(find.text('会议权限服务暂时不可用，请稍后重试'), findsOneWidget);
    expect(find.textContaining('500'), findsNothing);
    expect(find.byType(Checkbox), findsNothing);
    healthy = true;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('会议功能已开通'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'missing permission response is unknown, never implicitly denied',
    (tester) async {
      final fixture = ApiFixture(
        (_) => ok({
          'permissions': {'can_join': 1},
        }),
      );
      await _show(tester, fixture);
      expect(find.text('暂时无法确认会议权限，请重试'), findsOneWidget);
      expect(find.text('提交申请'), findsNothing);
      expect(find.byType(Checkbox), findsNothing);
    },
  );

  testWidgets(
    'failed application lookup never masquerades as no pending request',
    (tester) async {
      var healthy = false;
      final fixture = ApiFixture((request) {
        if (request.path.endsWith('/config')) {
          return ok({'permissions': _partial});
        }
        return healthy ? ok({'data': []}) : reply({}, status: 500);
      });
      await _show(tester, fixture);
      expect(find.text('会议权限服务暂时不可用，请稍后重试'), findsOneWidget);
      expect(find.byType(Checkbox), findsNothing);
      healthy = true;
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(find.byType(Checkbox), findsNWidgets(2));
    },
  );

  testWidgets('failed submission preserves editable request without granting', (
    tester,
  ) async {
    final fixture = ApiFixture((request) {
      if (request.path.endsWith('/config')) {
        return ok({'permissions': _partial});
      }
      if (request.method == 'POST') return reply({}, status: 500);
      return ok({'data': []});
    });
    await _show(tester, fixture);
    await _fill(tester);
    await tester.tap(find.text('提交申请'));
    await tester.pumpAndSettle();
    expect(find.text('申请服务暂时不可用，请稍后重试'), findsOneWidget);
    expect(find.textContaining('HTTP'), findsNothing);
    expect(find.text('申请审核中'), findsNothing);
    expect(find.text('已开通'), findsOneWidget);
    expect(
      tester.widget<TextFormField>(find.byType(TextFormField)).controller!.text,
      '用于团队的每周项目讨论',
    );
    expect(
      fixture.adapter.requests.where((r) => r.method == 'POST'),
      hasLength(1),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('pending review created while typing blocks stale submit', (
    tester,
  ) async {
    var pending = false;
    final fixture = ApiFixture((request) {
      if (request.path.endsWith('/config')) {
        return ok({'permissions': _partial});
      }
      return ok({
        'data': pending
            ? [
                {'status': 'pending', 'want_start': 1},
              ]
            : [],
      });
    });
    await _show(tester, fixture);
    await _fill(tester);
    pending = true;
    await tester.tap(find.text('提交申请'));
    await tester.pumpAndSettle();
    expect(find.text('申请审核中'), findsOneWidget);
    expect(fixture.adapter.requests.where((r) => r.method == 'POST'), isEmpty);
  });

  testWidgets('permissions granted while typing are not requested again', (
    tester,
  ) async {
    var granted = false;
    final fixture = ApiFixture(
      (request) => request.path.endsWith('/config')
          ? ok({'permissions': granted ? _all : _partial})
          : ok({'data': []}),
    );
    await _show(tester, fixture);
    await _fill(tester);
    granted = true;
    await tester.tap(find.text('提交申请'));
    await tester.pumpAndSettle();
    expect(find.text('会议功能已开通'), findsOneWidget);
    expect(fixture.adapter.requests.where((r) => r.method == 'POST'), isEmpty);
  });

  testWidgets(
    'history 500 remains an explicit retryable failure without raw code',
    (tester) async {
      var healthy = false;
      final fixture = ApiFixture((request) {
        expect(request.path, endsWith('/permission/applications'));
        return healthy ? ok({'data': []}) : reply({}, status: 500);
      });
      await _show(tester, fixture, records: true);
      expect(find.text('申请记录暂时无法加载，请稍后重试'), findsOneWidget);
      expect(find.textContaining('500'), findsNothing);
      expect(find.text('暂无申请记录'), findsNothing);
      healthy = true;
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(find.text('暂无申请记录'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('history includes actual backend review reason', (tester) async {
    final fixture = ApiFixture(
      (_) => ok({
        'data': [
          {
            'status': 'rejected',
            'description': '内部讨论',
            'admin_remark': '请补充会议用途',
            'created_at': '2026-10-19 09:00:00',
          },
        ],
      }),
    );
    await _show(tester, fixture, records: true);
    expect(find.text('未通过'), findsOneWidget);
    expect(find.textContaining('请补充会议用途'), findsOneWidget);
  });

  testWidgets('loading does not display stale granted controls', (
    tester,
  ) async {
    final response = Completer<ResponseBody>();
    final fixture = ApiFixture((_) => response.future);
    final app = await _app(fixture);
    await tester.pumpWidget(
      MaterialApp(
        theme: LinkxTheme.light,
        home: MeetingPermissionPage(app: app, permissions: _all),
      ),
    );
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('会议功能已开通'), findsNothing);
    expect(find.byType(Checkbox), findsNothing);
    response.complete(ok({'permissions': _all}));
    await tester.pumpAndSettle();
    expect(find.text('会议功能已开通'), findsOneWidget);
  });

  testWidgets('rapid submit taps result in only one mutation', (tester) async {
    final response = Completer<ResponseBody>();
    final fixture = ApiFixture((request) {
      if (request.path.endsWith('/config')) {
        return ok({'permissions': _partial});
      }
      if (request.method == 'POST') return response.future;
      return ok({'data': []});
    });
    await _show(tester, fixture);
    await _fill(tester);
    await tester.tap(find.text('提交申请'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, '提交中…'),
    );
    expect(button.onPressed, isNull);
    expect(
      fixture.adapter.requests.where((r) => r.method == 'POST'),
      hasLength(1),
    );
    response.complete(ok({'status': 'pending'}));
    await tester.pumpAndSettle();
    expect(find.text('申请审核中'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a previous account cannot submit after preflight resolves', (
    tester,
  ) async {
    var loading = 0;
    final response = Completer<ResponseBody>();
    final fixture = ApiFixture((request) {
      if (request.path.endsWith('/config')) {
        loading++;
        return loading == 1 ? ok({'permissions': _partial}) : response.future;
      }
      return ok({'data': []});
    });
    await _show(tester, fixture);
    await _fill(tester);
    await tester.tap(find.text('提交申请'));
    await tester.pump();
    fixture.vault.generation++;
    await fixture.vault.save(session(user: 'user-b'));
    response.complete(ok({'permissions': _partial}));
    await tester.pumpAndSettle();
    expect(fixture.adapter.requests.where((r) => r.method == 'POST'), isEmpty);
    expect(find.text('申请审核中'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('small screen with large text keeps permission state usable', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 568));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final fixture = ApiFixture((_) => ok({'permissions': _all}));
    final app = await _app(fixture);
    await tester.pumpWidget(
      MaterialApp(
        theme: LinkxTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.5)),
          child: child!,
        ),
        home: MeetingPermissionPage(app: app, permissions: _all),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('返回会议中心'), 160);
    expect(find.text('返回会议中心').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
