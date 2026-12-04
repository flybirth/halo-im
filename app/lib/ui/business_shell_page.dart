import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

import '../app_controller.dart';
import '../core/session_vault.dart';
import 'shared.dart';

const haloShellTabs = <int, String>{
  0: 'messages',
  1: 'contact',
  2: 'discover',
  3: 'profile',
};

const haloShellPaths = <String, String>{
  'messages': '/pages/conversation/list/index',
  'contact': '/pages/contact/index/index',
  'discover': '/pages/discover/index/index',
  'profile': '/pages/profile/index/index',
};

int haloShellTabIndex(String tab) {
  for (final entry in haloShellTabs.entries) {
    if (entry.value == tab) return entry.key;
  }
  return 0;
}

class HaloShellCommands {
  Future<void> Function(Map<String, dynamic> payload)? openChat;
  Future<void> Function()? openCall;
}

Uri haloBusinessShellUri(Uri origin, String tab) {
  final path = haloShellPaths[tab] ?? haloShellPaths['contact']!;
  return Uri(
    scheme: origin.scheme,
    host: origin.host,
    port: origin.hasPort ? origin.port : null,
    path: '/',
    queryParameters: {'halo_shell': '1', 'halo_tab': tab},
    fragment: path,
  );
}

Map<String, dynamic> haloNativeSessionPayload(AuthSession session) => {
  'token': session.token,
  'refresh_token': session.refreshToken,
  'im_token': session.imToken,
  'user_id': session.userId,
  'session_id':
      '${session.data['session_id'] ?? session.data['auth_session_id'] ?? ''}',
  'access_expires_in': session.data['access_expires_in'],
  'refresh_expires_in': session.data['refresh_expires_in'],
  'user_info': session.profile,
};

String haloSessionInjection(Map<String, dynamic> session) {
  final payload = jsonEncode(session);
  return '(function(){var s=$payload;'
      'try{sessionStorage.setItem("HaloNativeShell","1");'
      'sessionStorage.setItem("HaloNativeSession",JSON.stringify(s));}catch(e){}'
      'function put(k,v){if(v===undefined||v===null||v==="")return;'
      'try{if(window.uni&&typeof uni.setStorageSync==="function")uni.setStorageSync(k,v);}catch(e){}'
      'try{localStorage.setItem(k,typeof v==="string"?v:JSON.stringify(v));}catch(e){}}'
      'put("BusinessToken",s.token);put("IMToken",s.im_token);'
      'put("IMUserID",s.user_id);put("UserId",s.user_id);'
      'put("RefreshToken",s.refresh_token);put("AuthSessionId",s.session_id);'
      'put("UserInfo",s.user_info);'
      'try{window.dispatchEvent(new CustomEvent("halo:native-session",{detail:s}));}catch(e){}})();';
}

class BusinessShellPage extends StatefulWidget {
  const BusinessShellPage({
    super.key,
    required this.app,
    required this.tab,
    this.active = true,
    this.commands,
    this.onNativeTab,
    this.onChrome,
    this.onNativeMessages,
  });
  final AppController app;
  final String tab;
  final bool active;
  final HaloShellCommands? commands;
  final ValueChanged<String>? onNativeTab;
  final ValueChanged<bool>? onChrome;
  final VoidCallback? onNativeMessages;
  @override
  State<BusinessShellPage> createState() => _BusinessShellPageState();
}

class _BusinessShellPageState extends State<BusinessShellPage> {
  late final WebViewController web;
  late final String owner;
  late final int ownerGeneration;
  String error = '';
  int progress = 100;
  bool back = false;
  bool loaded = false;
  String currentTab = '';
  Uri? loadedUri;

  bool get ownsPage =>
      mounted &&
      owner.isNotEmpty &&
      widget.app.authenticated &&
      widget.app.vault.generation == ownerGeneration &&
      widget.app.vault.session?.userId == owner;

  Uri? get origin {
    try {
      return widget.app.api.origins.api;
    } catch (_) {
      return null;
    }
  }

