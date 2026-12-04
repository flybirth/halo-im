// Read-only validation for an unsigned iPhone package. No credentials, signing,
// provisioning, upload or device actions. Native build != runtime acceptance.
import { readFileSync, realpathSync, statSync } from 'node:fs';
import { dirname, resolve, sep } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { execFileSync } from 'node:child_process';

export const identities = Object.freeze({
  app: 'top.haloim.app', extension: 'top.haloim.app.ScreenShare', group: 'group.top.haloim.app',
});
const requireValue = (condition, code) => { if (!condition) throw new Error(code); };

export function validateProductionRouting(value) {
  requireValue(value && typeof value === 'object' && !Array.isArray(value), 'routing_object_required');
  requireValue(Object.keys(value).every(key => ['LINKX_REMOTE_CONFIG_URL', 'LINKX_ENVIRONMENT'].includes(key)), 'unexpected_routing_key');
  requireValue(value.LINKX_ENVIRONMENT === undefined || value.LINKX_ENVIRONMENT === 'production', 'production_environment_required');
  requireValue(value.LINKX_REMOTE_CONFIG_URL === 'https://haloim-cfg-1467009550.cos.ap-singapore.myqcloud.com/ga.json', 'approved_production_routes_required');
}

export function validatePrivacy(manifest, reasons) {
  const types = manifest?.NSPrivacyAccessedAPITypes;
  requireValue(Array.isArray(types) && types.length === 1, 'own_privacy_category_required');
  requireValue(types[0].NSPrivacyAccessedAPIType === 'NSPrivacyAccessedAPICategoryUserDefaults', 'own_privacy_category_required');
  const actual = types[0].NSPrivacyAccessedAPITypeReasons;
  requireValue(Array.isArray(actual) && actual.length === reasons.length && reasons.every(reason => actual.includes(reason)), 'own_privacy_reasons_required');
}

export function validateCapabilities(appInfo, appEntitlements, extensionEntitlements) {
  requireValue(appInfo.RTCAppGroupIdentifier === identities.group && appInfo.RTCScreenSharingExtension === identities.extension, 'source_screen_share_identity_mismatch');
  requireValue(appEntitlements['aps-environment'] === '$(APS_ENVIRONMENT)', 'source_apns_declaration_missing');
  for (const entitlements of [appEntitlements, extensionEntitlements]) {
    const groups = entitlements['com.apple.security.application-groups'];
    requireValue(Array.isArray(groups) && groups.length === 1 && groups[0] === identities.group, 'source_app_group_mismatch');
  }
}

export function validateBundleInfo(info, kind, expectedVersion) {
  const app = kind === 'app';
  requireValue(info.CFBundleIdentifier === identities[kind], 'built_bundle_identity_mismatch');
  requireValue(info.CFBundleExecutable === (app ? 'Runner' : 'ScreenShare'), 'built_executable_mismatch');
  requireValue(info.CFBundlePackageType === (app ? 'APPL' : 'XPC!'), 'built_package_type_mismatch');
  requireValue(info.DTPlatformName === 'iphoneos' && Array.isArray(info.CFBundleSupportedPlatforms) && info.CFBundleSupportedPlatforms.length === 1 && info.CFBundleSupportedPlatforms[0] === 'iPhoneOS', 'device_bundle_required');
  requireValue(info.CFBundleShortVersionString === expectedVersion.name && info.CFBundleVersion === expectedVersion.build, 'built_version_mismatch');
  if (app) {
    requireValue(info.LINKXPushEnvironment === 'production', 'production_apns_metadata_required');
    requireValue(info.RTCAppGroupIdentifier === identities.group && info.RTCScreenSharingExtension === identities.extension, 'built_screen_share_identity_mismatch');
  } else {
    requireValue(info.NSExtension?.NSExtensionPointIdentifier === 'com.apple.broadcast-services-upload', 'broadcast_extension_required');
  }
}

