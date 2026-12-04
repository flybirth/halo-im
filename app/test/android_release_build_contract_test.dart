import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final gradle = File('android/app/build.gradle.kts').readAsStringSync();
  final normalized = gradle.replaceAll(RegExp(r'\s+'), ' ');

  test('production routing contains no credentials or diagnostic flags', () {
    final config = jsonDecode(
      File('config/android-production.json').readAsStringSync(),
    );
    expect(config, {
      'LINKX_ENVIRONMENT': 'production',
      'LINKX_ANDROID_PRODUCTION_RELEASE': 'true',
      'LINKX_REMOTE_CONFIG_URL':
          'https://haloim-cfg-1467009550.cos.ap-singapore.myqcloud.com/ga.json',
    });
  });

  test('legacy production identity requires an explicit release opt-in', () {
    expect(
      normalized,
      contains(
        'when (linkxDefines["LINKX_ANDROID_PRODUCTION_RELEASE"] ?: "false")',
      ),
    );
    expect(normalized, contains('linkxProductionRelease -> "top.haloim.app"'));
    expect(
      normalized,
      contains('Production distribution requires a release build'),
    );
    expect(
      normalized,
      contains(
        'Production distribution requires the normal production entrypoint',
      ),
    );
    expect(normalized, contains('Unexpected production distribution define'));
  });

  test(
    'signing reads process environment only and never falls back to debug',
    () {
      for (final name in [
        'HALO_ANDROID_KEYSTORE',
        'HALO_ANDROID_KEY_ALIAS',
        'HALO_ANDROID_STORE_PASSWORD',
        'HALO_ANDROID_KEY_PASSWORD',
      ]) {
        expect(gradle, contains('linkxSigningValue("$name")'));
      }
      expect(gradle, contains('providers.environmentVariable(name)'));
      expect(gradle, isNot(contains('key.properties')));
      expect(gradle, isNot(contains('signingConfigs.getByName("debug")')));
      expect(
        gradle,
        contains('signingConfig = signingConfigs.getByName("linkxProduction")'),
      );
      expect(gradle, contains('isDebuggable = false'));
      expect(gradle, contains('isMinifyEnabled = true'));
      expect(gradle, contains('isShrinkResources = true'));
    },
  );

  test('minified releases retain Tencent JNI and reflection entrypoints', () {
    final rules = File('android/app/proguard-rules.pro').readAsStringSync();
    expect(gradle, contains('proguardFiles("proguard-rules.pro")'));
    expect(rules, contains('-keep class com.tencent.** { *; }'));
    expect(rules, isNot(contains('-dontshrink')));
    expect(rules, isNot(contains('-dontobfuscate')));
  });
}
