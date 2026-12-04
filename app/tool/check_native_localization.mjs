// Native source contracts only. OEM permission dialogs and iOS system sheets
// still need device verification; these checks never request/grant permissions.
// Run: node --test tool/check_native_localization.mjs
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

const read = (path) => readFileSync(new URL(`../${path}`, import.meta.url), 'utf8');
const android = 'android/app/src/main/';
const kotlin = `${android}kotlin/buzz/linkx/linkx_flutter/`;

test('Android declares Chinese without advertising untranslated English', () => {
  assert.match(read(`${android}AndroidManifest.xml`), /android:localeConfig="@xml\/locales_config"/);
  const locales = [...read(`${android}res/xml/locales_config.xml`).matchAll(/<locale android:name="([^"]+)"/g)];
  assert.deepEqual(locales.map((match) => match[1]), ['zh-CN']);
});

test('Android native locale is app-scoped and initialized before the Flutter activity', () => {
  const locale = read(`${kotlin}LinkxLocale.kt`);
  assert.match(locale, /Build\.VERSION\.SDK_INT < Build\.VERSION_CODES\.TIRAMISU\) return/);
  assert.match(locale, /manager\.applicationLocales != chinese/);
  assert.match(locale, /manager\.applicationLocales = chinese/);
  assert.match(locale, /Configuration\(base\.resources\.configuration\)/);
  assert.match(locale, /base\.createConfigurationContext\(configuration\)/);
  assert.doesNotMatch(locale, /Locale\.setDefault|Settings\.(?:System|Global|Secure)|updateConfiguration|requestPermissions|grantRuntimePermission/);
  const activity = read(`${kotlin}MainActivity.kt`);
  assert.match(activity, /super\.attachBaseContext\(LinkxLocale\.activityContext\(newBase\)\)/);
  assert.match(activity, /LinkxLocale\.syncApplicationLanguage\(this\)\s+super\.onCreate\(savedInstanceState\)/);
});

test('iOS app, Flutter bundle and sharing extension consistently declare Simplified Chinese', () => {
  for (const file of ['Runner/Info.plist', 'Flutter/AppFrameworkInfo.plist', 'ScreenShare/Info.plist']) {
    const plist = read(`ios/${file}`);
    assert.match(plist, /<key>CFBundleDevelopmentRegion<\/key>\s*<string>zh-Hans<\/string>/, file);
    assert.match(plist, /<key>CFBundleLocalizations<\/key>\s*<array><string>zh-Hans<\/string><\/array>/, file);
  }
  const project = read('ios/Runner.xcodeproj/project.pbxproj');
  assert.match(project, /developmentRegion = "zh-Hans"/);
  assert.match(project, /knownRegions = \(\s*"zh-Hans",\s*Base,/);
  const plist = read('ios/Runner/Info.plist');
  for (const key of ['NSPhotoLibraryUsageDescription', 'NSMicrophoneUsageDescription', 'NSCameraUsageDescription', 'NSContactsUsageDescription']) {
    assert.match(plist, new RegExp(`<key>${key}</key>\\s*<string>[^<]*[\\u4e00-\\u9fff][^<]*</string>`), key);
  }
});

test('owned native bridge failure messages are Chinese while protocol codes stay stable', () => {
  const activity = read(`${kotlin}MainActivity.kt`);
  const delegate = read('ios/Runner/AppDelegate.swift');
  const notifications = read('ios/Runner/LinkxNotifications.swift');
  assert.match(activity, /result\.error\("push_failed", "通知服务暂不可用，请稍后重试"/);
  for (const code of ['invalid_path', 'thumbnail_failed']) {
    assert.match(activity, new RegExp(`result\\.error\\("${code}", "[^"\\n]*[\\u4e00-\\u9fff]`));
    assert.match(delegate, new RegExp(`FlutterError\\(code: "${code}", message: "[^"\\n]*[\\u4e00-\\u9fff]`));
  }
  assert.match(notifications, /FlutterError\(code: "no_session", message: "请先登录后开启消息通知"/);
});
