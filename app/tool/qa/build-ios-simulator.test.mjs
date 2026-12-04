import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, existsSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';

const file = fileURLToPath(new URL('./build-ios-simulator.sh', import.meta.url));
const source = readFileSync(file, 'utf8');
const bash = process.platform === 'win32'
  ? 'C:/Program Files/Git/bin/bash.exe'
  : '/bin/bash';

test('default is read-only check, build must be explicit', () => {
  assert.match(source, /mode="\$\{1:---check\}"/);
  assert.ok(source.indexOf('if [[ "$mode" == --check ]]; then exit 0; fi') < source.indexOf('mkdir -p build'));
});

test('platform and repository guards precede dependency resolution', () => {
  const build = source.indexOf('flutter pub get');
  for (const guard of ['"$(uname -s)" != Darwin', 'remote get-url origin', 'checkout-origin.mjs', 'canonical frontend/flutter checkout']) {
    assert.ok(source.indexOf(guard) >= 0 && source.indexOf(guard) < build);
  }
});

test('origin credentials use stdin and physical checkout paths are compared', () => {
  assert.match(source, /printf '%s' "\$qa_origin" \| node "\$qa_script_dir\/checkout-origin\.mjs"/);
  assert.match(source, /unset qa_origin/);
  assert.match(source, /qa_repo_root="\$\(cd -- "\$qa_repo_root" && pwd -P\)"/);
  assert.doesNotMatch(source, /set -[^\n]*x|echo[^\n]*qa_origin/);
});

test('build has no release routing, signing or device lifecycle commands', () => {
  assert.match(source, /flutter build ios --simulator --debug --no-codesign --no-pub/);
  assert.match(source, /flutter pub get --enforce-lockfile/);
  assert.match(source, /--dart-define-from-file=config\/test-routing\.json/);
  const active = source.split('\n').filter(line => !line.trimStart().startsWith('#')).join('\n');
  assert.doesNotMatch(active, /(?:flutter (?:run|drive|build ipa)|simctl (?:boot|erase|install|launch)|altool|notarytool|curl |ssh |scp |rsync |sudo |security (?:import|delete)|--allowProvisioningUpdates|legacy-routing)/);
});

test('result explicitly separates native compilation from iOS acceptance', () => {
  assert.match(source, /"runtimeVerified":false/);
  assert.match(source, /"signedIpa":false/);
  assert.match(source, /"testRoutingStartupBlocked":true/);
  assert.match(source, /qa_status=failed/);
  assert.match(source, /trap finish EXIT/);
  assert.match(source, /set -euo pipefail/);
});

test('shell syntax is valid', { skip: !existsSync(bash) }, () => {
  const run = spawnSync(bash, ['-n', file], { encoding: 'utf8', timeout: 10000 });
  assert.equal(run.status, 0, run.stderr);
});

test('help runs without building', { skip: !existsSync(bash) }, () => {
  const run = spawnSync(bash, [file, '--help'], { encoding: 'utf8', timeout: 10000 });
  assert.equal(run.status, 0, run.stderr);
  assert.match(run.stdout, /NOT login, APNs or device acceptance/);
  assert.doesNotMatch(run.stdout, /Evidence directory:/);
});

test('unknown option fails closed', { skip: !existsSync(bash) }, () => {
  const run = spawnSync(bash, [file, '--upload'], { encoding: 'utf8', timeout: 10000 });
  assert.equal(run.status, 64, run.stderr);
});

test('non-Mac check and build stop without an artifact', { skip: !existsSync(bash) || process.platform === 'darwin' }, () => {
  for (const args of [[], ['--check'], ['--build']]) {
    const run = spawnSync(bash, [file, ...args], { encoding: 'utf8', timeout: 10000 });
    assert.equal(run.status, 2, run.stderr);
    assert.match(run.stderr, /macOS\/Xcode required/);
    assert.doesNotMatch(run.stdout, /Evidence directory:/);
  }
});
