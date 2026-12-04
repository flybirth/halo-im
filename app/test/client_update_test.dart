import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/core/client_update.dart';
import 'package:linkx_flutter/ui/client_update_prompt.dart';

void main() {
  ClientUpdateDecision decision(Map<String, dynamic> release) =>
      ClientUpdateDecision.fromRelease(release);

  test('a higher version with force cannot be dismissed as a prompt', () {
    final update = decision({
      'force_update': true,
      'prompt_update': false,
      'notice_version': '1.0.9',
      'release_notes': '',
      'download_url': 'https://linkx.buzz/app.apk',
    });
    expect(update.force, isTrue);
    expect(update.prompt, isFalse);
    expect(update.visible, isTrue);
    expect(update.title, '需要安装新版本 1.0.9');
    expect(update.message, '当前版本已停用，请安装新版本。');
    expect(update.installUri?.host, 'linkx.buzz');
  });

  test('prompt off and not forced stays hidden', () {
    final update = decision({
      'force_update': false,
      'prompt_update': false,
      'update_available': true,
      'version_name': '1.0.7',
      'download_url': 'https://linkx.buzz/app.apk',
    });
    expect(update.visible, isFalse);
  });

  test('prompt on without force can be postponed', () {
    final update = decision({
      'force_update': '0',
      'prompt_update': 1,
      'version_name': '1.0.7',
      'release_notes': '修复通话',
      'download_url': 'https://linkx.buzz/ios',
    });
    expect(update.force, isFalse);
    expect(update.prompt, isTrue);
    expect(update.title, '发现新版本 1.0.7');
    expect(update.message, '修复通话');
  });

  test('non-https and hot-update packages have no install target', () {
    expect(
      decision({
        'force_update': 1,
        'download_url': 'http://linkx.buzz/app.apk',
        'notice_version': '1.0.9',
      }).installUri,
      isNull,
    );
    expect(
      decision({
        'prompt_update': true,
        'update_type': 'wgt',
        'download_url': 'https://linkx.buzz/app.wgt',
        'version_name': '1.0.7',
      }).installUri,
      isNull,
    );
  });

  testWidgets('force dialog blocks back and has no later button', (
    tester,
  ) async {
    await _open(
      tester,
      decision({
        'force_update': 1,
        'notice_version': '1.0.9',
        'download_url': 'not-a-url',
        'release_notes': '当前版本已停用，请安装新版本。',
      }),
    );
    expect(find.text('稍后再说'), findsNothing);
    expect(find.text('请联系客服获取安装包'), findsOneWidget);
    final scopes = tester.widgetList(
      find.ancestor(
        of: find.text('需要安装新版本 1.0.9'),
        matching: find.byWidgetPredicate((widget) => widget is PopScope),
      ),
    );
    expect(scopes.whereType<PopScope<dynamic>>().any((scope) => !scope.canPop), isTrue);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    // A vetoed back is handled and returns true, but the dialog stays.
    expect(await navigator.maybePop(), isTrue);
    await tester.pump();
    expect(find.text('需要安装新版本 1.0.9'), findsOneWidget);
  });

  testWidgets('prompt dialog offers later', (tester) async {
    await _open(
      tester,
      decision({
        'prompt_update': true,
        'version_name': '1.0.7',
        'release_notes': '建议更新',
        'download_url': 'https://linkx.buzz/app.apk',
      }),
    );
    expect(find.text('稍后再说'), findsOneWidget);
    expect(find.text('立即更新'), findsOneWidget);
    await tester.tap(find.text('稍后再说'));
    await tester.pumpAndSettle();
    expect(find.text('发现新版本 1.0.7'), findsNothing);
  });
}

Future<void> _open(WidgetTester tester, ClientUpdateDecision update) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => FilledButton(
          onPressed: () => showClientUpdateDialog(context, update),
          child: const Text('open'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}
