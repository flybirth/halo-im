import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/ui/browser_page.dart';
// Test the actual federated callbacks without launching any native browser.
// ignore: depend_on_referenced_packages
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import 'support/fakes.dart';

class BrowserFixture extends WebViewPlatform {
  late TestController controller;
  late TestDelegate delegate;
  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) => controller = TestController(params);
  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams params,
  ) => delegate = TestDelegate(params);
  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) => TestBrowserWidget(params);
}

class TestController extends PlatformWebViewController {
  TestController(super.params) : super.implementation();
  Future<bool> Function() back = () async => false;
  Future<bool> Function() forward = () async => false;
  Future<void> Function() goBackAction = () async {};
  Future<void> Function() goForwardAction = () async {};
  @override
  Future<void> setJavaScriptMode(JavaScriptMode mode) async {}
  @override
  Future<void> setPlatformNavigationDelegate(
    PlatformNavigationDelegate delegate,
  ) async {}
  @override
  Future<bool> canGoBack() => back();
  @override
  Future<bool> canGoForward() => forward();
  @override
  Future<void> goBack() => goBackAction();
  @override
  Future<void> goForward() => goForwardAction();
  @override
  Future<String?> getTitle() async => '合成网页';
}

class TestDelegate extends PlatformNavigationDelegate {
  TestDelegate(super.params) : super.implementation();
  late PageEventCallback started, finished;
  @override
  Future<void> setOnNavigationRequest(
    NavigationRequestCallback callback,
  ) async {}
  @override
  Future<void> setOnPageStarted(PageEventCallback callback) async {
    started = callback;
  }

  @override
  Future<void> setOnPageFinished(PageEventCallback callback) async {
    finished = callback;
  }

  @override
  Future<void> setOnProgress(ProgressCallback callback) async {}
  @override
  Future<void> setOnWebResourceError(WebResourceErrorCallback callback) async {}
}

class TestBrowserWidget extends PlatformWebViewWidget {
  TestBrowserWidget(super.params) : super.implementation();
  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

void main() {
  Future<({ApiFixture api, OpenImService im, BrowserFixture browser})> mount(
    WidgetTester tester,
  ) async {
    final api = ApiFixture((_) => ok())..vault.session = session();
    final im = OpenImService(api.origins, 2)..userId = 'user-a';
    final app = AppController(api: api.api, vault: api.vault, im: im);
    final old = WebViewPlatform.instance, browser = BrowserFixture();
    WebViewPlatform.instance = browser;
    addTearDown(() {
      if (old != null) WebViewPlatform.instance = old;
      app.calls.dispose();
      im.dispose();
    });
    await tester.pumpWidget(MaterialApp(home: BrowserPage(app: app)));
    await tester.pumpAndSettle();
    browser.delegate.started('https://example.test/synthetic');
    await tester.pumpAndSettle();
    return (api: api, im: im, browser: browser);
  }

  testWidgets(
    'native page-finish metadata failure is contained with Chinese feedback',
    (tester) async {
      final state = await mount(tester);
      state.browser.controller.back = () async =>
          throw PlatformException(code: 'synthetic-webview-failure');
      state.browser.delegate.finished('https://example.test/synthetic');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('网页状态暂时无法更新，请重试'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final action in ['back-button', 'forward-button', 'system-back']) {
    testWidgets('native $action failure is caught and shown in Chinese', (
      tester,
    ) async {
      final state = await mount(tester);
      state.browser.controller.back = () async => true;
      state.browser.controller.forward = () async => true;
      state.browser.controller.goBackAction = () async =>
          throw PlatformException(code: 'synthetic-back-failure');
      state.browser.controller.goForwardAction = () async =>
          throw PlatformException(code: 'synthetic-forward-failure');
      state.browser.delegate.finished('https://example.test/synthetic');
      await tester.pumpAndSettle();
      if (action == 'system-back') {
        await tester.binding.handlePopRoute();
      } else {
        await tester.tap(find.byTooltip(action == 'back-button' ? '后退' : '前进'));
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        find.text(
          action == 'forward-button' ? '暂时无法前进，请重试' : '暂时无法后退，请重试或关闭浏览器',
        ),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('history persistence failure does not escape page callback', (
    tester,
  ) async {
    final state = await mount(tester);
    state.api.store.beforeWrite = () async =>
        throw PlatformException(code: 'synthetic-storage-failure');
    state.browser.delegate.finished('https://example.test/synthetic');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('网页已打开，但最近访问暂时无法保存'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'same-owner token refresh and IM reconnect do not cancel browser completion',
    (tester) async {
      final state = await mount(tester);
      final pending = Completer<bool>();
      state.browser.controller.back = () => pending.future;
      state.browser.delegate.finished('https://example.test/synthetic');
      await tester.pump();
      await state.api.vault.save(session(token: 'refreshed-synthetic-token'));
      state.im.userId =
          ''; // Reconnecting IM does not own arbitrary web browsing.
      pending.complete(false);
      await tester.pumpAndSettle();
      expect(
        state.api.store.values['browser_recent_user-a'],
        contains('https://example.test/synthetic'),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'page-finish after owner change cannot restore old browser history',
    (tester) async {
      final state = await mount(tester);
      final pending = Completer<bool>();
      state.browser.controller.back = () => pending.future;
      state.browser.delegate.finished('https://example.test/synthetic');
      await tester.pump();
      await state.api.vault.clear();
      state.api.vault.session = session(user: 'user-b');
      state.im.userId = 'user-b';
      pending.complete(false);
      await tester.pumpAndSettle();
      expect(
        state.api.store.values.keys.where(
          (key) => key.startsWith('browser_recent_'),
        ),
        isEmpty,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'late page-finish after disposal neither writes nor reports stale errors',
    (tester) async {
      final state = await mount(tester);
      final pending = Completer<bool>();
      state.browser.controller.back = () => pending.future;
      state.browser.delegate.finished('https://example.test/synthetic');
      await tester.pumpWidget(const SizedBox());
      pending.completeError(PlatformException(code: 'disposed-webview'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        state.api.store.values.keys.where(
          (key) => key.startsWith('browser_recent_'),
        ),
        isEmpty,
      );
    },
  );

  testWidgets(
    'clear recent visits stays cleared after an earlier pending storage write',
    (tester) async {
      final state = await mount(tester);
      final writing = Completer<void>();
      var writes = 0;
      state.api.store.beforeWrite = () {
        writes++;
        return writing.future;
      };
      state.browser.delegate.finished('https://example.test/synthetic');
      await tester.pump();
      await tester.pump();
      expect(writes, 1);
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('清除最近访问'));
      await tester.pumpAndSettle();
      writing.complete();
      await tester.pumpAndSettle();
      expect(
        state.api.store.values.containsKey('browser_recent_user-a'),
        isFalse,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
