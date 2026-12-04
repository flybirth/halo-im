import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/contacts/device_contacts.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/theme.dart';
import 'package:linkx_flutter/ui/business_shell_page.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:webview_flutter/webview_flutter.dart';
// ignore: depend_on_referenced_packages
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import 'support/fakes.dart';

class ShellFixture extends WebViewPlatform {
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
  ) => TestShellWidget(params);
}

class TestController extends PlatformWebViewController {
  TestController(super.params) : super.implementation();
  final requests = <Uri>[];
  final scripts = <String>[];
  final channels = <String, void Function(JavaScriptMessage)>{};
  Future<bool> Function() back = () async => false;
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
  Future<void> addJavaScriptChannel(JavaScriptChannelParams params) async {
    channels[params.name] = params.onMessageReceived;
  }

  @override
  Future<void> loadRequest(LoadRequestParams params) async {
    requests.add(params.uri);
  }

  @override
  Future<void> runJavaScript(String javaScript) async {
    scripts.add(javaScript);
  }

  @override
  Future<bool> canGoBack() => back();
  @override
  Future<void> goBack() async {}
}

class TestDelegate extends PlatformNavigationDelegate {
  TestDelegate(super.params) : super.implementation();
  NavigationRequestCallback? navigation;
  late PageEventCallback started, finished;
  @override
  Future<void> setOnNavigationRequest(
    NavigationRequestCallback callback,
  ) async {
    navigation = callback;
  }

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

class TestShellWidget extends PlatformWebViewWidget {
  TestShellWidget(super.params) : super.implementation();
  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

void main() {
  test('business shell uri stays on the selected origin hash route', () {
    final uri = haloBusinessShellUri(
      Uri.parse('https://im.example.test'),
      'discover',
    );
    expect(uri.origin, 'https://im.example.test');
    expect(uri.queryParameters['halo_shell'], '1');
    expect(uri.queryParameters['halo_tab'], 'discover');
    expect(uri.fragment, '/pages/discover/index/index');
  });

  test('messages tab uses leftover conversation list', () {
    final uri = haloBusinessShellUri(
      Uri.parse('https://im.example.test'),
      'messages',
    );
    expect(uri.queryParameters['halo_tab'], 'messages');
    expect(uri.fragment, '/pages/conversation/list/index');
  });

  test('session injection writes leftover uni storage keys', () {
    final script = haloSessionInjection(
      haloNativeSessionPayload(session(token: 'biz-token', user: 'user-a')),
    );
    expect(script, contains('BusinessToken'));
    expect(script, contains('biz-token'));
    expect(script, contains('IMUserID'));
    expect(script, contains('user-a'));
    expect(script, contains('HaloNativeShell'));
  });

  Future<
    ({
      ApiFixture api,
      OpenImService im,
      AppController app,
      ShellFixture browser,
      List<bool> openedSettings,
    })
  >
  mount(
    WidgetTester tester, {
    String tab = 'contact',
    HaloShellCommands? commands,
    DeviceContactsBook? deviceContacts,
  }) async {
    final api = ApiFixture((_) => ok())..vault.session = session();
    await api.vault.save(session());
    final im = OpenImService(api.origins, 2)
      ..userId = 'user-a'
      ..ready = true
      ..connection = '已连接';
    final openedSettings = <bool>[];
    final app =
        AppController(
            api: api.api,
            vault: api.vault,
            im: im,
            deviceContacts:
                deviceContacts ??
                DeviceContactsBook(
                  requestPermission: () async => PermissionStatus.granted,
                  readContacts: () async => const [
                    DeviceContact(name: '张三', phones: ['13800000000']),
                  ],
                  openSettings: () async {
                    openedSettings.add(true);
                    return true;
                  },
                ),
          )
          ..authenticated = true
          ..initializing = false;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      im.sdk.channel,
      (call) async {
        if (call.method == 'getMultipleConversation') {
          return jsonEncode([
            {
              'conversationID': 'si_user-b',
              'userID': 'user-b',
              'conversationType': 1,
              'showName': '小小',
            },
          ]);
        }
        if (call.method == 'getOneConversation') {
          final source = (call.arguments as Map)['sourceID'] as String;
          return jsonEncode({
            'conversationID': 'si_$source',
            'userID': source,
            'conversationType': 1,
            'showName': source,
          });
        }
        if (call.method == 'getAdvancedHistoryMessageList') {
          return jsonEncode({'errCode': 0, 'isEnd': true, 'messageList': []});
        }
        return null;
      },
    );
    final old = WebViewPlatform.instance, browser = ShellFixture();
    WebViewPlatform.instance = browser;
    addTearDown(() {
      if (old != null) WebViewPlatform.instance = old;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        im.sdk.channel,
        null,
      );
      app.calls.dispose();
      im.dispose();
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: LinkxTheme.light,
        home: Scaffold(
          body: BusinessShellPage(app: app, tab: tab, commands: commands),
        ),
      ),
    );
    await tester.pump();
    return (
      api: api,
      im: im,
      app: app,
      browser: browser,
      openedSettings: openedSettings,
    );
  }

