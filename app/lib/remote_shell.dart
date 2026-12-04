import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

import 'core/bundled_runtime_origins.dart';
import 'core/runtime_origins.dart';
import 'core/session_vault.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    const MaterialApp(
      title: 'Halo',
      debugShowCheckedModeBanner: false,
      home: RemoteShell(),
    ),
  );
}

class RemoteShell extends StatefulWidget {
  const RemoteShell({super.key});

  @override
  State<RemoteShell> createState() => _RemoteShellState();
}

class _RemoteShellState extends State<RemoteShell> {
  final _dio = Dio();
  static const _push = MethodChannel('linkx/push');
  static const _callAudio = MethodChannel('linkx/call_audio');
  static const _callKit = MethodChannel('linkx/callkit');
  static const _media = MethodChannel('linkx/media');
  static const _screenAwake = MethodChannel('linkx/screen-awake');
  late final _origins = RuntimeOrigins(
    documentUrl: const String.fromEnvironment(
      'LINKX_REMOTE_CONFIG_URL',
      defaultValue:
          'https://haloim-cfg-1467009550.cos.ap-singapore.myqcloud.com/ga.json',
    ),
    dio: _dio,
    store: const PlatformSecretStore(),
    bundledOrigins: BundledRuntimeOrigins.production,
  );
  WebViewController? _web;
  Timer? _pageDeadline;
  bool _loading = true;
  bool _failed = false;
  int _attempt = 0;
  String _pushNonce = '';
  Future<void> _pushQueue = Future.value();

  @override
  void initState() {
    super.initState();
    _push.setMethodCallHandler(_pushEvent);
    unawaited(_load());
  }

  @override
  void dispose() {
    _attempt++;
    _push.setMethodCallHandler(null);
    unawaited(_callAudio.invokeMethod<void>('stop').catchError((Object _) {}));
    _resetPageMedia();
    _pageDeadline?.cancel();
    _dio.close(force: true);
    super.dispose();
  }

  bool _isCurrent(int attempt) => mounted && attempt == _attempt;

