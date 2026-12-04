import 'dart:collection';

import 'package:flutter/material.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/theme.dart';
import 'package:linkx_flutter/ui/business_shell_page.dart';
import 'package:linkx_flutter/ui/home_page.dart';
import 'package:linkx_flutter/ui/inbox_page.dart';
import 'package:webview_flutter/webview_flutter.dart';
// ignore: depend_on_referenced_packages
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import 'support/fakes.dart';

class CountingConversations extends ListBase<ConversationInfo> {
  CountingConversations(int count)
    : items = List.generate(
        count,
        (index) => ConversationInfo(
          conversationID: 'conversation-$index',
          showName: 'Person $index',
        ),
      );
  final List<ConversationInfo> items;
  int reads = 0;
  @override
  int get length => items.length;
  @override
  set length(int value) => items.length = value;
  @override
  ConversationInfo operator [](int index) {
    reads++;
    return items[index];
  }

  @override
  void operator []=(int index, ConversationInfo value) => items[index] = value;
}

class TestIm extends OpenImService {
  TestIm(super.origins, super.platformId);
  void emitStatus() => notifyListeners();
}

void main() {
  testWidgets('5000 conversations: selection and status do not rescan names', (
    tester,
  ) async {
    final fixture = ApiFixture((_) => ok());
    final source = CountingConversations(5000);
    final im = TestIm(fixture.origins, 2)
      ..ready = true
      ..userId = 'self'
      ..connection = '已连接'
      ..hasMore = false
      ..conversations = source;
    addTearDown(im.dispose);
    final app = AppController(api: fixture.api, vault: fixture.vault, im: im);
    await tester.pumpWidget(
      MaterialApp(
        theme: LinkxTheme.light,
        home: Scaffold(body: InboxPage(app: app)),
      ),
    );
    source.reads = 0;
    await tester.tap(find.text('编辑'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Checkbox).first);
    await tester.pumpAndSettle();
    expect(source.reads, lessThan(100));
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    source.reads = 0;
    im.connection = '连接中';
    im.emitStatus();
    await tester.pump();
    expect(source.reads, lessThan(100));
    source.reads = 0;
    await tester.enterText(find.byType(TextField), 'person 40');
    await tester.pumpAndSettle();
    expect(source.reads, greaterThanOrEqualTo(5000));
    source.reads = 0;
    await tester.enterText(find.byType(TextField), 'PERSON 400');
    await tester.pumpAndSettle();
    expect(find.text('Person 400'), findsOneWidget);
    expect(source.reads, lessThan(100));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('hidden inbox defers events and retains scroll on return', (
    tester,
  ) async {
    final fixture = ApiFixture((_) => ok());
    final source = CountingConversations(500);
    final im = TestIm(fixture.origins, 2)
      ..ready = true
      ..userId = 'self'
      ..connection = '已连接'
      ..conversations = source;
    addTearDown(im.dispose);
    final app = AppController(api: fixture.api, vault: fixture.vault, im: im);
    bool active = true;
    late StateSetter update;
    await tester.pumpWidget(
      MaterialApp(
        theme: LinkxTheme.light,
        home: StatefulBuilder(
          builder: (context, setState) {
            update = setState;
            return Scaffold(
              body: TickerMode(
                enabled: active,
                child: InboxPage(app: app),
              ),
            );
          },
        ),
      ),
    );
    await tester.drag(find.byType(ListView), const Offset(0, -1800));
    await tester.pumpAndSettle();
    final scroll = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(ListView),
        matching: find.byType(Scrollable),
      ),
    );
    final offset = scroll.position.pixels;
    expect(offset, greaterThan(1000));
    update(() => active = false);
    await tester.pump();
    source.reads = 0;
    im.connection = '连接中';
    im.emitStatus();
    await tester.pump();
    expect(source.reads, 0);
    update(() => active = true);
    await tester.pump();
    expect(find.text('连接中'), findsOneWidget);
    expect(scroll.position.pixels, offset);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('tab pages load once, retain state, and disable hidden tickers', (
    tester,
  ) async {
    final fixture = ApiFixture((_) => ok([]));
    final im = TestIm(fixture.origins, 2)
      ..ready = true
      ..userId = 'self'
      ..connection = '已连接';
    addTearDown(im.dispose);
    final old = WebViewPlatform.instance;
    WebViewPlatform.instance = _HomeShellPlatform();
    addTearDown(() {
      if (old != null) WebViewPlatform.instance = old;
    });
    final app = AppController(api: fixture.api, vault: fixture.vault, im: im)
      ..authenticated = true;
    await tester.pumpWidget(
      MaterialApp(
        theme: LinkxTheme.light,
        home: HomePage(app: app),
      ),
    );
    await tester.pump();
    expect(find.byType(BusinessShellPage), findsOneWidget);
    final shell = tester.state(find.byType(BusinessShellPage));
    await tester.tap(find.byType(NavigationDestination).at(1));
    await tester.pump();
    expect(tester.state(find.byType(BusinessShellPage)), same(shell));
    await tester.tap(find.byType(NavigationDestination).at(0));
    await tester.pump();
    expect(tester.state(find.byType(BusinessShellPage)), same(shell));
    await tester.tap(find.byType(NavigationDestination).at(1));
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pumpWidget(const SizedBox());
  });
}

class _HomeShellPlatform extends WebViewPlatform {
  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) => _HomeShellController(params);
  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams params,
  ) => _HomeShellDelegate(params);
  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) => _HomeShellWidget(params);
}

class _HomeShellController extends PlatformWebViewController {
  _HomeShellController(super.params) : super.implementation();
  @override
  Future<void> setJavaScriptMode(JavaScriptMode mode) async {}
  @override
  Future<void> setBackgroundColor(Color color) async {}
  @override
  Future<void> setOnPlatformPermissionRequest(
    void Function(PlatformWebViewPermissionRequest request)?
    onPermissionRequest,
  ) async {}
  @override
  Future<void> setPlatformNavigationDelegate(
    PlatformNavigationDelegate delegate,
  ) async {}
  @override
  Future<void> addJavaScriptChannel(JavaScriptChannelParams params) async {}
  @override
  Future<void> loadRequest(LoadRequestParams params) async {}
  @override
  Future<void> runJavaScript(String javaScript) async {}
  @override
  Future<bool> canGoBack() async => false;
}

class _HomeShellDelegate extends PlatformNavigationDelegate {
  _HomeShellDelegate(super.params) : super.implementation();
  @override
  Future<void> setOnNavigationRequest(
    NavigationRequestCallback callback,
  ) async {}
  @override
  Future<void> setOnPageStarted(PageEventCallback callback) async {}
  @override
  Future<void> setOnPageFinished(PageEventCallback callback) async {}
  @override
  Future<void> setOnProgress(ProgressCallback callback) async {}
  @override
  Future<void> setOnWebResourceError(WebResourceErrorCallback callback) async {}
}

class _HomeShellWidget extends PlatformWebViewWidget {
  _HomeShellWidget(super.params) : super.implementation();
  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