  testWidgets(
    'loads the leftover contact route and injects the native session',
    (tester) async {
      final state = await mount(tester);
      expect(state.browser.controller.requests, isNotEmpty);
      final uri = state.browser.controller.requests.first;
      expect(uri.queryParameters['halo_shell'], '1');
      expect(uri.queryParameters['halo_tab'], 'contact');
      expect(uri.fragment, '/pages/contact/index/index');
      state.browser.delegate.started('$uri');
      await tester.pump();
      expect(
        state.browser.controller.scripts.join(),
        contains('BusinessToken'),
      );
      expect(
        state.browser.controller.channels.containsKey('HaloShell'),
        isTrue,
      );
    },
  );

  testWidgets('blocks a different origin from the business webview', (
    tester,
  ) async {
    final state = await mount(tester);
    final decision = await state.browser.delegate.navigation!(
      const NavigationRequest(
        url: 'https://evil.example/phish',
        isMainFrame: true,
      ),
    );
    expect(decision, NavigationDecision.prevent);
    final allowed = await state.browser.delegate.navigation!(
      const NavigationRequest(
        url: 'https://im.example.test/?halo_shell=1',
        isMainFrame: true,
      ),
    );
    expect(allowed, NavigationDecision.navigate);
  });

  testWidgets('updating the shell tab switches the leftover hash', (
    tester,
  ) async {
    final api = ApiFixture((_) => ok())..vault.session = session();
    await api.vault.save(session());
    final im = OpenImService(api.origins, 2)
      ..userId = 'user-a'
      ..ready = true;
    final app = AppController(api: api.api, vault: api.vault, im: im)
      ..authenticated = true
      ..initializing = false;
    final old = WebViewPlatform.instance, browser = ShellFixture();
    WebViewPlatform.instance = browser;
    addTearDown(() {
      if (old != null) WebViewPlatform.instance = old;
      app.calls.dispose();
      im.dispose();
    });
    var tab = 'contact';
    late StateSetter update;
    await tester.pumpWidget(
      MaterialApp(
        theme: LinkxTheme.light,
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return BusinessShellPage(app: app, tab: tab);
            },
          ),
        ),
      ),
    );
    await tester.pump();
    expect(
      browser.controller.requests.first.fragment,
      '/pages/contact/index/index',
    );
    update(() => tab = 'discover');
    await tester.pump();
    expect(
      '${browser.controller.scripts.join()} ${browser.controller.requests.map((uri) => uri.fragment).join()}',
      contains('/pages/discover/index/index'),
    );
  });

  testWidgets('notice commands inject leftover chat and call events', (
    tester,
  ) async {
    final commands = HaloShellCommands();
    final state = await mount(tester, tab: 'messages', commands: commands);
    await commands.openChat?.call({'userID': 'user-b'});
    await commands.openCall?.call();
    expect(state.browser.controller.scripts.join(), contains('halo:open-chat'));
    expect(state.browser.controller.scripts.join(), contains('halo:open-call'));
  });

  testWidgets('phoneContacts bridge injects the native address book', (
    tester,
  ) async {
    final state = await mount(tester);
    state.browser.controller.channels['HaloShell']!(
      JavaScriptMessage(message: jsonEncode({'type': 'phoneContacts'})),
    );
    await tester.pump();
    expect(
      state.browser.controller.scripts.join(),
      contains('halo:phone-contacts'),
    );
    expect(state.browser.controller.scripts.join(), contains('13800000000'));
    expect(state.browser.controller.scripts.join(), contains('张三'));
  });

  testWidgets('denied contacts still notify leftover H5', (tester) async {
    final state = await mount(
      tester,
      deviceContacts: DeviceContactsBook(
        requestPermission: () async => PermissionStatus.denied,
        readContacts: () async =>
            throw StateError('denied contacts must not be read'),
      ),
    );
    state.browser.controller.channels['HaloShell']!(
      JavaScriptMessage(message: jsonEncode({'type': 'phoneContacts'})),
    );
    await tester.pump();
    expect(
      state.browser.controller.scripts.join(),
      contains('"granted":false'),
    );
    expect(state.browser.controller.scripts.join(), contains('denied'));
  });

  testWidgets('openSettings asks the system settings page', (tester) async {
    final state = await mount(tester);
    state.browser.controller.channels['HaloShell']!(
      JavaScriptMessage(message: jsonEncode({'type': 'openSettings'})),
    );
    await tester.pump();
    expect(state.openedSettings, [true]);
  });
}
