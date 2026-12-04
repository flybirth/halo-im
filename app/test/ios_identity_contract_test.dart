import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Halo iOS identity is independent of LINKX', () {
    final export = File('ios/ExportOptions.plist').readAsStringSync();
    final project = File('ios/Runner.xcodeproj/project.pbxproj')
        .readAsStringSync();
    final entitlements = File('ios/Runner/Runner.entitlements')
        .readAsStringSync();
    final extension = File('ios/ScreenShare/ScreenShare.entitlements')
        .readAsStringSync();
    final voip = File('../backend/config/apns_voip.php').readAsStringSync();
    final apnsCompose = File('../deploy/compose.ios-apns.yml').readAsStringSync();
    final compose = File('../deploy/compose.yml').readAsStringSync();
    expect(export, contains('<key>top.haloim.app</key>'));
    expect(export, contains('<string>halo-im-main</string>'));
    expect(export, contains('<key>top.haloim.app.ScreenShare</key>'));
    expect(export, contains('<string>halo-im-main-screen-share</string>'));
    expect(export, isNot(contains('linkx.im.main')));
    expect(project, contains('PRODUCT_BUNDLE_IDENTIFIER = top.haloim.app;'));
    expect(
      project,
      contains('PRODUCT_BUNDLE_IDENTIFIER = top.haloim.app.ScreenShare;'),
    );
    expect(project, contains('DEVELOPMENT_TEAM = 9S9BC278HN;'));
    expect(project, contains('APS_ENVIRONMENT = production;'));
    expect(project, isNot(contains('APS_ENVIRONMENT = development;')));
    expect(
      project,
      contains('PROVISIONING_PROFILE_SPECIFIER = "halo-im-main";'),
    );
    expect(
      project,
      contains('PROVISIONING_PROFILE_SPECIFIER = "halo-im-main-screen-share";'),
    );
    expect(project, isNot(contains('linkx.im.main')));
    expect(entitlements, contains('group.top.haloim.app'));
    expect(entitlements, isNot(contains('group.linkx.im.main')));
    expect(extension, contains('group.top.haloim.app'));
    expect(voip, contains("'top.haloim.app'"));
    expect(voip, isNot(contains('linkx.im.main')));
    expect(apnsCompose, contains('top.haloim.app'));
    expect(apnsCompose, isNot(contains('linkx.im.main')));
    expect(compose, contains('APNS_VOIP_BUNDLE_ID: \${APNS_VOIP_BUNDLE_ID:-top.haloim.app}'));
    expect(compose, isNot(contains('linkx.im.main')));
    final signing = Directory('ios/signing');
    if (signing.existsSync()) {
      final names = [
        for (final file in signing.listSync()) file.uri.pathSegments.last,
      ];
      expect(names, isNot(contains('linkx-im-main.mobileprovision')));
      expect(
        names,
        isNot(contains('linkx-im-main-screen-share.mobileprovision')),
      );
    }
  });
}