  Future<void> _load({bool skipCurrent = false}) async {
    final attempt = ++_attempt;
    _pushNonce = '';
    _resetPageMedia();
    _pageDeadline?.cancel();
    if (skipCurrent) _origins.dropCurrent();
    setState(() {
      _web = null;
      _loading = true;
      _failed = false;
    });
    try {
      final origin = await _origins.initialize();
      if (!_isCurrent(attempt)) return;
      final entry = origin.resolve('/');
      late final WebViewController web;
      final params = Platform.isIOS
          ? WebKitWebViewControllerCreationParams(
              allowsInlineMediaPlayback: true,
              mediaTypesRequiringUserAction: const <PlaybackMediaTypes>{},
            )
          : const PlatformWebViewControllerCreationParams();
      web = WebViewController.fromPlatformCreationParams(
        params,
        onPermissionRequest: Platform.isIOS
            ? null // WebKit prompts for the requesting security origin.
            : (request) =>
                  unawaited(_requestMedia(web, entry, attempt, request)),
      );
      final platform = web.platform;
      if (platform is AndroidWebViewController) {
        await platform.setOnShowFileSelector(
          (request) => _pickImage(web, entry, attempt, request),
        );
      }
      await web.setJavaScriptMode(JavaScriptMode.unrestricted);
      await web.addJavaScriptChannel(
        'HaloPush',
        onMessageReceived: (message) {
          _pushQueue = _pushQueue.then(
            (_) => _handlePush(web, entry, attempt, message.message),
          );
        },
      );
      await web.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            final target = Uri.tryParse(request.url);
            return target != null &&
                    target.scheme == 'https' &&
                    target.userInfo.isEmpty &&
                    target.origin == origin.origin
                ? NavigationDecision.navigate
                : NavigationDecision.prevent;
          },
          onPageStarted: (_) {
            if (_isCurrent(attempt)) {
              _pushNonce = '';
              _resetPageMedia();
              unawaited(
                _callAudio.invokeMethod<void>('stop').catchError((Object _) {}),
              );
            }
          },
          onPageFinished: (_) {
            if (!_isCurrent(attempt)) return;
            _pageDeadline?.cancel();
            if (_loading) setState(() => _loading = false);
            unawaited(_connectPush(web, entry, attempt));
          },
          onWebResourceError: (error) {
            if (error.isForMainFrame == true) _showFailure(attempt);
          },
          onHttpError: (error) {
            if (error.request?.uri == entry) _showFailure(attempt);
          },
        ),
      );
      if (!_isCurrent(attempt)) return;
      setState(() => _web = web);
      _pageDeadline = Timer(
        const Duration(seconds: 30),
        () => _showFailure(attempt),
      );
      await web.loadRequest(entry);
    } catch (_) {
      _showFailure(attempt);
    }
  }

  Future<bool> _isSelectedPage(
    WebViewController web,
    Uri entry,
    int attempt,
  ) async {
    if (!_isCurrent(attempt) || !identical(web, _web)) return false;
    final current = Uri.tryParse(await web.currentUrl() ?? '');
    return _isCurrent(attempt) &&
        current != null &&
        current.scheme == 'https' &&
        current.origin == entry.origin &&
        current.path.startsWith(entry.path);
  }

  Future<List<String>> _pickImage(
    WebViewController web,
    Uri entry,
    int attempt,
    FileSelectorParams request,
  ) async {
    if (request.mode != FileSelectorMode.open ||
        request.acceptTypes.isEmpty ||
        !request.acceptTypes.every(
          (value) => value.trim().toLowerCase().startsWith('image/'),
        )) {
      return const [];
    }
    try {
      if (!await _isSelectedPage(web, entry, attempt)) return const [];
      final file = await ImagePicker().pickImage(
        source: request.isCaptureEnabled
            ? ImageSource.camera
            : ImageSource.gallery,
      );
      if (file == null || !await _isSelectedPage(web, entry, attempt)) {
        return const [];
      }
      return [Uri.file(file.path).toString()];
    } catch (_) {
      return const [];
    }
  }

  Future<void> _requestMedia(
    WebViewController web,
    Uri entry,
    int attempt,
    WebViewPermissionRequest request,
  ) async {
    try {
      final permissions = <Permission>[];
      for (final type in request.types) {
        switch (type) {
          case WebViewPermissionResourceType.camera:
            permissions.add(Permission.camera);
          case WebViewPermissionResourceType.microphone:
            permissions.add(Permission.microphone);
          default:
            await request.deny();
            return;
        }
      }
      if (permissions.isNotEmpty &&
          await _isSelectedPage(web, entry, attempt)) {
        final statuses = await permissions.request();
        if (permissions.every(
              (permission) => statuses[permission]?.isGranted == true,
            ) &&
            await _isSelectedPage(web, entry, attempt)) {
          await request.grant();
          return;
        }
      }
    } catch (_) {}
    await request.deny();
  }

  Future<void> _connectPush(
    WebViewController web,
    Uri entry,
    int attempt,
  ) async {
    try {
      if (!await _isSelectedPage(web, entry, attempt) ||
          _pushNonce.isNotEmpty) {
        return;
      }
      final random = Random.secure();
      _pushNonce = base64UrlEncode(
        List.generate(32, (_) => random.nextInt(256)),
      );
      await web.runJavaScript(
        'window.haloPushConnect?.(${jsonEncode(_pushNonce)})',
      );
    } catch (_) {}
  }

  Future<void> _handlePush(
    WebViewController web,
    Uri entry,
    int attempt,
    String raw,
  ) async {
    if (raw.length > 32768) return;
    try {
      final request = jsonDecode(raw);
      if (request is! Map || request['id'] is! int) return;
      final nonce = _pushNonce;
      if (nonce.isEmpty ||
          request['nonce'] != nonce ||
          !await _isSelectedPage(web, entry, attempt) ||
          _pushNonce != nonce) {
        return;
      }
      Map<String, dynamic> reply;
      try {
        final value = await _callPush(
          request['method'],
          request['args'],
          entry,
        );
        reply = {'ok': true, 'value': value};
      } catch (_) {
        reply = {'ok': false};
      }
      if (_pushNonce != nonce || !await _isSelectedPage(web, entry, attempt)) {
        return;
      }
      await web.runJavaScript(
        'window.haloPushReply?.(${jsonEncode(nonce)},${request['id']},${jsonEncode(reply)})',
      );
    } catch (_) {}
  }

  Future<dynamic> _callPush(dynamic method, dynamic args, Uri entry) async {
    if (Platform.isIOS && method is String && method.startsWith('callKit.')) {
      final operation = method.substring('callKit.'.length);
      if (!const {
        'configure',
        'status',
        'ack',
        'incoming',
        'outgoing',
        'connected',
        'media',
        'reapply',
        'controls',
        'end',
        'stop',
      }.contains(operation)) {
        throw const FormatException('Invalid CallKit method');
      }
      if (operation == 'media') {
        return _callKit.invokeMethod<void>('media', {
          'provider': 'web',
          'ready': args is Map && args['ready'] == true,
        });
      }
      return _callKit.invokeMethod<dynamic>(operation, args);
    }
    switch (method) {
      case 'requestNotificationPermission':
        await Permission.notification.request();
        return null;
      case 'callRing':
        return _callAudio.invokeMethod<void>('ring', args == true);
      case 'callRingback':
        return _callAudio.invokeMethod<void>('ringback', args == true);
      case 'callAudioStop':
        return _callAudio.invokeMethod<void>('stop');
      case 'keepScreenOn':
        return _screenAwake.invokeMethod<void>('keepScreenOn', {
          'on': args is Map && args['on'] == true,
        });
      case 'liveSpeaker':
        return _media.invokeMethod<void>('liveSpeaker', {
          'locked': args == true,
        });
      case 'shellSpeaker':
        if (args != null && args is! bool) {
          throw const FormatException('Invalid speaker route');
        }
        return _media.invokeMethod<void>('shellSpeaker', args);
      case 'shellScreenStart':
        return _media.invokeMethod<int>('shellScreenStart');
      case 'shellScreenFrame':
      case 'shellScreenStop':
        if (args is! int || args < 1) {
          throw const FormatException('Invalid capture session');
        }
        return _media.invokeMethod<dynamic>(method as String, args);
      case 'notifyMessage':
        // Older cached H5 builds may still request a foreground banner.
        return null;
      case 'register':
        if (!Platform.isIOS ||
            args is! Map ||
            args['user_id'] is! String ||
            (args['user_id'] as String).isEmpty) {
          throw const FormatException('Invalid APNs binding');
        }
        return _push.invokeMethod<void>('register', args);
      case 'configure':
        if (!Platform.isAndroid ||
            args is! Map ||
            ['token', 'user_id', 'device_id'].any(
              (key) =>
                  args[key] is! String ||
                  (args[key] as String).isEmpty ||
                  (args[key] as String).length > 8192,
            )) {
          throw const FormatException('Invalid push binding');
        }
        return _push.invokeMethod<void>('configure', {
          'gateway': entry
              .replace(scheme: 'wss', path: '/android-push/ws')
              .toString(),
          'token': args['token'],
          'user_id': args['user_id'],
          'device_id': args['device_id'],
        });
      case 'status':
      case 'stop':
      case 'clearCall':
      case 'ackPending':
      case 'setBadge':
      case 'setOpenConversation':
      case 'clearConversationNotification':
        return _push.invokeMethod<dynamic>(method as String, args);
      default:
        throw const FormatException('Invalid push method');
    }
  }

  void _resetPageMedia() {
    for (final method in ['shellScreenStop', 'shellSpeaker']) {
      unawaited(_media.invokeMethod<void>(method).catchError((Object _) {}));
    }
    unawaited(
      _media
          .invokeMethod<void>('liveSpeaker', {'locked': false})
          .catchError((Object _) {}),
    );
    unawaited(
      _screenAwake
          .invokeMethod<void>('keepScreenOn', {'on': false})
          .catchError((Object _) {}),
    );
  }

  Future<void> _pushEvent(MethodCall call) async {
    final web = _web;
    final nonce = _pushNonce;
    if (web == null ||
        nonce.isEmpty ||
        !const {
          'pending',
          'token',
          'call_event',
          'callKit.changed',
        }.contains(call.method)) {
      return;
    }
    try {
      final event = jsonEncode({'method': call.method});
      await web.runJavaScript(
        'if(window.haloPushKey?.()===${jsonEncode(nonce)})'
        'window.haloPushEvent?.(${jsonEncode(event)})',
      );
    } catch (_) {}
  }

  void _showFailure(int attempt) {
    if (!_isCurrent(attempt)) return;
    _attempt++;
    _pushNonce = '';
    _resetPageMedia();
    _pageDeadline?.cancel();
    setState(() {
      _web = null;
      _loading = false;
      _failed = true;
    });
  }

  Future<void> _goBack() async {
    final web = _web;
    if (web != null && await web.canGoBack()) {
      if (mounted && identical(_web, web)) await web.goBack();
    } else if (mounted && identical(_web, web)) {
      await SystemNavigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final web = _web;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_goBack());
      },
      child: Scaffold(
        body: SafeArea(
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (web != null) WebViewWidget(controller: web),
              if (_loading)
                const ColoredBox(
                  color: Colors.white,
                  child: Center(child: CircularProgressIndicator()),
                ),
              if (_failed)
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('暂时无法打开 Halo'),
                      TextButton(
                        onPressed: () => unawaited(_load(skipCurrent: true)),
                        child: const Text('重试'),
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
