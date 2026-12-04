// macOS CI only. Runs the synthetic UI entrypoint, NOT lib/main.dart or a real
// login. Creates its own simulator; never targets an existing/physical device.
import { spawn } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { mkdir, mkdtemp, readFile, realpath, stat, writeFile } from 'node:fs/promises';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { inspectCheckoutOrigin } from './checkout-origin.mjs';

const uuidPattern = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const runtimePattern = /^com\.apple\.CoreSimulator\.SimRuntime\.iOS-\d+(?:-\d+)*$/;
const typePattern = /^com\.apple\.CoreSimulator\.SimDeviceType\.iPhone-[A-Za-z0-9-]+$/;
const maxOutput = 1024 * 1024;
const versionNumber = value => {
  const parts = String(value).split('.').map(Number);
  if (parts.length > 3 || parts.some(part => !Number.isInteger(part) || part < 0 || part > 255)) return NaN;
  return (parts[0] * 65536) + ((parts[1] ?? 0) * 256) + (parts[2] ?? 0);
};
const fail = code => { throw new Error(code); };

export function selectSimulator(runtimes, deviceTypes) {
  if (!Array.isArray(runtimes) || !Array.isArray(deviceTypes)) fail('invalid_simulator_catalog');
  const available = runtimes.filter(runtime => runtime.isAvailable === true && runtimePattern.test(runtime.identifier))
    .sort((a, b) => versionNumber(b.version) - versionNumber(a.version));
  for (const runtime of available) {
    const version = versionNumber(runtime.version);
    if (!Number.isFinite(version)) continue;
    const compatible = deviceTypes.filter(type => {
      if (!typePattern.test(type.identifier) || !/^iPhone\b/.test(type.name)) return false;
      if (Array.isArray(runtime.supportedDeviceTypes)) {
        return runtime.supportedDeviceTypes.some(item => (typeof item === 'string' ? item : item.identifier) === type.identifier);
      }
      // Older simctl catalogs omit supportedDeviceTypes. Require explicit
      // version bounds rather than guessing an incompatible phone/runtime.
      const min = type.minRuntimeVersion ?? versionNumber(type.minRuntimeVersionString);
      const max = type.maxRuntimeVersion ?? versionNumber(type.maxRuntimeVersionString);
      return Number.isFinite(min) && Number.isFinite(max) && min <= version && version <= max;
    }).sort((a, b) => b.name.localeCompare(a.name, 'en', { numeric: true }));
    if (compatible.length) return { runtime: runtime.identifier, deviceType: compatible[0].identifier };
  }
  fail('no_compatible_available_iphone_runtime');
}

