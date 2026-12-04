import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'app_controller.dart';
import 'core/app_environment.dart';
import 'core/bundled_runtime_origins.dart';
import 'core/business_api.dart';
import 'core/runtime_origins.dart';
import 'core/session_vault.dart';
import 'im/openim_service.dart';
import 'notifications/push_controller.dart';
import 'notifications/shell_push_channel.dart';
import 'remote_shell.dart' as remote_shell;
import 'theme.dart';
import 'ui/auth_page.dart';
import 'ui/client_update_host.dart';
import 'ui/home_page.dart';
import 'ui/call_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Phone stays upright. Only the live watch page turns sideways, and it
  // puts this portrait lock back when that view ends.
  if (!kIsWeb) {
    await SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.portraitUp,
    ]);
  }
  final environment = AppEnvironment.fromDefines();
  if (!kIsWeb &&
      (Platform.isAndroid || Platform.isIOS) &&
      !environment.isTest) {
    remote_shell.main();
    return;
  }
  // iOS still uses the original production bundle/APNs identity. Do not turn
  // that installation into a test client just by changing a Dart URL.
  if (environment.isTest && (kIsWeb || !Platform.isAndroid)) {
    throw UnsupportedError('独立测试环境目前仅支持 Android 安装包');
  }
  final secrets = environment.scopedStore(const PlatformSecretStore());
  final vault = SessionVault(secrets);
  final dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 12),
      receiveTimeout: const Duration(seconds: 15),
      sendTimeout: const Duration(seconds: 20),
    ),
  );
  final origins = RuntimeOrigins(
    documentUrl: environment.isTest
        ? ''
        : const String.fromEnvironment('LINKX_REMOTE_CONFIG_URL'),
    dio: dio,
    store: secrets,
    environment: environment,
    webOrigin: kIsWeb ? Uri.parse(Uri.base.origin) : null,
    bundledOrigins: environment.isTest
        ? const <Uri>[]
        : BundledRuntimeOrigins.production,
  );
  final platform = kIsWeb ? 5 : (Platform.isIOS ? 1 : 2);
  final api = BusinessApi(
    dio: dio,
    origins: origins,
    vault: vault,
    platformId: platform,
  );
  final app = AppController(
    api: api,
    vault: vault,
    im: OpenImService(origins, platform),
    pushFactory: _shellPushController,
    presentCallUi: kIsWeb,
  );
  runApp(LinkxApp(app: app, checkUpdates: !kIsWeb));
  unawaited(app.initialize());
}

PushController _shellPushController(AppController app) {
  final channel = shellPushChannel();
  return channel == null
      ? PushController(app)
      : PushController(
          app,
          channel: channel,
          android: !isIosShell,
          ios: isIosShell,
        );
}

class LinkxApp extends StatelessWidget {
  const LinkxApp({super.key, required this.app, this.checkUpdates = false});
  final AppController app;
  final bool checkUpdates;
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) {
        return MaterialApp(
          navigatorKey: app.navigatorKey,
          // A logged-out or different account must never retain the previous navigation stack.
          key: ValueKey(
            app.authenticated ? app.vault.session?.userId : 'signed-out',
          ),
          title: 'Halo',
          debugShowCheckedModeBanner: false,
          theme: LinkxTheme.light,
          locale: const Locale('zh', 'CN'),
          supportedLocales: const [Locale('zh', 'CN')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          builder: (context, child) {
            if (!app.authenticated) return child ?? const SizedBox.shrink();
            return CallOverlay(
              app: app,
              child: child ?? const SizedBox.shrink(),
            );
          },
          // Navigator builds `home` once. The shell listens itself, so leaving
          // the launch screen still replaces that route's child.
          home: _SessionShell(app: app, checkUpdates: checkUpdates),
        );
      },
    );
  }
}

class _SessionShell extends StatelessWidget {
  const _SessionShell({required this.app, required this.checkUpdates});

  final AppController app;
  final bool checkUpdates;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) {
        final page = app.initializing
            ? const _LaunchPage()
            : app.authenticated
            ? HomePage(app: app)
            : AuthPage(app: app);
        // The checker sits on the route so the dialog has a navigator. A force
        // dialog can then refuse the system back button.
        if (!checkUpdates) return page;
        return ClientUpdateHost(api: app.api, child: page);
      },
    );
  }
}

class _LaunchPage extends StatelessWidget {
  const _LaunchPage();
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.white,
    body: SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Image.asset(
                'assets/brand/halo-app-icon.png',
                width: 88,
                height: 88,
              ),
              const SizedBox(height: 32),
              const SizedBox(
                width: 100,
                child: LinearProgressIndicator(
                  minHeight: 2,
                  borderRadius: BorderRadius.all(Radius.circular(2)),
                ),
              ),
              const SizedBox(height: 18),
              const Text(
                '正在连接…',
                style: TextStyle(color: LinkxTheme.muted, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
