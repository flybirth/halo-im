// Read-only iOS source/preflight inventory. No subprocesses, network, devices,
// generated Dart defines, signing material, accounts or credentials are read.
// This reports source predicates, NOT an iOS build, launch or acceptance pass.
// Run from any directory: node tool/qa/ios-readiness.mjs
import { existsSync, readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

export const sourcePaths = Object.freeze({
  podfile: 'ios/Podfile',
  project: 'ios/Runner.xcodeproj/project.pbxproj',
  scheme: 'ios/Runner.xcodeproj/xcshareddata/xcschemes/Runner.xcscheme',
  appInfo: 'ios/Runner/Info.plist',
  appEntitlements: 'ios/Runner/Runner.entitlements',
  extensionInfo: 'ios/ScreenShare/Info.plist',
  extensionEntitlements: 'ios/ScreenShare/ScreenShare.entitlements',
  nativeTests: 'ios/RunnerTests/RunnerTests.swift',
  main: 'lib/main.dart',
  offlineFixture: 'integration_test/smoothness_test.dart',
  simulatorScript: 'tool/qa/build-ios-simulator.sh',
});

export const presencePaths = Object.freeze({
  dartLock: 'pubspec.lock',
  podLock: 'ios/Podfile.lock',
  pods: 'ios/Pods',
  generatedConfig: 'ios/Flutter/Generated.xcconfig',
  testRouting: 'config/test-routing.json',
  productionRouting: 'config/legacy-routing.json',
});

const stripComments = text => text.replace(/\/\*[\s\S]*?\*\/|\/\/[^\n]*/g, '');

// Injected readers make the policy independently testable without temporary
// files. Read only this explicit public-source allowlist, even if more files
// are present. In particular Generated.xcconfig is existence-checked only.
export function inspectIosReadiness({ read, exists, platform = process.platform }) {
  const sources = {};
  const files = {};
  for (const [key, path] of Object.entries(sourcePaths)) {
    files[key] = { path, exists: exists(path) };
    sources[key] = files[key].exists ? read(path) : '';
  }
  for (const [key, path] of Object.entries(presencePaths)) {
    files[key] = { path, exists: exists(path) };
  }
  const project = sources.project;
  const appGroup = '<string>group.top.haloim.app</string>';
  const guardedMain = stripComments(sources.main);
  const nativeTests = stripComments(sources.nativeTests);
  const offline = sources.offlineFixture;
  return {
    files,
    host: { macOS: platform === 'darwin' },
    project: {
      minimumIOS15Declared: /platform\s+:ios,\s*['"]15\.0['"]/.test(sources.podfile),
      sharedRunnerSchemePresent: sources.scheme.includes('BlueprintName = "Runner"'),
      runnerBundlePreserved: /PRODUCT_BUNDLE_IDENTIFIER\s*=\s*top\.haloim\.app\s*;/.test(project),
      extensionBundlePreserved: /PRODUCT_BUNDLE_IDENTIFIER\s*=\s*top\.haloim\.app\.ScreenShare\s*;/.test(project),
      extensionEmbedded: project.includes('ScreenShare.appex in Embed App Extensions'),
      appGroupConsistent: sources.appEntitlements.includes(appGroup) && sources.extensionEntitlements.includes(appGroup),
      apsEnvironmentBuildSetting: /<key>aps-environment<\/key>\s*<string>\$\(APS_ENVIRONMENT\)<\/string>/.test(sources.appEntitlements),
      debugAndProductionApsDeclared: /APS_ENVIRONMENT\s*=\s*development\s*;/.test(project) && /APS_ENVIRONMENT\s*=\s*production\s*;/.test(project),
      developmentTeamConfigured: /DEVELOPMENT_TEAM\s*=\s*(?:"[^"]+"|[^;\s"]+)\s*;/.test(project),
      provisioningProfileConfigured: /PROVISIONING_PROFILE(?:_SPECIFIER)?\s*=\s*(?:"[^"]+"|[^;\s"]+)\s*;/.test(project),
      replayKitPodPinned: /pod\s+['"]TXLiteAVSDK_Professional\/ReplayKitExt['"],\s*['"]13\.5\.21355['"]/.test(sources.podfile),
    },
    coverage: {
      testEnvironmentRejectedOnIOS: /if\s*\(environment\.isTest\s*&&\s*!Platform\.isAndroid\)\s*\{\s*throw\s+UnsupportedError/.test(guardedMain),
      nativeTestContainsAssertion: /\b(?:XCTAssert\w*|XCTFail|assert|precondition)\s*\(/.test(nativeTests),
      offlineFixturePresent: files.offlineFixture.exists,
      offlineFixtureUsesFakeBusinessApi: offline.includes('ApiFixture('),
      offlineFixtureInterceptsNativeIM: offline.includes('setMockMethodCallHandler(im.sdk.channel'),
      offlineFixtureAssertsNoHttp: offline.includes('expect(fixture.adapter.requests, isEmpty)'),
      offlineFixtureAssertsNoUnexpectedNativeCalls: offline.includes('expect(unexpectedNativeCalls, isEmpty)'),
    },
    evidenceLimits: {
      sourcePredicatesOnly: true,
      nativeDependenciesResolvedByThisCheck: false,
      simulatorCompiledByThisCheck: false,
      simulatorLaunchedByThisCheck: false,
      physicalDeviceTestedByThisCheck: false,
      apnsDeliveredByThisCheck: false,
      signingMaterialReadByThisCheck: false,
      externalServiceContactedByThisCheck: false,
    },
  };
}

export function inspectWorkspace(root, platform = process.platform) {
  return inspectIosReadiness({
    platform,
    exists: path => existsSync(resolve(root, path)),
    read: path => readFileSync(resolve(root, path), 'utf8'),
  });
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  if (process.argv.length !== 2) {
    process.stderr.write('Usage: node tool/qa/ios-readiness.mjs (read-only; no arguments)\n');
    process.exitCode = 2;
  } else {
    const root = fileURLToPath(new URL('../../', import.meta.url));
    process.stdout.write(`${JSON.stringify(inspectWorkspace(root), null, 2)}\n`);
  }
}
