import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, existsSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';
import { validateProductionRouting, validateCapabilities, validatePrivacy, validateBundleInfo, validateDeviceBinary } from './validate-ios-unsigned-ipa.mjs';

const file = fileURLToPath(new URL('./build-ios-unsigned-ipa.sh', import.meta.url));
const source = readFileSync(file, 'utf8');
const bash = process.platform === 'win32' ? 'C:/Program Files/Git/bin/bash.exe' : '/bin/bash';
const routing = JSON.parse(readFileSync(new URL('../../config/legacy-routing.json', import.meta.url), 'utf8'));
const validInfo = {
  CFBundleIdentifier: 'top.haloim.app', CFBundleExecutable: 'Runner', CFBundlePackageType: 'APPL',
  DTPlatformName: 'iphoneos', CFBundleSupportedPlatforms: ['iPhoneOS'],
  CFBundleShortVersionString: '0.3.18', CFBundleVersion: '21',
  LINKXPushEnvironment: 'production', RTCAppGroupIdentifier: 'group.top.haloim.app', RTCScreenSharingExtension: 'top.haloim.app.ScreenShare',
};
const version = { name: '0.3.18', build: '21' };

test('production source allows only the approved public locator and no test/probe keys', () => {
  assert.doesNotThrow(() => validateProductionRouting(routing));
  assert.doesNotThrow(() => validateProductionRouting({ ...routing, LINKX_ENVIRONMENT: 'production' }));
  for (const bad of [null, [], {}, { ...routing, LINKX_ENVIRONMENT: 'test' }, { ...routing, LINKX_TEST_ORIGIN: '' }, { ...routing, LINKX_LIVE_PROBE: 'false' }, { ...routing, OTHER_SECRET: 'synthetic' }, { LINKX_REMOTE_CONFIG_URL: 'https://test.linkx.buzz' }, { LINKX_REMOTE_CONFIG_URL: routing.LINKX_REMOTE_CONFIG_URL + '?token=synthetic' }]) {
    assert.throws(() => validateProductionRouting(bad));
  }
});

test('required source capabilities reject missing or changed app group/APNs', () => {
  const group = { 'com.apple.security.application-groups': ['group.top.haloim.app'] };
  const app = { ...group, 'aps-environment': '$(APS_ENVIRONMENT)' };
  assert.doesNotThrow(() => validateCapabilities(validInfo, app, group));
  assert.throws(() => validateCapabilities(validInfo, group, group));
  assert.throws(() => validateCapabilities(validInfo, app, { 'com.apple.security.application-groups': ['other'] }));
});

test('own bundled privacy declaration must contain the expected required reasons', () => {
  const manifest = { NSPrivacyAccessedAPITypes: [{ NSPrivacyAccessedAPIType: 'NSPrivacyAccessedAPICategoryUserDefaults', NSPrivacyAccessedAPITypeReasons: ['CA92.1', '1C8F.1'] }] };
  assert.doesNotThrow(() => validatePrivacy(manifest, ['CA92.1', '1C8F.1']));
  assert.throws(() => validatePrivacy({}, ['1C8F.1']));
  assert.throws(() => validatePrivacy(manifest, ['1C8F.1']));
});

test('built app metadata must be the current production iPhone package', () => {
  assert.doesNotThrow(() => validateBundleInfo(validInfo, 'app', version));
  for (const patch of [{ CFBundleIdentifier: 'another.app' }, { CFBundleExecutable: '../Runner' }, { DTPlatformName: 'iphonesimulator' }, { CFBundleSupportedPlatforms: ['iPhoneSimulator'] }, { CFBundleVersion: '20' }, { LINKXPushEnvironment: 'development' }, { RTCAppGroupIdentifier: 'another.group' }]) {
    assert.throws(() => validateBundleInfo({ ...validInfo, ...patch }, 'app', version));
  }
});

test('built extension must have its original identity and broadcast role', () => {
  const extension = { ...validInfo, CFBundleIdentifier: 'top.haloim.app.ScreenShare', CFBundleExecutable: 'ScreenShare', CFBundlePackageType: 'XPC!', NSExtension: { NSExtensionPointIdentifier: 'com.apple.broadcast-services-upload' } };
  assert.doesNotThrow(() => validateBundleInfo(extension, 'extension', version));
  assert.throws(() => validateBundleInfo({ ...extension, NSExtension: {} }, 'extension', version));
  assert.throws(() => validateBundleInfo({ ...extension, CFBundleIdentifier: 'other.extension' }, 'extension', version));
});

