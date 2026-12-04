import assert from 'node:assert/strict';
import test from 'node:test';
import { readFileSync } from 'node:fs';
import { inspectIosReadiness, inspectWorkspace, presencePaths, sourcePaths } from './ios-readiness.mjs';
import { fileURLToPath } from 'node:url';

const fixture = overrides => {
  const sources = {
    [sourcePaths.podfile]: "platform :ios, '15.0'\npod 'TXLiteAVSDK_Professional/ReplayKitExt', '13.5.21355'",
    [sourcePaths.project]: 'PRODUCT_BUNDLE_IDENTIFIER = top.haloim.app; PRODUCT_BUNDLE_IDENTIFIER = top.haloim.app.ScreenShare; APS_ENVIRONMENT = development; APS_ENVIRONMENT = production; ScreenShare.appex in Embed App Extensions',
    [sourcePaths.scheme]: 'BlueprintName = "Runner"',
    [sourcePaths.appEntitlements]: '<string>group.top.haloim.app</string><key>aps-environment</key><string>$(APS_ENVIRONMENT)</string>',
    [sourcePaths.extensionEntitlements]: '<string>group.top.haloim.app</string>',
    [sourcePaths.main]: "if (environment.isTest && !Platform.isAndroid) { throw UnsupportedError('blocked'); }",
    [sourcePaths.nativeTests]: '// XCTAssertTrue(true) is not a real test\nfunc testExample() {}',
    ...overrides,
  };
  return { sources, read: path => sources[path] ?? '', exists: path => Object.hasOwn(sources, path), platform: 'win32' };
};

test('reports unsigned build and device evidence as unexecuted on every host', () => {
  for (const platform of ['win32', 'darwin']) {
    const result = inspectIosReadiness({ ...fixture(), platform });
    assert.equal(result.host.macOS, platform === 'darwin');
    assert.equal(result.evidenceLimits.sourcePredicatesOnly, true);
    for (const [key, value] of Object.entries(result.evidenceLimits)) {
      if (key !== 'sourcePredicatesOnly') assert.equal(value, false, key);
    }
  }
});

test('detects test-iOS runtime guard and empty native XCTest despite a shared scheme', () => {
  const result = inspectIosReadiness(fixture());
  assert.equal(result.coverage.testEnvironmentRejectedOnIOS, true);
  assert.equal(result.coverage.nativeTestContainsAssertion, false);
  assert.equal(result.project.sharedRunnerSchemePresent, true);
  assert.equal(result.project.developmentTeamConfigured, false);
});

test('distinguishes removed guard and real native assertion without claiming execution', () => {
  const result = inspectIosReadiness(fixture({
    [sourcePaths.main]: '// if (environment.isTest && !Platform.isAndroid) { throw UnsupportedError(); }',
    [sourcePaths.nativeTests]: 'func testBridge() { XCTAssertTrue(false) }',
    [sourcePaths.project]: 'DEVELOPMENT_TEAM = "SYNTHETIC_TEAM"; PROVISIONING_PROFILE_SPECIFIER = "SYNTHETIC_PROFILE";',
  }));
  assert.equal(result.coverage.testEnvironmentRejectedOnIOS, false);
  assert.equal(result.coverage.nativeTestContainsAssertion, true);
  assert.equal(result.project.developmentTeamConfigured, true);
  assert.equal(result.project.provisioningProfileConfigured, true);
  assert.equal(JSON.stringify(result).includes('SYNTHETIC'), false);
  assert.equal(result.evidenceLimits.physicalDeviceTestedByThisCheck, false);
});

test('never reads generated config, routing files, locks or signing material', () => {
  const allowedReads = new Set(Object.values(sourcePaths));
  const reads = [];
  const result = inspectIosReadiness({
    exists: () => true,
    read: path => { assert.ok(allowedReads.has(path)); reads.push(path); return 'SECRET_SENTINEL'; },
  });
  assert.deepEqual(new Set(reads), allowedReads);
  for (const path of Object.values(presencePaths)) assert.ok(!reads.includes(path));
  assert.equal(JSON.stringify(result).includes('SECRET_SENTINEL'), false);
});

test('missing project files do not silently become source successes', () => {
  const result = inspectIosReadiness({ exists: () => false, read: () => assert.fail('must not read missing file') });
  assert.ok(Object.values(result.files).every(file => !file.exists));
  assert.ok(Object.values(result.project).every(value => value === false));
  assert.ok(Object.values(result.coverage).every(value => value === false));
});

test('tool has no shell/network/write APIs and does not read user arguments as paths', () => {
  const source = readFileSync(new URL('./ios-readiness.mjs', import.meta.url), 'utf8');
  assert.doesNotMatch(source, /child_process|\bfetch\(|https\.request|writeFile|appendFile|mkdir|unlink|process\.env/);
  assert.match(source, /process\.argv\.length !== 2/);
});

test('current workspace keeps Halo identity and explicitly identifies remaining iOS gates', () => {
  const result = inspectWorkspace(fileURLToPath(new URL('../../', import.meta.url)));
  assert.equal(result.project.runnerBundlePreserved, true);
  assert.equal(result.project.extensionBundlePreserved, true);
  assert.equal(result.project.appGroupConsistent, true);
  assert.equal(result.project.apsEnvironmentBuildSetting, true);
  assert.equal(result.project.replayKitPodPinned, true);
  assert.equal(result.coverage.testEnvironmentRejectedOnIOS, true);
  assert.equal(result.evidenceLimits.simulatorCompiledByThisCheck, false);
});