  bool _sameOrigin(Uri uri) {
    final selected = origin;
    if (selected == null) return false;
    final port = uri.hasPort ? uri.port : (uri.scheme == 'https' ? 443 : 80);
    final selectedPort = selected.hasPort
        ? selected.port
        : (selected.scheme == 'https' ? 443 : 80);
    return uri.scheme == selected.scheme &&
        uri.host == selected.host &&
        port == selectedPort;
  }

  @override
  void initState() {
    super.initState();
    owner = widget.app.vault.session?.userId ?? '';
    ownerGeneration = widget.app.vault.generation;
    currentTab = widget.tab;
    widget.commands?.openChat = _openNoticeChat;
    widget.commands?.openCall = _openNoticeCall;
    final params = WebViewPlatform.instance is WebKitWebViewPlatform
        ? WebKitWebViewControllerCreationParams(
            allowsInlineMediaPlayback: true,
            mediaTypesRequiringUserAction: const <PlaybackMediaTypes>{},
          )
        : const PlatformWebViewControllerCreationParams();
    web =
        WebViewController.fromPlatformCreationParams(
            params,
            onPermissionRequest: (request) {
              request.grant();
            },
          )
          ..setJavaScriptMode(JavaScriptMode.unrestricted)
          ..setBackgroundColor(Colors.white)
          ..addJavaScriptChannel('HaloShell', onMessageReceived: _onBridge)
          ..setNavigationDelegate(
            NavigationDelegate(
              onNavigationRequest: (request) {
                if (!ownsPage) return NavigationDecision.prevent;
                final uri = Uri.tryParse(request.url);
                if (uri == null) return NavigationDecision.prevent;
                if (!request.isMainFrame) return NavigationDecision.navigate;
                if (uri.scheme == 'about') return NavigationDecision.navigate;
                if (uri.scheme == 'https' &&
                    uri.userInfo.isEmpty &&
                    _sameOrigin(uri)) {
                  return NavigationDecision.navigate;
                }
                return NavigationDecision.prevent;
              },
              onProgress: (value) {
                if (ownsPage) setState(() => progress = value);
              },
              onPageStarted: (_) {
                if (ownsPage) unawaited(_injectSession());
              },
              onPageFinished: (_) {
                if (!ownsPage) return;
                unawaited(_injectSession());
                unawaited(_syncHistory());
              },
              onWebResourceError: (failure) {
                if (failure.isForMainFrame == true && ownsPage) {
                  setState(() {
                    error = '业务页加载失败，请重试';
                    progress = 100;
                  });
                }
              },
            ),
          );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_open(widget.tab));
    });
  }

  @override
  void didUpdateWidget(covariant BusinessShellPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!ownsPage) return;
    if (widget.active &&
        oldWidget.tab != widget.tab &&
        widget.tab != currentTab) {
      unawaited(_open(widget.tab, replace: loaded));
    }
  }

  Future<void> _injectSession() async {
    final session = widget.app.vault.session;
    if (!ownsPage || session == null || !session.complete) return;
    try {
      await web.runJavaScript(
        haloSessionInjection(haloNativeSessionPayload(session)),
      );
    } catch (_) {
      /* The next page-finished retry still injects. */
    }
  }

  Future<void> _syncHistory() async {
    if (!ownsPage) return;
    try {
      final canBack = await web.canGoBack();
      if (!ownsPage) return;
      setState(() {
        back = canBack;
        progress = 100;
        if (error.isNotEmpty) error = '';
      });
    } catch (_) {
      if (ownsPage) setState(() => progress = 100);
    }
  }

  Future<void> _open(String tab, {bool replace = false}) async {
    final selected = origin;
    if (!ownsPage) return;
    if (selected == null) {
      setState(() => error = '服务线路尚未就绪');
      return;
    }
    currentTab = tab;
    if (replace && loaded) {
      final path = haloShellPaths[tab] ?? haloShellPaths['contact']!;
      try {
        await web.runJavaScript(
          'try{if(window.uni&&uni.switchTab){uni.switchTab({url:${jsonEncode(path)}})}'
          'else{location.hash=${jsonEncode(path)}}}catch(e){location.hash=${jsonEncode(path)}}',
        );
      } catch (_) {
        await web.loadRequest(haloBusinessShellUri(selected, tab));
      }
      return;
    }
    final uri = haloBusinessShellUri(selected, tab);
    loadedUri = uri;
    try {
      await web.loadRequest(uri);
      if (ownsPage) {
        setState(() {
          loaded = true;
          error = '';
        });
      }
    } catch (_) {
      if (ownsPage) setState(() => error = '业务页加载失败，请重试');
    }
  }

  void _onBridge(JavaScriptMessage message) {
    if (!ownsPage) return;
    Map<String, dynamic> payload;
    try {
      final decoded = jsonDecode(message.message);
      if (decoded is! Map) return;
      payload = Map<String, dynamic>.from(decoded);
    } catch (_) {
      return;
    }
    final type = '${payload['type'] ?? ''}';
    if (type == 'nativeTab') {
      final tab = '${payload['tab'] ?? ''}';
      if (tab == 'messages') widget.onNativeMessages?.call();
      if (tab.isNotEmpty) widget.onNativeTab?.call(tab);
      return;
    }
    if (type == 'chrome') {
      widget.onChrome?.call(payload['tabBar'] == true);
      return;
    }
    if (type == 'logout') {
      unawaited(widget.app.logout());
      return;
    }
    if (type == 'phoneContacts') {
      unawaited(_sendPhoneContacts());
      return;
    }
    if (type == 'openSettings') {
      unawaited(widget.app.deviceContacts.openSystemSettings());
    }
  }

  Future<void> _sendPhoneContacts() async {
    if (!ownsPage) return;
    try {
      final snapshot = await widget.app.deviceContacts.load();
      if (!ownsPage) return;
      await _eval(
        'try{window.dispatchEvent(new CustomEvent("halo:phone-contacts",{detail:${jsonEncode(snapshot.toJson())}}))}catch(e){}',
      );
    } catch (_) {
      if (!ownsPage) return;
      await _eval(
        'try{window.dispatchEvent(new CustomEvent("halo:phone-contacts",{detail:${jsonEncode({'granted': false, 'status': 'failed', 'contacts': []})}}))}catch(e){}',
      );
    }
  }

  Future<void> _openNoticeChat(Map<String, dynamic> payload) {
    return _eval(
      'try{window.dispatchEvent(new CustomEvent("halo:open-chat",{detail:${jsonEncode(payload)}}))}catch(e){}',
    );
  }

  Future<void> _openNoticeCall() {
    return _eval(
      'try{window.dispatchEvent(new CustomEvent("halo:open-call"))}catch(e){}',
    );
  }

  Future<void> _eval(String javaScript) async {
    if (!ownsPage) return;
    try {
      await web.runJavaScript(javaScript);
    } catch (_) {
      /* The next page-finished retry still injects. */
    }
  }

  @override
  void dispose() {
    if (identical(widget.commands?.openChat, _openNoticeChat)) {
      widget.commands?.openChat = null;
      widget.commands?.openCall = null;
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final selected = origin;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || !ownsPage) return;
        try {
          if (await web.canGoBack()) {
            await web.goBack();
            return;
          }
        } catch (_) {
          /* Fall through to the messages tab. */
        }
        widget.onNativeMessages?.call();
      },
      child: ColoredBox(
        color: Colors.white,
        child: SafeArea(
          bottom: false,
          child: selected == null
              ? const StateMessage('服务线路尚未就绪')
              : Column(
                  children: [
                    if (progress < 100)
                      LinearProgressIndicator(value: progress / 100),
                    Expanded(
                      child: Stack(
                        children: [
                          WebViewWidget(controller: web),
                          if (error.isNotEmpty)
                            ColoredBox(
                              color: Theme.of(context).scaffoldBackgroundColor,
                              child: StateMessage(
                                error,
                                retry: () => _open(currentTab),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}
