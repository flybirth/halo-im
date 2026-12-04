import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
const require = createRequire(import.meta.url);
const yaml = require('yaml');
const source = readFileSync(new URL('../../../../codemagic.yaml', import.meta.url), 'utf8');
const configuration = yaml.parse(source);
const workflow = configuration.workflows['linkx-ios-compile-check'];
const candidate = configuration.workflows['linkx-ios-unsigned-ipa'];

test('manual-only cloud definitions cannot automatically publish or sign', () => {
  assert.equal(Object.keys(configuration.workflows).length, 2);
  for (const value of Object.values(configuration.workflows)) {
    assert.equal(value.triggering, undefined);
    assert.equal(value.publishing, undefined);
    assert.equal(value.integrations, undefined);
    assert.equal(value.environment.groups, undefined);
    assert.equal(value.environment.ios_signing, undefined);
  }
});

test('cloud build is bounded and uses the verified local Flutter version', () => {
  assert.equal(workflow.instance_type, 'mac_mini_m2');
  assert.equal(workflow.max_build_duration, 45);
  assert.equal(workflow.environment.flutter, '3.47.7');
  assert.equal(String(workflow.environment.xcode), '26.6');
  assert.equal(candidate.max_build_duration, 60);
  assert.deepEqual(candidate.environment, workflow.environment);
});

test('unsigned IPA candidate reuses every QA stage before packaging', () => {
  assert.equal(candidate.scripts.length, 6);
  assert.deepEqual(candidate.scripts.slice(0, 5), workflow.scripts);
  assert.match(candidate.scripts[5].script, /set -euo pipefail/);
  assert.match(candidate.scripts[5].script, /cd "\$CM_BUILD_DIR\/frontend\/flutter"/);
  assert.match(candidate.scripts[5].script, /bash tool\/qa\/build-ios-unsigned-ipa\.sh --build/);
  assert.equal(candidate.scripts[5].ignore_failure, undefined);
  assert.ok(candidate.artifacts.includes('frontend/flutter/build/ios-unsigned.*/LINKX-unsigned.ipa'));
  assert.ok(candidate.artifacts.includes('frontend/flutter/build/ios-unsigned.*/result.json'));
  for (const artifact of candidate.artifacts) {
    assert.ok(artifact.startsWith('frontend/flutter/'));
    assert.doesNotMatch(artifact, /\*\*|\.p12|\.p8|\.mobileprovision|\.env|local\.json/);
  }
});

test('every stage uses canonical client directory and fails on errors', () => {
  assert.equal(workflow.scripts.length, 5);
  for (const stage of workflow.scripts) {
    assert.match(stage.script, /set -euo pipefail/);
    assert.match(stage.script, /cd "\$CM_BUILD_DIR\/frontend\/flutter"/);
    assert.equal(stage.ignore_failure, undefined);
  }
  assert.match(workflow.scripts[3].script, /bash tool\/qa\/build-ios-simulator\.sh --build/);
  assert.match(workflow.scripts[0].script, /node --test[^\n]*tool\/qa\/checkout-origin\.test\.mjs/);
  assert.match(workflow.scripts[0].script, /git remote get-url origin \| node tool\/qa\/checkout-origin\.mjs/);
  assert.match(workflow.scripts[0].script, /tool\/check_\*\.mjs/);
});

test('automated quality checks precede native compile without dropping failures', () => {
  assert.equal(workflow.name, 'LINKX iOS automated tests and compile');
  const analysis = workflow.scripts[1].script;
  assert.match(analysis, /flutter pub get --enforce-lockfile/);
  assert.match(analysis, /flutter analyze --no-pub/);
  const tests = workflow.scripts[2];
  assert.match(tests.script, /flutter test --no-pub --machine --coverage/);
  assert.equal(tests.test_report, 'frontend/flutter/build/qa-cloud/flutter-tests.json');
  assert.doesNotMatch(workflow.scripts.map(stage => stage.script).join('\n'), /\|\|\s*true|--no-fatal|--exclude-tags|--plain-name|--update-goldens/);
});

test('runtime step is isolated offline UI, not a real-account or performance gate', () => {
  assert.match(workflow.scripts[4].script, /node tool\/qa\/run-ios-offline-smoke\.mjs --run/);
  assert.match(workflow.scripts[0].script, /tool\/qa\/run-ios-offline-smoke\.test\.mjs/);
  assert.doesNotMatch(workflow.scripts[4].script, /legacy-routing|test-routing|live_webrtc|mobile-receiver|file_upload_probe/);
});

test('collected evidence excludes app packages, credentials and broad globs', () => {
  assert.deepEqual(workflow.artifacts, [
    'frontend/flutter/build/qa-cloud/ios-readiness.json',
    'frontend/flutter/build/qa-cloud/source-checks.log',
    'frontend/flutter/build/qa-cloud/dependencies.log',
    'frontend/flutter/build/qa-cloud/analyze.log',
    'frontend/flutter/build/qa-cloud/flutter-tests.json',
    'frontend/flutter/coverage/lcov.info',
    'frontend/flutter/build/qa-cloud/offline-smoke.*/result.json',
    'frontend/flutter/build/qa-cloud/offline-smoke.*/smoke.log',
    'frontend/flutter/build/qa-ios-simulator.*/result.json',
    'frontend/flutter/build/qa-ios-simulator.*/dependencies.log',
    'frontend/flutter/build/qa-ios-simulator.*/compile.log',
    'frontend/flutter/ios/Podfile.lock',
  ]);
});