test('arm64 simulator and desktop Mach-O metadata are rejected', () => {
  assert.doesNotThrow(() => validateDeviceBinary('arm64\n', '    platform IOS\n'));
  assert.doesNotThrow(() => validateDeviceBinary('arm64 arm64e', ' platform 2\n'));
  for (const [arch, platform] of [['x86_64', 'IOS'], ['arm64 x86_64', 'IOS'], ['arm64', 'IOSSIMULATOR'], ['arm64', 'MACOS'], ['arm64', '7']]) {
    assert.throws(() => validateDeviceBinary(arch, ` platform ${platform}\n`));
  }
  assert.throws(() => validateDeviceBinary('arm64', ''));
});

test('read-only default and credential-safe guards precede all build writes', () => {
  assert.match(source, /mode="\$\{1:---check\}"/);
  assert.ok(source.indexOf('if [[ "$mode" == --check ]]; then exit 0; fi') < source.indexOf('mkdir -p build'));
  for (const guard of ['"$(uname -s)" != Darwin', 'checkout-origin.mjs', 'canonical frontend/flutter checkout', 'validate-ios-unsigned-ipa.mjs" --source']) {
    assert.ok(source.indexOf(guard) >= 0 && source.indexOf(guard) < source.indexOf('flutter pub get'));
  }
  assert.match(source, /printf '%s' "\$qa_origin" \| node "\$qa_script_dir\/checkout-origin\.mjs"/);
  assert.match(source, /unset qa_origin/);
  assert.doesNotMatch(source, /set -[^\n]*x/);
});

test('only a fresh successful unsigned device build is packaged using ditto', () => {
  assert.match(source, /set -euo pipefail/);
  assert.match(source, /flutter pub get --enforce-lockfile/);
  assert.match(source, /flutter build ios --release --no-codesign --no-pub/);
  assert.match(source, /--dart-define-from-file=config\/legacy-routing\.json/);
  assert.ok(source.indexOf('prior-device-Runner.app') < source.indexOf('flutter build ios'));
  assert.ok(source.indexOf('validate-ios-unsigned-ipa.mjs" --app') < source.indexOf('ditto "$qa_device_app"'));
  assert.match(source, /ditto -c -k --keepParent "\$qa_stage_dir\/Payload"/);
  assert.ok(source.indexOf('unzip -tq') < source.indexOf('qa_status=packaged_unsigned'));
  const active = source.split('\n').filter(line => !line.trimStart().startsWith('#')).join('\n');
  assert.doesNotMatch(active, /(?:--simulator|test-routing|flutter (?:run|drive|build ipa)|simctl |altool |notarytool |curl |ssh |scp |rsync |sudo |security |rm -|--allowProvisioningUpdates)/);
  assert.doesNotMatch(active, /(?:^|[\s;])codesign\s/m);
});

test('manifest states unsigned capability requirements and cannot claim acceptance', () => {
  for (const field of ['"unsigned":true', '"notInstallableUntilResigned":true', '"runtimeVerified":false', '"signedIpa":false', '"installed":false', '"uploaded":false', '"providerMustSignNestedComponents":true', '"entitlementsVerifiedInSignedPackage":false']) assert.ok(source.includes(field));
  assert.match(source, /"mainBundleId":"top\.haloim\.app"/);
  assert.match(source, /"extensionBundleId":"top\.haloim\.app\.ScreenShare"/);
  assert.match(source, /"appGroup":"group\.top\.haloim\.app"/);
  assert.match(source, /"apnsEnvironment":"production"/);
  assert.match(source, /trap finish EXIT/);
  assert.match(source, /shasum -a 256/);
});

test('shell syntax and help work without package creation', { skip: !existsSync(bash) }, () => {
  assert.equal(spawnSync(bash, ['-n', file], { encoding: 'utf8', timeout: 10000 }).status, 0);
  const help = spawnSync(bash, [file, '--help'], { encoding: 'utf8', timeout: 10000 });
  assert.equal(help.status, 0, help.stderr);
  assert.match(help.stdout, /NOT installable/);
  assert.doesNotMatch(help.stdout, /Evidence directory:/);
});

test('unknown modes and extra arguments fail closed', { skip: !existsSync(bash) }, () => {
  for (const args of [['--upload'], ['--build', '--sign']]) {
    assert.equal(spawnSync(bash, [file, ...args], { encoding: 'utf8', timeout: 10000 }).status, 64);
  }
});

test('non-Mac check and build never create a package', { skip: !existsSync(bash) || process.platform === 'darwin' }, () => {
  for (const args of [[], ['--check'], ['--build']]) {
    const run = spawnSync(bash, [file, ...args], { encoding: 'utf8', timeout: 10000 });
    assert.equal(run.status, 2, run.stderr);
    assert.match(run.stderr, /macOS\/Xcode required/);
    assert.doesNotMatch(run.stdout, /Evidence directory:/);
  }
});
