import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';
import { runCommand, runOfflineSmoke, sanitizeLog, selectSimulator, validateOfflineReport } from './run-ios-offline-smoke.mjs';

const root = resolve('synthetic-repository');
const clientRoot = join(root, 'frontend', 'flutter');
const runId = '11111111-2222-3333-4444-555555555555';
const createdUuid = 'AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE';
const existingUuid = '99999999-8888-7777-6666-555555555555';
const runtimeId = 'com.apple.CoreSimulator.SimRuntime.iOS-26-6';
const typeId = 'com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro';
const name = `LINKX-offline-${runId}`;
const runtime = { identifier: runtimeId, version: '26.6', isAvailable: true, supportedDeviceTypes: [{ identifier: typeId }] };
const type = { identifier: typeId, name: 'iPhone 17 Pro' };
const report = () => ({
  fixture: { offline: true, profile_mode: false },
  safety: { business_http_requests: 0, messages_sent: 0, unexpected_native_calls: [] },
  inbox_scroll_frames: { frame_count: 123 },
  tab_switch_frames: { frame_count: 65 },
  chat_open_scroll_keyboard_frames: { frame_count: 234 },
});
const ok = stdout => ({ code: 0, stdout, stderr: '' });

function harness({ override, origin = 'https://x-access-token:SYNTHETIC_SECRET@github.com/flybirth/linkx-im.git', listRuntimes, listTypes, loadReport = async () => report() } = {}) {
  const commands = [], logs = [], owned = [], existing = [
    { name: 'User personal phone', udid: existingUuid, state: 'Booted', deviceTypeIdentifier: typeId },
  ];
  let drives = 0;
  const runner = async (command, args, options) => {
    commands.push({ command, args, options });
    if (override) {
      const response = await override({ command, args, options, owned, existing });
      if (response) return response;
    }
    if (command === 'git') return ok(args[0] === 'rev-parse' ? root : origin);
    if (command === 'flutter') { drives++; return ok('All tests passed.'); }
    assert.equal(command, 'xcrun');
    assert.equal(args[0], 'simctl');
    if (args[1] === 'list') {
      if (args[2] === 'runtimes') return ok(JSON.stringify({ runtimes: listRuntimes ?? [runtime] }));
      if (args[2] === 'devicetypes') return ok(JSON.stringify({ devicetypes: listTypes ?? [type] }));
      assert.equal(args[2], 'devices');
      return ok(JSON.stringify({ devices: { [runtimeId]: [...existing, ...owned] } }));
    }
    if (args[1] === 'create') {
      owned.push({ name: args[2], udid: createdUuid, state: 'Shutdown', deviceTypeIdentifier: args[3] });
      return ok(`${createdUuid}\n`);
    }
    assert.equal(args[2], createdUuid, 'Never act on an existing device or a broad selector');
    if (args[1] === 'boot') owned[0].state = 'Booted';
    else if (args[1] === 'shutdown') owned[0].state = 'Shutdown';
    else if (args[1] === 'delete') owned.length = 0;
    else assert.equal(args[1], 'bootstatus');
    return ok('');
  };
  return {
    commands, logs, owned, existing, get drives() { return drives; },
    run: options => runOfflineSmoke({ platform: 'darwin', clientRoot, runner, resolveRealpath: async path => path,
      runId, loadReport, log: async value => logs.push(value), ...options }),
  };
}

