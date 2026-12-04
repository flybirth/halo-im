// Product-facing naming and native notification contracts. No device changes.
// Run: node --test tool/check_product_identity.mjs
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

const read = (path) => readFileSync(new URL(`../${path}`, import.meta.url), 'utf8');
const native = 'android/app/src/main/kotlin/buzz/linkx/linkx_flutter/';

test('Android and iOS expose the exact product name without preview suffixes', () => {
  assert.match(read('android/app/src/main/res/values/strings.xml'), /<string name="app_name">Halo<\/string>/);
  assert.match(read('android/app/src/main/AndroidManifest.xml'), /android:label="@string\/app_name"/);
  const plist = read('ios/Runner/Info.plist');
  for (const key of ['CFBundleDisplayName', 'CFBundleName']) {
    assert.match(plist, new RegExp(`<key>${key}</key>\\s*<string>Halo</string>`));
  }
  assert.match(read('lib/main.dart'), /title: 'Halo'/);
  assert.match(read('ios/ScreenShare/Info.plist'), /<key>CFBundleDisplayName<\/key><string>Halo 屏幕共享<\/string>/);
});

test('native call and screen sharing surfaces preserve user-visible product naming', () => {
  const callkit = read('ios/Runner/LinkxCallKit.swift');
  assert.match(callkit, /CXProviderConfiguration\(localizedName: "Halo"\)/);
  assert.match(callkit, /value\.localizedCallerName = name\.isEmpty \? "Halo 来电" : name/);
  assert.match(read(`${native}LinkxCallService.kt`), /setContentTitle\("Halo 通话进行中"\)/);
  assert.match(read(`${native}LinkxScreenService.kt`), /setContentTitle\("Halo 正在共享屏幕"\)/);
});

test('notification channel identity and required foreground notification are preserved', () => {
  const push = read(`${native}LinkxPush.kt`);
  assert.match(push, /NotificationChannel\("linkx_connection", "消息通知服务"/);
  assert.match(push, /startForeground\(7100, builder\("linkx_connection"\)/);
  assert.match(push, /setContentTitle\("Halo"\)\.setContentText\("接收新消息和来电通知"\)/);
  assert.match(push, /\.setOngoing\(true\)/);
  assert.match(push, /event\.optString\("title", "Halo"\)/);
});

test('user-facing entry pages do not display internal rollout or migration guidance', () => {
  for (const path of ['auth_page.dart', 'account_page.dart', 'meeting_pages.dart', 'live_pages.dart']) {
    assert.doesNotMatch(read(`lib/ui/${path}`), /体验版|开发预览版|真机验收|WGT 更新|沿用后台配置|按旧版要求/, path);
  }
  assert.doesNotMatch(read('lib/core/runtime_origins.dart'), /使用配置完整的测试包|线路文档未提供/);
});

test('about, feedback and both push platforms share the current build version', () => {
  const version = /^version:\s*([^+\s]+)\+(\S+)/m.exec(read('pubspec.yaml'));
  assert.ok(version);
  const appVersion = read('lib/core/app_version.dart');
  const defaultName = /static const name = String\.fromEnvironment\(\s*'FLUTTER_BUILD_NAME',\s*defaultValue:\s*'([^']+)'/.exec(appVersion)?.[1];
  const defaultBuild = /static const build = String\.fromEnvironment\(\s*'FLUTTER_BUILD_NUMBER',\s*defaultValue:\s*'([^']+)'/.exec(appVersion)?.[1];
  assert.equal(defaultName, version[1], 'unit-test fallback name must match pubspec');
  assert.equal(defaultBuild, version[2], 'unit-test fallback build must match pubspec');
  assert.match(appVersion, /static const reporting = '\$name-flutter'/);
  assert.match(appVersion, /static const label = '版本 \$name'/);
  const account = read('lib/ui/account_page.dart');
  assert.match(account, /import '\.\.\/core\/app_version\.dart'/);
  assert.match(account, /versionLabel:\s*AppVersion\.label/);
  assert.match(account, /'app_version':\s*AppVersion\.reporting/);
  assert.doesNotMatch(account, /'app_version':\s*'/);
  const push = read('lib/notifications/push_controller.dart');
  assert.match(push, /import '\.\.\/core\/app_version\.dart'/);
  assert.equal(
    [...push.matchAll(/'app_version':\s*AppVersion\.reporting/g)].length,
    2,
    'iOS and Android push registrations must report the injected build version',
  );
  assert.doesNotMatch(push, /'app_version':\s*'/);
});

test('Android no-backup policy also covers modern device transfer', () => {
  const manifest = read('android/app/src/main/AndroidManifest.xml');
  assert.match(manifest, /android:allowBackup="false"/);
  assert.match(manifest, /android:fullBackupContent="false"/);
  assert.match(manifest, /android:dataExtractionRules="@xml\/data_extraction_rules"/);
  const rules = read('android/app/src/main/res/xml/data_extraction_rules.xml');
  for (const type of ['cloud-backup', 'device-transfer']) {
    const section = new RegExp(`<${type}>([\\s\\S]*?)<\\/${type}>`).exec(rules)?.[1];
    assert.ok(section);
    assert.doesNotMatch(section, /<include\b/);
    for (const domain of ['root', 'file', 'database', 'sharedpref', 'external', 'device_root', 'device_file', 'device_database', 'device_sharedpref']) {
      assert.ok(section.includes(`<exclude domain="${domain}" path="." />`));
    }
  }
});
