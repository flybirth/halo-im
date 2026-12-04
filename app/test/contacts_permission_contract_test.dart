import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Android, iOS and pubspec declare contacts read access', () {
    final android = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    final plist = File('ios/Runner/Info.plist').readAsStringSync();
    final podfile = File('ios/Podfile').readAsStringSync();
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(
      android,
      contains(
        '<uses-permission android:name="android.permission.READ_CONTACTS" />',
      ),
    );
    expect(plist, contains('<key>NSContactsUsageDescription</key>'));
    expect(plist, contains('用于读取手机通讯录'));
    expect(podfile, contains("'PERMISSION_CONTACTS=1'"));
    expect(pubspec, contains('flutter_contacts:'));
  });
}
