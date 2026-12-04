import 'session_vault.dart';

/// Business deployment identity; independent from Apple's APNs environment.
/// Android reads these same dart-defines before selecting the application ID.
class AppEnvironment {
  const AppEnvironment.production() : name = 'production', testOrigin = null;

  AppEnvironment._test(this.testOrigin) : name = 'test';

  factory AppEnvironment.fromDefines({
    String name = const String.fromEnvironment(
      'LINKX_ENVIRONMENT',
      defaultValue: 'production',
    ),
    String testOrigin = const String.fromEnvironment('LINKX_TEST_ORIGIN'),
  }) {
    if (name == 'production' && testOrigin.isEmpty) {
      return const AppEnvironment.production();
    }
    if (name != 'test' || testOrigin != 'https://test.linkx.buzz') {
      throw const FormatException('应用环境配置不匹配，已停止连接');
    }
    return AppEnvironment._test(Uri.parse(testOrigin));
  }

  final String name;
  final Uri? testOrigin;
  bool get isTest => name == 'test';

  /// Keep old production keys untouched. Test never imports existing sessions,
  /// installation IDs, route caches or browser history from an older build.
  SecretStore scopedStore(SecretStore store) =>
      isTest ? _EnvironmentStore(store, 'linkx_test_v1:') : store;

  bool allowsOrigin(Uri uri) => !isTest || uri == testOrigin;

  bool allowsPushGateway(Uri uri) =>
      !isTest ||
      (uri.scheme == 'wss' &&
          uri.host == testOrigin!.host &&
          (!uri.hasPort || uri.port == 443) &&
          uri.userInfo.isEmpty &&
          !uri.hasQuery &&
          !uri.hasFragment);
}

class _EnvironmentStore implements SecretStore {
  _EnvironmentStore(this.store, this.prefix);
  final SecretStore store;
  final String prefix;

  @override
  Future<String?> read(String key) => store.read('$prefix$key');
  @override
  Future<void> write(String key, String value) =>
      store.write('$prefix$key', value);
  @override
  Future<void> delete(String key) => store.delete('$prefix$key');
}
