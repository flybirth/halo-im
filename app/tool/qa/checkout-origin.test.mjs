import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { inspectCheckoutOrigin } from './checkout-origin.mjs';

const accepted = [
  'https://github.com/flybirth/linkx-im',
  'https://github.com/flybirth/linkx-im.git',
  'https://github.com/flybirth/linkx-im/',
  'https://github.com/flybirth/linkx-im.git/',
  'https://github.com:443/flybirth/linkx-im.git',
  'https://x-access-token:SYNTHETIC_CREDENTIAL@github.com/flybirth/linkx-im',
  'https://x-access-token:SYNTHETIC_CREDENTIAL@github.com/flybirth/linkx-im.git/',
  'https://SYNTHETIC_CREDENTIAL@github.com/flybirth/linkx-im',
  'https://user:synthetic%40credential@github.com/flybirth/linkx-im.git',
  'https://GitHub.com/FlyBirth/Linkx-IM.git',
  'git@github.com:flybirth/linkx-im',
  'git@github.com:flybirth/linkx-im.git',
  'git@github.com:flybirth/linkx-im.git/',
  'git@github.com:/flybirth/linkx-im.git',
  'ssh://git@github.com/flybirth/linkx-im',
  'ssh://git@github.com/flybirth/linkx-im.git',
  'ssh://git@github.com:22/flybirth/linkx-im.git/',
  'ssh://git@ssh.github.com:443/flybirth/linkx-im.git',
];

for (const [index, origin] of accepted.entries()) {
  test(`accepts legitimate repository transport variant ${index + 1}`, () => {
    const check = inspectCheckoutOrigin(origin);
    assert.equal(check.accepted, true);
    assert.equal(check.reason, 'verified');
    assert.doesNotMatch(JSON.stringify(check), /SYNTHETIC|credential|x-access-token/);
  });
}

const rejected = [
  '', null, ' '.repeat(3), 'x'.repeat(8193),
  'http://github.com/flybirth/linkx-im.git',
  'git://github.com/flybirth/linkx-im.git',
  'file:///flybirth/linkx-im.git',
  '/tmp/flybirth/linkx-im.git',
  'https://github.com.attacker.example/flybirth/linkx-im.git',
  'https://github.com@attacker.example/flybirth/linkx-im.git',
  'https://attacker.example/path/@github.com/flybirth/linkx-im.git',
  'https://%67ithub.com/flybirth/linkx-im.git',
  'https://user@other@github.com/flybirth/linkx-im.git',
  'https://github.com./flybirth/linkx-im.git',
  'https://github.com:444/flybirth/linkx-im.git',
  'https://ssh.github.com/flybirth/linkx-im.git',
  'https://github.com/other/linkx-im.git',
  'https://github.com/flybirth/linkx-im-other.git',
  'https://github.com/flybirth/linkx-im.git/other',
  'https://github.com/flybirth/linkx-im.git//',
  'https://github.com//flybirth/linkx-im.git',
  'https://github.com/other/../flybirth/linkx-im.git',
  'https://github.com/other/%2e%2e/flybirth/linkx-im.git',
  'https://github.com/flybirth%2flinkx-im.git',
  'https://github.com/flybirth/linkx-im.git?token=SYNTHETIC_CREDENTIAL',
  'https://github.com/flybirth/linkx-im.git#SYNTHETIC_CREDENTIAL',
  'https://github.com\\@attacker.example/flybirth/linkx-im.git',
  'https://github.com/flybirth/linkx-im.git\n',
  'git@attacker.example:flybirth/linkx-im.git',
  'git@github.com:other/linkx-im.git',
  'git@github.com:flybirth/linkx-im.git;echo-untrusted',
  'ssh://other@github.com/flybirth/linkx-im.git',
  'ssh://git:SYNTHETIC_CREDENTIAL@github.com/flybirth/linkx-im.git',
  'ssh://git@github.com:2222/flybirth/linkx-im.git',
  'ssh://git@ssh.github.com:22/flybirth/linkx-im.git',
];

for (const [index, origin] of rejected.entries()) {
  test(`rejects wrong identity or ambiguous transport ${index + 1}`, () => {
    const check = inspectCheckoutOrigin(origin);
    assert.equal(check.accepted, false);
    assert.doesNotMatch(JSON.stringify(check), /SYNTHETIC|attacker|other\/linkx/);
  });
}

const cli = fileURLToPath(new URL('./checkout-origin.mjs', import.meta.url));
test('stdin CLI accepts credentials without leaking them', () => {
  const run = spawnSync(process.execPath, [cli], {
    input: accepted[5], encoding: 'utf8', timeout: 10000,
  });
  assert.equal(run.status, 0, run.stderr);
  assert.match(run.stdout, /Repository identity verified: github\.com\/flybirth\/linkx-im/);
  assert.doesNotMatch(run.stdout + run.stderr, /SYNTHETIC|x-access-token|https:\/\//);
});

test('rejected origin exposes a fixed reason, never raw credentials or path', () => {
  const run = spawnSync(process.execPath, [cli], {
    input: 'https://x-access-token:SYNTHETIC_CREDENTIAL@github.com/PRIVATE_OWNER/PRIVATE_REPO',
    encoding: 'utf8', timeout: 10000,
  });
  assert.equal(run.status, 2);
  assert.match(run.stderr, /reason=unexpected_repository/);
  assert.doesNotMatch(run.stdout + run.stderr, /SYNTHETIC|PRIVATE_|x-access-token/);
});

test('CLI refuses command-line arguments without echoing them', () => {
  const run = spawnSync(process.execPath, [cli, 'SYNTHETIC_CREDENTIAL'], {
    encoding: 'utf8', timeout: 10000,
  });
  assert.equal(run.status, 64);
  assert.doesNotMatch(run.stdout + run.stderr, /SYNTHETIC/);
});