export function sanitizeLog(value) {
  return String(value)
    .replace(/\u001b\[[0-?]*[ -/]*[@-~]/g, '')
    .replace(/\b(?:https?|wss?|webrtc|ssh):\/\/[^\s<>"']+/gi, raw => {
      try {
        const url = new URL(raw);
        url.username = ''; url.password = ''; url.search = ''; url.hash = '';
        return `${url.origin}${url.pathname}`;
      } catch { return '[URL omitted]'; }
    })
    .replace(/\b(Bearer\s+)[^\s,;]+/gi, '$1[redacted]')
    .replace(/((?:access[_-]?token|refresh[_-]?token|userSig|txSecret|password|authorization|secret|api[_-]?key)["']?\s*[=:]\s*)[^\s,;]+/gi, '$1[redacted]')
    .replace(/\b(?:gh[pousr]_[A-Za-z0-9_]+|github_pat_[A-Za-z0-9_]+)\b/g, '[redacted]');
}

// Every child is bounded, including boot and cleanup. Kill only the process
// group created for this command; never use killall/pkill or shutdown all.
export function runCommand(command, args, { cwd, timeoutMs = 60000, signal } = {}) {
  return new Promise(resolveRun => {
    if (signal?.aborted) return resolveRun({ code: 130, aborted: true, stdout: '', stderr: '' });
    let stdout = '', stderr = '', timedOut = false, aborted = false, truncated = false;
    let child, killTimer, timer, finished = false;
    const finish = (code, spawnFailed = false) => {
      if (finished) return;
      finished = true;
      clearTimeout(timer); clearTimeout(killTimer);
      signal?.removeEventListener('abort', abort);
      if ((timedOut || aborted) && process.platform === 'darwin' && child?.pid) {
        try { process.kill(-child.pid, 'SIGKILL'); } catch { /* Group already exited. */ }
      }
      resolveRun({ code: timedOut ? 124 : aborted ? 130 : code ?? 1, stdout, stderr, timedOut, aborted, truncated, spawnFailed });
    };
    const stop = () => {
      const kill = signalName => {
        try {
          if (process.platform === 'darwin') process.kill(-child.pid, signalName);
          else child.kill(signalName);
        } catch { /* Already exited. */ }
      };
      kill('SIGTERM');
      killTimer = setTimeout(() => kill('SIGKILL'), 3000);
    };
    const abort = () => { aborted = true; stop(); };
    try {
      child = spawn(command, args, { cwd, shell: false, detached: process.platform === 'darwin', stdio: ['ignore', 'pipe', 'pipe'] });
    } catch { finish(1, true); return; }
    const append = (current, chunk) => {
      const value = current + chunk;
      if (value.length > maxOutput) truncated = true;
      return value.slice(-maxOutput);
    };
    child.stdout.setEncoding('utf8'); child.stderr.setEncoding('utf8');
    child.stdout.on('data', chunk => { stdout = append(stdout, chunk); });
    child.stderr.on('data', chunk => { stderr = append(stderr, chunk); });
    child.on('error', () => finish(1, true));
    child.on('close', code => finish(code));
    timer = setTimeout(() => { timedOut = true; stop(); }, timeoutMs);
    signal?.addEventListener('abort', abort, { once: true });
  });
}

function parseDevices(value) {
  const catalog = JSON.parse(value);
  if (!catalog.devices || typeof catalog.devices !== 'object' || Array.isArray(catalog.devices)) fail('invalid_device_catalog');
  return Object.entries(catalog.devices).flatMap(([runtime, devices]) => {
    if (!Array.isArray(devices)) fail('invalid_device_catalog');
    return devices.map(device => ({ ...device, runtime }));
  });
}

export function validateOfflineReport(report) {
  if (report?.fixture?.offline !== true || report.fixture.profile_mode !== false ||
      report?.safety?.business_http_requests !== 0 || report.safety.messages_sent !== 0 ||
      !Array.isArray(report.safety.unexpected_native_calls) || report.safety.unexpected_native_calls.length) {
    fail('offline_report_safety_assertions_missing_or_failed');
  }
  const scenarios = ['inbox_scroll', 'tab_switch', 'chat_open_scroll_keyboard'];
  const frames = {};
  for (const scenario of scenarios) {
    const count = report[`${scenario}_frames`]?.frame_count;
    if (!Number.isInteger(count) || count <= 0) fail('offline_report_scenario_missing');
    frames[scenario] = count;
  }
  // Copy only allowlisted aggregate metadata, never traces, URLs or payloads.
  return { scenarios, measuredFrames: frames, businessHttpRequests: 0, messagesSent: 0, unexpectedNativeCalls: 0 };
}

export async function runOfflineSmoke({
  platform = process.platform, clientRoot, runner = runCommand, resolveRealpath = realpath,
  loadReport, log = async () => {}, signal, runId = randomUUID(), now = () => Date.now(),
}) {
  const result = {
    scope: 'ios-simulator-offline-ui-smoke', status: 'failed', exitCode: 1,
    startedUtc: new Date(now()).toISOString(), debugMode: true,
    fullApplicationVerified: false, realDeviceVerified: false, releaseAccepted: false,
    performanceAccepted: false, signedIpa: false, uploaded: false,
    cleanup: { attempted: false, deleted: false },
  };
  let stage = 'platform', ownedUuid, creationAttempted = false, before = [], selection;
  const name = `LINKX-offline-${runId}`;
  const call = async (label, command, args, { timeoutMs = 60000, privateOutput = false, cleanup = false } = {}) => {
    stage = label;
    const reply = await runner(command, args, { cwd: clientRoot, timeoutMs, signal: cleanup ? undefined : signal });
    if (!privateOutput) {
      try { await log(`[${label}] exit=${reply.code}${reply.truncated ? ' output-tail-only' : ''}\n${sanitizeLog(reply.stdout ?? '')}\n${sanitizeLog(reply.stderr ?? '')}\n`); }
      catch { result.loggingFailed = true; } // A full disk must not prevent cleanup.
    }
    if (reply.code !== 0) {
      const error = new Error(reply.timedOut ? 'command_timed_out' : reply.aborted ? 'cancelled' : 'command_failed');
      error.exitCode = reply.code; throw error;
    }
    return reply.stdout;
  };
  const devices = async cleanup => parseDevices(await call('list_devices', 'xcrun', ['simctl', 'list', 'devices', '--json'], { cleanup }));
  const owned = device => device.name === name && device.runtime === selection?.runtime &&
    device.deviceTypeIdentifier === selection?.deviceType && uuidPattern.test(device.udid) &&
    !before.some(item => item.udid.toLowerCase() === device.udid.toLowerCase());
  try {
    if (platform !== 'darwin') fail('macos_required_no_device_action_performed');
    if (!uuidPattern.test(runId)) fail('invalid_run_id');
    stage = 'repository';
    const root = (await call('repository_root', 'git', ['rev-parse', '--show-toplevel'], { privateOutput: true })).trim();
    const origin = (await call('repository_origin', 'git', ['remote', 'get-url', 'origin'], { privateOutput: true })).trim();
    if (!inspectCheckoutOrigin(origin).accepted) fail('checkout_origin_not_linkx');
    if (await resolveRealpath(clientRoot) !== await resolveRealpath(join(root, 'frontend', 'flutter'))) fail('noncanonical_client_directory');
    const runtimes = JSON.parse(await call('list_runtimes', 'xcrun', ['simctl', 'list', 'runtimes', '--json']));
    const types = JSON.parse(await call('list_device_types', 'xcrun', ['simctl', 'list', 'devicetypes', '--json']));
    selection = selectSimulator(runtimes.runtimes, types.devicetypes);
    result.simulator = selection;
    before = await devices(false);
    if (before.some(device => device.name === name)) fail('simulator_name_already_exists');
    creationAttempted = true;
    const created = (await call('create_simulator', 'xcrun', ['simctl', 'create', name, selection.deviceType, selection.runtime])).trim();
    if (!uuidPattern.test(created) || before.some(device => device.udid.toLowerCase() === created.toLowerCase())) fail('invalid_new_simulator_uuid');
    const verified = (await devices(false)).filter(device => device.udid.toLowerCase() === created.toLowerCase() && owned(device));
    if (verified.length !== 1) fail('created_simulator_identity_mismatch');
    ownedUuid = created;
    result.simulator = { ...selection, uuid: ownedUuid };
    await call('boot_simulator', 'xcrun', ['simctl', 'boot', ownedUuid]);
    await call('wait_for_boot', 'xcrun', ['simctl', 'bootstatus', ownedUuid, '-b'], { timeoutMs: 180000 });
    const reportNotBefore = now();
    await call('flutter_offline_ui', 'flutter', [
      'drive', '--debug', '--no-pub', '-d', ownedUuid,
      '--driver=test_driver/integration_test.dart', '--target=integration_test/smoothness_test.dart',
    ], { timeoutMs: 20 * 60000 });
    stage = 'validate_offline_report';
    result.offlineEvidence = validateOfflineReport(await loadReport(reportNotBefore));
    result.status = 'passed_offline_ui_only'; result.exitCode = 0;
  } catch (error) {
    result.failureStage = stage;
    result.reason = /^[a-z_]+$/.test(error.message) ? error.message : 'step_failed_details_in_log';
    result.exitCode = Number.isInteger(error.exitCode) && error.exitCode > 0 ? error.exitCode : 1;
  } finally {
    if (creationAttempted) {
      result.cleanup.attempted = true;
      try {
        // Creation may have timed out after allocating a device but before
        // returning its UUID. Recover ONLY our random name/type/runtime, never
        // a pre-existing simulator or a broad simctl delete/shutdown selector.
        const matches = (await devices(true)).filter(owned);
        if (matches.length > 1) fail('ambiguous_owned_simulator');
        if (!matches.length) {
          if (ownedUuid) fail('owned_simulator_missing_before_cleanup');
          result.cleanup.noOwnedSimulatorFound = true;
        } else {
          const device = matches[0];
          if (ownedUuid && device.udid.toLowerCase() !== ownedUuid.toLowerCase()) fail('cleanup_identity_mismatch');
          if (device.state !== 'Shutdown') {
            try { await call('shutdown_simulator', 'xcrun', ['simctl', 'shutdown', device.udid], { cleanup: true }); }
            catch {
              result.cleanup.shutdownFailed = true;
              if (!result.exitCode) { result.exitCode = 1; result.reason = 'simulator_shutdown_failed'; }
              result.status = 'failed';
            }
          }
          await call('delete_simulator', 'xcrun', ['simctl', 'delete', device.udid], { cleanup: true });
          if ((await devices(true)).some(item => item.udid.toLowerCase() === device.udid.toLowerCase())) fail('simulator_delete_not_confirmed');
          result.cleanup.deleted = true;
        }
      } catch {
        result.cleanup.failed = true;
        if (!result.exitCode) { result.exitCode = 1; result.reason = 'simulator_cleanup_failed'; }
        result.status = 'failed';
      }
    }
  }
  if (result.loggingFailed) {
    if (!result.exitCode) { result.exitCode = 1; result.reason = 'evidence_log_write_failed'; }
    result.status = 'failed';
  }
  result.finishedUtc = new Date(now()).toISOString();
  return result;
}

async function main() {
  if (process.argv.length !== 3 || process.argv[2] !== '--run') {
    process.stderr.write('Usage: node tool/qa/run-ios-offline-smoke.mjs --run (macOS; new disposable simulator; offline UI only).\n');
    process.exitCode = 64; return;
  }
  if (process.platform !== 'darwin') {
    process.stderr.write('BLOCKED: macOS required; no device or filesystem action performed.\n');
    process.exitCode = 2; return;
  }
  const clientRoot = await realpath(resolve(dirname(fileURLToPath(import.meta.url)), '../..'));
  const outputBase = join(clientRoot, 'build', 'qa-cloud');
  await mkdir(outputBase, { recursive: true });
  const outputDir = await mkdtemp(join(outputBase, 'offline-smoke.'));
  const abort = new AbortController();
  const stop = () => abort.abort();
  process.once('SIGINT', stop); process.once('SIGTERM', stop);
  let logTail = '';
  try {
    const result = await runOfflineSmoke({
      clientRoot, signal: abort.signal,
      log: async text => {
        logTail = (logTail + text).slice(-4 * maxOutput);
        await writeFile(join(outputDir, 'smoke.log'), logTail);
        // Fixed stage labels provide CI progress without echoing raw logs.
        process.stdout.write(`${text.split('\n')[0]}\n`);
      },
      loadReport: async notBefore => {
        const reportPath = join(clientRoot, 'build', 'preview', 'smoothness-profile.json');
        const metadata = await stat(reportPath);
        if (!metadata.isFile() || metadata.size > 32 * maxOutput || metadata.mtimeMs < notBefore) fail('missing_stale_or_oversized_offline_report');
        return JSON.parse(await readFile(reportPath, 'utf8'));
      },
    });
    await writeFile(join(outputDir, 'result.json'), JSON.stringify(result, null, 2) + '\n');
    process.stdout.write(`Offline simulator result: ${result.status}; evidence: ${outputDir}\n`);
    process.exitCode = result.exitCode;
  } finally {
    process.removeListener('SIGINT', stop); process.removeListener('SIGTERM', stop);
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  await main().catch(() => {
    process.stderr.write('Offline simulator runner failed; no release acceptance claimed.\n');
    process.exitCode = 1;
  });
}
