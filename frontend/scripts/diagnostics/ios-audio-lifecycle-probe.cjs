// Diagnostic only: executes current UTS method bodies with a mocked TRTC driver.
// This is NOT an iPhone, an iOS build, or an AudioUnit failure reproduction.
// Run from the repo: node frontend/scripts/diagnostics/ios-audio-lifecycle-probe.cjs
// Known-failing diagnostic: 2 pass / 4 fail at the source commit in the evidence JSON.
// Intentionally separate from release checks; failures are NOT a verified customer-device reproduction.
const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');
const { test } = require('node:test');

const repo = process.argv[2] ? path.resolve(process.argv[2]) : path.resolve(__dirname, '../../..');
const source = fs.readFileSync(path.join(repo, 'frontend/uni_modules/Linkx-TRTC/utssdk/app-ios/session.uts'), 'utf8');
const callKitSource = fs.readFileSync(path.join(repo, 'frontend/scripts/patch-ios-callkit.mjs'), 'utf8');
function method(name, params = []) {
  const match = source.match(new RegExp('^  ' + name + '\\([^\\n]*\\) \\{\\r?\\n([\\s\\S]*?)^  \\}', 'm'));
  assert.ok(match, `Current source method ${name} must be found`);
  // Strip only a UTS callback return-type annotation so the body parses in JS.
  // The screen-capture branch containing it is not exercised by these probes.
  const body = match[1].replace(/\(\)\s*:\s*void\s*=>/g, '() =>');
  const execute = new Function(...params, 'TRTCAudioQuality', body);
  return function (...args) { return execute.call(this, ...args, { speech: 'speech' }); };
}
function makeSession() {
  const trace = [];
  const state = {
    entering: true, inRoom: false, videoEnabled: false, audioStarted: false,
    callKitAudioActive: false, callKitAudioApplied: false, muted: false, held: false,
    screenCapturePending: false, trace,
    cloud: {
      startLocalAudio() { trace.push('start'); },
      stopLocalAudio() { trace.push('stop'); },
      muteLocalAudio() {}, muteAllRemoteAudio() {},
    },
    applyAudioRoute() {}, emit() {},
    handleEnterFailure() { this.entering = false; this.inRoom = false; },
    rejectEnter() {},
    handleEnterSuccess: method('handleEnterSuccess'),
    syncCallKitAudioSession: method('syncCallKitAudioSession', ['active']),
    handleError: method('handleError', ['code', 'message']),
  };
  return state;
}
function nativeActivation(session) {
  // Model just the explicit TRTC side effect in the native CallKit callback.
  const callback = callKitSource.match(/- \(void\)provider:\(CXProvider \*\)provider didActivateAudioSession:[\s\S]*?\n\}/)?.[0];
  assert.ok(callback, 'Current native activation callback must be found');
  if (callback.includes('[[TRTCCloud sharedInstance] startLocalAudio:TRTCAudioQualitySpeech]')) {
    session.cloud.startLocalAudio();
  }
}

test('control: normal room entry requests audio once', () => {
  const s = makeSession();
  s.handleEnterSuccess();
  assert.deepEqual(s.trace, ['start']);
});

test('CallKit-managed call: entry before activation must defer recording', () => {
  const s = makeSession();
  s.syncCallKitAudioSession(false);
  s.handleEnterSuccess();
  assert.deepEqual(s.trace, [], 'Actual source requests recording while CallKit is still inactive');
});

test('entry then native activation then bridge sync must not duplicate startup', () => {
  const s = makeSession();
  s.handleEnterSuccess();
  nativeActivation(s);
  s.syncCallKitAudioSession(true);
  assert.deepEqual(s.trace, ['start'], 'Actual audio command sequence: ' + s.trace.join(' -> '));
});

test('native activation before entry must not duplicate startup', () => {
  const s = makeSession();
  nativeActivation(s);
  s.syncCallKitAudioSession(true);
  s.handleEnterSuccess();
  s.syncCallKitAudioSession(true);
  assert.deepEqual(s.trace, ['start'], 'Actual audio command sequence: ' + s.trace.join(' -> '));
});

test('reported recording failure must not leave audioStarted=true', () => {
  const s = makeSession();
  s.handleEnterSuccess();
  // Inject an SDK failure event; does not simulate the cause inside AudioUnit.
  s.handleError(-1302, 'AudioUnitRecorder start failed.');
  assert.equal(s.audioStarted, false, 'Actual source retains audioStarted=true after the failure event');
});

test('control: repeated active-state bridge sync is idempotent after the first sync', () => {
  const s = makeSession();
  s.handleEnterSuccess();
  s.syncCallKitAudioSession(true);
  const trace = s.trace.slice();
  s.syncCallKitAudioSession(true);
  assert.deepEqual(s.trace, trace);
});