test('selects newest available compatible iPhone, ignoring unavailable and other platforms', () => {
  const older = { ...runtime, identifier: runtimeId.replace('26-6', '18-5'), version: '18.5' };
  const unavailable = { ...runtime, version: '27.0', isAvailable: false };
  assert.deepEqual(selectSimulator([older, unavailable, runtime], [type]), { runtime: runtimeId, deviceType: typeId });
});
test('selects a runtime supported by the phone instead of blindly choosing latest', () => {
  const mismatch = { ...runtime, identifier: runtimeId.replace('26-6', '27-0'), version: '27.0', supportedDeviceTypes: [] };
  assert.deepEqual(selectSimulator([mismatch, runtime], [type]), { runtime: runtimeId, deviceType: typeId });
});
test('supports older catalogs with explicit numeric runtime bounds', () => {
  const { supportedDeviceTypes, ...without } = runtime;
  const bounded = { ...type, minRuntimeVersion: 26 * 65536, maxRuntimeVersion: 4294967295 };
  assert.equal(selectSimulator([without], [bounded]).deviceType, typeId);
  assert.throws(() => selectSimulator([without], [{ ...bounded, maxRuntimeVersion: 25 * 65536 }]), /no_compatible/);
});
test('fails closed when compatibility evidence or iPhone runtime is missing', () => {
  for (const runtimes of [[], [{ ...runtime, isAvailable: false }], [{ ...runtime, identifier: 'com.apple.CoreSimulator.SimRuntime.tvOS-26-6' }]]) {
    assert.throws(() => selectSimulator(runtimes, [type]), /no_compatible/);
  }
  assert.throws(() => selectSimulator([runtime], [{ ...type, identifier: 'physical-device' }]), /no_compatible/);
  assert.throws(() => selectSimulator(undefined, []), /invalid_simulator_catalog/);
});
test('non-Mac execution does not even inspect a device or repository', async () => {
  const fake = harness();
  const result = await fake.run({ platform: 'win32' });
  assert.equal(result.status, 'failed');
  assert.match(result.reason, /macos_required/);
  assert.equal(fake.commands.length, 0);
});
test('rejects wrong origin or client directory before simulator operations', async () => {
  const wrongOrigin = harness({ origin: 'https://github.com/elsewhere/private.git' });
  const a = await wrongOrigin.run();
  assert.equal(a.reason, 'checkout_origin_not_linkx');
  assert.equal(wrongOrigin.commands.some(item => item.command === 'xcrun'), false);
  const wrongPath = harness();
  const b = await wrongPath.run({ clientRoot: root });
  assert.equal(b.reason, 'noncanonical_client_directory');
  assert.equal(wrongPath.commands.some(item => item.command === 'xcrun'), false);
});
test('new disposable simulator runs only offline target and is deleted, existing phone untouched', async () => {
  const fake = harness();
  const result = await fake.run();
  assert.equal(result.exitCode, 0);
  assert.equal(result.status, 'passed_offline_ui_only');
  assert.equal(result.cleanup.deleted, true);
  assert.equal(result.performanceAccepted, false);
  assert.equal(result.releaseAccepted, false);
  assert.equal(result.realDeviceVerified, false);
  assert.equal(fake.owned.length, 0);
  assert.equal(fake.existing[0].state, 'Booted');
  const drive = fake.commands.find(item => item.command === 'flutter');
  assert.deepEqual(drive.args, ['drive', '--debug', '--no-pub', '-d', createdUuid,
    '--driver=test_driver/integration_test.dart', '--target=integration_test/smoothness_test.dart']);
  assert.equal(drive.options.timeoutMs, 20 * 60000);
  assert.doesNotMatch(fake.logs.join(''), /SYNTHETIC_SECRET|x-access-token/);
});
test('name collision never creates, boots, or deletes an existing simulator', async () => {
  const fake = harness();
  fake.existing[0].name = name;
  const result = await fake.run();
  assert.equal(result.reason, 'simulator_name_already_exists');
  assert.equal(result.cleanup.attempted, false);
  assert.equal(fake.commands.filter(item => ['create', 'delete', 'boot'].includes(item.args[1])).length, 0);
});
test('fixture report must prove no HTTP, sends, or unexpected native calls', () => {
  for (const change of [
    value => { value.fixture.offline = false; },
    value => { value.fixture.profile_mode = true; },
    value => { value.safety.business_http_requests = 1; },
    value => { value.safety.messages_sent = 1; },
    value => { value.safety.unexpected_native_calls = ['login']; },
    value => { delete value.tab_switch_frames; },
  ]) {
    const value = report(); change(value);
    assert.throws(() => validateOfflineReport(value), /offline_report/);
  }
  const value = report(); value.secret = 'SHOULD_NOT_COPY';
  assert.doesNotMatch(JSON.stringify(validateOfflineReport(value)), /SHOULD_NOT_COPY/);
});
test('stale or missing report fails and still cleans the owned simulator', async () => {
  const fake = harness({ loadReport: async () => { throw new Error('missing_stale_or_oversized_offline_report'); } });
  const result = await fake.run();
  assert.equal(result.exitCode, 1);
  assert.equal(result.failureStage, 'validate_offline_report');
  assert.equal(result.cleanup.deleted, true);
});
for (const failingStep of ['boot', 'bootstatus', 'flutter']) {
  test(`${failingStep} error retains failing exit and cleans only owned UUID`, async () => {
    const fake = harness({ override: ({ command, args }) =>
      (failingStep === 'flutter' ? command === 'flutter' : args[1] === failingStep)
        ? { code: 7, stdout: '', stderr: 'synthetic failure' } : null });
    const result = await fake.run();
    assert.equal(result.exitCode, 7);
    assert.equal(result.status, 'failed');
    assert.equal(result.cleanup.deleted, true);
  });
}
test('timed out drive is not masked by successful cleanup', async () => {
  const fake = harness({ override: ({ command }) => command === 'flutter' ? { code: 124, timedOut: true } : null });
  const result = await fake.run();
  assert.equal(result.exitCode, 124);
  assert.equal(result.reason, 'command_timed_out');
  assert.equal(result.cleanup.deleted, true);
});
test('cancelled drive permits cleanup despite aborted outer signal', async () => {
  const abort = new AbortController();
  const fake = harness({ override: ({ command }) => {
    if (command !== 'flutter') return null;
    abort.abort(); return { code: 130, aborted: true };
  } });
  const result = await fake.run({ signal: abort.signal });
  assert.equal(result.exitCode, 130);
  assert.equal(result.cleanup.deleted, true);
  for (const item of fake.commands.filter(item => ['shutdown', 'delete'].includes(item.args[1]))) assert.equal(item.options.signal, undefined);
});
test('partial create timeout recovers exact random name and cleans without touching old phones', async () => {
  const fake = harness({ override: ({ args, owned }) => {
    if (args[1] !== 'create') return null;
    owned.push({ name, udid: createdUuid, state: 'Shutdown', deviceTypeIdentifier: typeId });
    return { code: 124, timedOut: true };
  } });
  const result = await fake.run();
  assert.equal(result.exitCode, 124);
  assert.equal(result.cleanup.deleted, true);
  assert.equal(fake.drives, 0);
});
test('untrusted create output cannot authorize an existing UUID', async () => {
  const fake = harness({ override: ({ args }) => args[1] === 'create' ? ok(existingUuid) : null });
  const result = await fake.run();
  assert.equal(result.reason, 'invalid_new_simulator_uuid');
  assert.equal(fake.commands.some(item => item.args[1] === 'delete'), false);
});
test('created simulator type mismatch is never booted, targeted, or deleted', async () => {
  const fake = harness({ override: ({ args, owned }) => {
    if (args[1] !== 'create') return null;
    owned.push({ name, udid: createdUuid, state: 'Shutdown', deviceTypeIdentifier: 'different-type' });
    return ok(createdUuid);
  } });
  const result = await fake.run();
  assert.equal(result.reason, 'created_simulator_identity_mismatch');
  assert.equal(fake.drives, 0);
  assert.equal(fake.commands.some(item => ['delete', 'boot'].includes(item.args[1])), false);
});
test('delete failure makes a successful UI run fail', async () => {
  const fake = harness({ override: ({ args }) => args[1] === 'delete' ? { code: 9 } : null });
  const result = await fake.run();
  assert.equal(result.exitCode, 1);
  assert.equal(result.status, 'failed');
  assert.equal(result.reason, 'simulator_cleanup_failed');
  assert.equal(result.cleanup.failed, true);
});
test('shutdown failure remains a failure, but deletion is still attempted', async () => {
  const fake = harness({ override: ({ args }) => args[1] === 'shutdown' ? { code: 8 } : null });
  const result = await fake.run();
  assert.equal(result.exitCode, 1);
  assert.equal(result.reason, 'simulator_shutdown_failed');
  assert.equal(result.cleanup.shutdownFailed, true);
  assert.equal(result.cleanup.deleted, true);
});
test('log write failure cannot suppress required simulator cleanup or yield success', async () => {
  const fake = harness();
  const result = await fake.run({ log: async () => { throw new Error('synthetic full disk'); } });
  assert.equal(result.exitCode, 1);
  assert.equal(result.reason, 'evidence_log_write_failed');
  assert.equal(result.cleanup.deleted, true);
});
test('cannot claim deletion until the owned UUID disappears from simctl', async () => {
  const fake = harness({ override: ({ args }) => args[1] === 'delete' ? ok('') : null });
  const result = await fake.run();
  assert.equal(result.status, 'failed');
  assert.equal(result.cleanup.deleted, false);
});
test('log sanitizer drops URL credentials, query signatures, JSON secret values, and bearer tokens', () => {
  const raw = 'https://user:SYNTHETIC_PASSWORD@github.com/flybirth/linkx-im?token=SYNTHETIC_TOKEN Bearer SYNTHETIC_BEARER {"txSecret":"SYNTHETIC_SIG"}';
  assert.doesNotMatch(sanitizeLog(raw), /SYNTHETIC_/);
  assert.match(sanitizeLog(raw), /github.com\/flybirth\/linkx-im/);
});
test('real subprocess is bounded on timeout and captures failed exit', async () => {
  const timeout = await runCommand(process.execPath, ['-e', 'setInterval(() => {}, 1000)'], { timeoutMs: 80 });
  assert.equal(timeout.code, 124); assert.equal(timeout.timedOut, true);
  const failed = await runCommand(process.execPath, ['-e', 'process.exit(6)']);
  assert.equal(failed.code, 6);
});
test('real subprocess bounds memory and reports truncation', async () => {
  const result = await runCommand(process.execPath, ['-e', "process.stdout.write('X'.repeat(2*1024*1024))"]);
  assert.equal(result.code, 0);
  assert.equal(result.truncated, true);
  assert.equal(result.stdout.length, 1024 * 1024);
});
test('real subprocess abort and missing executable fail closed', async () => {
  const abort = new AbortController(); abort.abort();
  assert.equal((await runCommand('never-executed', [], { signal: abort.signal })).code, 130);
  const missing = await runCommand('linkx-nonexistent-synthetic-command', []);
  assert.equal(missing.spawnFailed, true);
  assert.notEqual(missing.code, 0);
});
test('CLI requires explicit run and blocks Windows/Linux before filesystem/device changes', () => {
  const file = fileURLToPath(new URL('./run-ios-offline-smoke.mjs', import.meta.url));
  const noArgs = spawnSync(process.execPath, [file], { encoding: 'utf8' });
  assert.equal(noArgs.status, 64);
  if (process.platform !== 'darwin') {
    const run = spawnSync(process.execPath, [file, '--run'], { encoding: 'utf8' });
    assert.equal(run.status, 2);
    assert.match(run.stderr, /no device or filesystem action/);
  }
});
test('fixed smoke target uses mock fixtures, not product startup or native probes', () => {
  const source = readFileSync(new URL('./run-ios-offline-smoke.mjs', import.meta.url), 'utf8');
  assert.doesNotMatch(source, /--dart-define|--profile|--release|--allowProvisioningUpdates|delete', 'all|shutdown', 'all/);
  const target = readFileSync(new URL('../../integration_test/smoothness_test.dart', import.meta.url), 'utf8');
  assert.match(target, /setMockMethodCallHandler/);
  assert.match(target, /expect\(fixture.adapter.requests, isEmpty\)/);
  assert.match(target, /expect\(unexpectedNativeCalls, isEmpty\)/);
  assert.doesNotMatch(target, /import ['"][^'"]*\/main.dart/);
});
