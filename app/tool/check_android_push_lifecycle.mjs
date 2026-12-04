// Source-contract regression checks only: Android service timing still needs
// device verification. Run with: node --test tool/check_android_push_lifecycle.mjs
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

const source = readFileSync(new URL(
  '../android/app/src/main/kotlin/buzz/linkx/linkx_flutter/LinkxPush.kt',
  import.meta.url,
), 'utf8');
const between = (start, end) => {
  const offset = source.indexOf(start);
  assert.notEqual(offset, -1, `Missing ${start}`);
  const limit = source.indexOf(end, offset + start.length);
  assert.notEqual(limit, -1, `Missing ${end}`);
  return source.slice(offset, limit);
};
const configure = between('fun configure(', 'fun start(');
const stop = between('fun stop(', 'fun capture(');
const create = between('override fun onCreate()', 'override fun onStartCommand(');
const command = between('override fun onStartCommand(', 'private fun promoteForeground(');
const promote = between('private fun promoteForeground(', 'private fun stopConnection(');
const shutdown = between('private fun stopConnection(', 'private fun builder(');

test('reconfiguration does not race stopService against foreground start', () => {
  assert.doesNotMatch(configure, /\bstop\(context\)/);
  assert.doesNotMatch(source, /context\.stopService\(/);
  assert.match(configure, /editor\.clear\(\)/);
  assert.match(configure, /cancelAll\(\)/);
  assert.match(configure, /start\(context, refresh = true\)/);
});

test('logout reconciles an already requested service without starting a new FGS', () => {
  assert.match(stop, /prefs\(context\)\.edit\(\)\.clear\(\)\.commit\(\)/);
  assert.match(stop, /if \(serviceRequested\)/);
  assert.match(stop, /context\.startService\(/);
  assert.doesNotMatch(stop, /startForegroundService\(/);
  assert.match(stop, /cancelAll\(\)/);
});

test('every start command promotes before credentials, network or enabled branching', () => {
  const promotion = command.indexOf('if (!promoteForeground(startId))');
  assert.ok(promotion >= 0);
  for (const later of ['prefs.getBoolean', 'LinkxPush.credential', 'registerDefaultNetworkCallback', 'connect()']) {
    assert.ok(command.indexOf(later) > promotion, `${later} ran before promotion`);
  }
  assert.match(promote, /startForeground\(7100,/);
});

test('disabled, empty user or missing credential shuts down without connection work', () => {
  assert.match(command, /!prefs\.getBoolean\("enabled", false\).*isNullOrBlank\(\).*credential\(this\)\.isEmpty\(\)/);
  assert.match(command, /stopConnection\(startId\)\s+return START_NOT_STICKY/);
  assert.ok(command.indexOf('stopConnection(startId)') < command.indexOf('connect()'));
});

test('promotion rejection cancels work instead of leaving a live timer', () => {
  assert.match(promote, /catch \(_: Exception\) \{\s+stopConnection\(startId\)/);
  assert.match(promote, /state\("background_restricted"\)\s+false/);
  for (const cancellation of ['stopped = true', 'removeCallbacks(heartbeat)', 'removeCallbacks(reconnect)', 'reset()', 'cancelCall()']) {
    assert.ok(shutdown.indexOf(cancellation) < shutdown.indexOf('stopSelfResult(startId)'));
  }
});

test('older stop cannot hard-stop a newer pending start', () => {
  assert.doesNotMatch(source, /\bstopSelf\(\s*\)/);
  assert.match(shutdown, /if \(stopSelfResult\(startId\)\) \{/);
  assert.ok(shutdown.indexOf('stopForeground(') > shutdown.indexOf('if (stopSelfResult(startId))'));
  assert.match(command, /lastStartId = startId/);
});

test('client construction and heartbeat are deferred until promotion', () => {
  assert.match(source, /private val clientHolder = lazy \{/);
  assert.doesNotMatch(create, /handler\.post\(heartbeat\)|registerDefaultNetworkCallback|connect\(\)/);
  assert.match(command, /handler\.removeCallbacks\(heartbeat\)\s+handler\.post\(heartbeat\)/);
  assert.match(source, /if \(clientHolder\.isInitialized\(\)\)/);
});

test('refresh clears the old socket and ringing call before reconnection', () => {
  assert.match(command, /getBooleanExtra\("refresh", false\).*rejected = false; cancelCall\(\); reset\(\)/);
  assert.match(command, /stopped = false/);
});

test('heartbeat observes logout even if Android rejects the stop command', () => {
  const heartbeat = between('private val heartbeat = object', 'private val reconnect =');
  assert.match(heartbeat, /!prefs\.getBoolean\("enabled", false\)/);
  assert.match(heartbeat, /stopConnection\(lastStartId\)\s+return/);
});