export function validateDeviceBinary(architectures, buildInfo) {
  const arch = architectures.trim().split(/\s+/);
  requireValue(arch.includes('arm64') && arch.every(value => ['arm64', 'arm64e'].includes(value)), 'arm64_device_binary_required');
  const platforms = [...buildInfo.matchAll(/^\s*platform\s+(\S+)\s*$/gm)].map(match => match[1].toUpperCase());
  requireValue(platforms.length > 0 && platforms.every(value => value === 'IOS' || value === '2'), 'iphoneos_load_command_required');
}

const root = resolve(dirname(fileURLToPath(import.meta.url)), '../..');
const command = (name, args) => execFileSync(name, args, { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'], timeout: 30000, maxBuffer: 1024 * 1024 });
const plist = path => JSON.parse(command('/usr/bin/plutil', ['-convert', 'json', '-o', '-', path]));

function validateSources() {
  validateProductionRouting(JSON.parse(readFileSync(resolve(root, 'config/legacy-routing.json'), 'utf8')));
  validateCapabilities(plist(resolve(root, 'ios/Runner/Info.plist')), plist(resolve(root, 'ios/Runner/Runner.entitlements')), plist(resolve(root, 'ios/ScreenShare/ScreenShare.entitlements')));
  validatePrivacy(plist(resolve(root, 'ios/Runner/PrivacyInfo.xcprivacy')), ['CA92.1', '1C8F.1']);
  validatePrivacy(plist(resolve(root, 'ios/ScreenShare/PrivacyInfo.xcprivacy')), ['1C8F.1']);
}

function validateApp() {
  const bundle = resolve(root, 'build/ios/iphoneos/Runner.app');
  const physical = realpathSync(bundle);
  requireValue(physical === bundle, 'device_bundle_must_not_be_symlinked');
  const within = relative => {
    const path = realpathSync(resolve(bundle, relative));
    requireValue(path.startsWith(physical + sep) && statSync(path).isFile(), 'invalid_bundle_file');
    return path;
  };
  const version = /^version:\s*(\d+\.\d+\.\d+)\+(\d+)\s*$/m.exec(readFileSync(resolve(root, 'pubspec.yaml'), 'utf8'));
  requireValue(version, 'source_version_required');
  const expected = { name: version[1], build: version[2] };
  validateBundleInfo(plist(within('Info.plist')), 'app', expected);
  validateBundleInfo(plist(within('PlugIns/ScreenShare.appex/Info.plist')), 'extension', expected);
  validatePrivacy(plist(within('PrivacyInfo.xcprivacy')), ['CA92.1', '1C8F.1']);
  validatePrivacy(plist(within('PlugIns/ScreenShare.appex/PrivacyInfo.xcprivacy')), ['1C8F.1']);
  for (const relative of ['Runner', 'PlugIns/ScreenShare.appex/ScreenShare', 'Frameworks/App.framework/App', 'Frameworks/Flutter.framework/Flutter']) {
    const binary = within(relative);
    validateDeviceBinary(command('xcrun', ['lipo', '-archs', binary]), command('xcrun', ['vtool', '-show-build', binary]));
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  if (process.argv.length !== 3 || !['--source', '--app'].includes(process.argv[2])) {
    process.stderr.write('Usage: validate-ios-unsigned-ipa.mjs --source|--app\n');
    process.exitCode = 64;
  } else if (process.platform !== 'darwin') {
    process.stderr.write('BLOCKED: macOS plist/native inspection is required.\n');
    process.exitCode = 2;
  } else {
    try {
      validateSources();
      if (process.argv[2] === '--app') validateApp();
      process.stdout.write('Unsigned iOS source/package checks passed; no signing or runtime acceptance claimed.\n');
    } catch (error) {
      // Never include tool stderr, raw routing values or user-controlled paths.
      const reason = /^[a-z_]+$/.test(error.message) ? error.message : 'native_inspection_failed';
      process.stderr.write(`BLOCKED: unsigned iOS source/package validation failed (${reason}); no signing or runtime acceptance claimed.\n`);
      process.exitCode = 2;
    }
  }
}
