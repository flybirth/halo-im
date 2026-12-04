import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/core/app_version.dart';

void main() {
  test('default version matches pubspec and all user-facing reporting', () {
    final yaml = File('pubspec.yaml').readAsStringSync();
    final version = RegExp(
      r'^version:\s+(\S+)',
      multiLine: true,
    ).firstMatch(yaml)!.group(1)!;
    const injectedName = String.fromEnvironment('FLUTTER_BUILD_NAME');
    if (injectedName.isEmpty) {
      expect('${AppVersion.name}+${AppVersion.build}', version);
    } else {
      expect(AppVersion.name, injectedName);
      expect(
        AppVersion.build,
        const String.fromEnvironment('FLUTTER_BUILD_NUMBER'),
      );
    }
    expect(AppVersion.reporting, '${AppVersion.name}-flutter');
    expect(AppVersion.label, '版本 ${AppVersion.name}');
  });
}
