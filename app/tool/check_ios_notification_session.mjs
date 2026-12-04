// Source-contract guardrails only: these do not execute Swift, APNs or CallKit.
// Windows verification cannot replace signing/building and physical iOS tests.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

const read = name => readFileSync(new URL(`../ios/Runner/${name}.swift`, import.meta.url), 'utf8');
const notifications = read('LinkxNotifications');
const callkit = read('LinkxCallKit');
const delegate = read('AppDelegate');
const scene = read('SceneDelegate');
const between = (source, start, end) => {
  const a = source.indexOf(start), b = source.indexOf(end, a + start.length);
  assert.ok(a >= 0 && b > a, `Missing source boundary: ${start} / ${end}`);
  return source.slice(a, b);
};

test('ordinary push stop closes admission before CallKit/system cleanup', () => {
  const stop = between(notifications, 'case "stop":', 'default:');
  assert.ok(stop.indexOf('self.generation += 1') < stop.indexOf('LinkxCallKit.shared.stop()'));
  assert.ok(stop.indexOf('self.defaults.set(false, forKey: self.enabledKey)') < stop.indexOf('LinkxCallKit.shared.stop()'));
  for (const key of ['ownerKey', 'tokenKey', 'tokenEnvironmentKey', 'enabledSinceKey']) {
    assert.match(stop, new RegExp(`removeObject\\(forKey: self\\.${key}\\)`));
  }
  assert.match(stop, /self\.clearNotifications\(\)/);
  assert.match(stop, /UIApplication\.shared\.unregisterForRemoteNotifications\(\)/);
  assert.match(notifications, /removeAllDeliveredNotifications\(\)/);
  assert.match(notifications, /removeAllPendingNotificationRequests\(\)/);
});

test('disabled ordinary push cannot expose cached routing data or accept late callbacks', () => {
  const status = between(notifications, 'case "status":', 'case "ackPending":');
  assert.match(status, /"token": self\.enabled &&/);
  assert.match(status, /"pending": self\.enabled \?/);
  assert.match(status, /"state": !self\.enabled \? "disabled"/);
  for (const [start, end] of [
    ['func registered(', 'func voipTokenChanged()'],
    ['func registrationFailed(', 'func clicked('],
  ]) assert.match(between(notifications, start, end), /guard enabled else \{ return \}/);
  assert.match(between(notifications, 'func received(', 'func isCall('), /if enabled, isCall\(payload\)/);
});

test('notification clicks use real delivery date and reject the previous login window', () => {
  const click = between(notifications, 'func clicked(', 'func received(');
  assert.match(click, /deliveredAt: Date/);
  assert.match(click, /guard enabled,/);
  assert.match(click, /guard enabledSince == 0 \|\| deliveredAt\.timeIntervalSince1970 >= enabledSince else \{ return \}/);
  assert.ok(click.indexOf('guard enabledSince') < click.indexOf('normalized["_recipient_owner"] = owner'));
  for (const bridge of [delegate, scene]) {
    assert.match(bridge, /clicked\(response\.notification\.request\.content\.userInfo, deliveredAt: response\.notification\.date\)/);
  }
});

test('periodic registration and valid cold start do not reset the login boundary', () => {
  const register = between(notifications, 'case "register":', 'case "status":');
  assert.match(register, /if !self\.enabled \|\| self\.defaults\.string\(forKey: self\.ownerKey\) != owner \{/);
  assert.match(register, /self\.defaults\.set\(Date\(\)\.timeIntervalSince1970, forKey: self\.enabledSinceKey\)/);
  const initialize = between(callkit, 'private override init()', 'func register()');
  assert.match(initialize, /if enabled && !owner\.isEmpty \{ register\(\) \}/);
  assert.doesNotMatch(between(delegate, 'didFinishLaunchingWithOptions', 'override func application(_ application:'), /\.stop\(\)/);
});

test('old asynchronous notification removal cannot clear a newly signed-in account', () => {
  const clear = between(notifications, 'case "clearCall":', 'case "settings":');
  assert.match(clear, /let generation = self\.generation/);
  assert.match(clear, /DispatchQueue\.main\.async/);
  assert.match(clear, /guard self\.enabled, generation == self\.generation else \{ return \}/);
  assert.ok(clear.indexOf('guard self.enabled') < clear.indexOf('removeDeliveredNotifications'));
});

test('disabled foreground APNs is suppressed without forwarding to app routing', () => {
  const foreground = between(delegate, 'willPresent notification:', 'func didInitializeImplicitFlutterEngine(');
  assert.match(foreground, /if !LinkxNotifications\.shared\.enabled \{/);
  assert.match(foreground, /removeDeliveredNotifications\(withIdentifiers: \[notification\.request\.identifier\]\)/);
  assert.match(foreground, /completionHandler\(\[\]\)\s+return/);
});

test('CallKit stop clears token and disconnects the old PushKit registry', () => {
  const stop = between(callkit, 'func stop()', 'private func status()');
  assert.ok(stop.indexOf('defaults.set(false') < stop.indexOf('for uuid in Array(calls.keys)'));
  for (const key of ['owner', 'events', 'token', 'environment']) {
    assert.ok(stop.includes(`removeObject(forKey: prefix + "${key}")`));
  }
  assert.match(stop, /registry\?\.desiredPushTypes = \[\]/);
  assert.match(stop, /registry\?\.delegate = nil/);
  assert.match(stop, /registry = nil/);
  assert.match(between(callkit, 'var token:', 'private override init()'), /enabled && !owner\.isEmpty &&/);
});

test('late token rotation/invalidation from the old registry cannot mutate the new token', () => {
  for (const [start, end] of [
    ['didUpdate pushCredentials:', 'func pushRegistry(_ registry: PKPushRegistry, didInvalidatePushTokenFor'],
    ['didInvalidatePushTokenFor', 'func pushRegistry(_ registry: PKPushRegistry, didReceiveIncomingPushWith'],
  ]) {
    assert.match(between(callkit, start, end), /guard type == \.voIP, self\.registry === registry, enabled, !owner\.isEmpty else \{ return \}/);
  }
});

test('disabled/stale VoIP delivery performs required anonymous report without business events', () => {
  const incoming = between(callkit, 'didReceiveIncomingPushWith payload:', 'func provider(_ provider: CXProvider, perform action: CXAnswerCallAction)');
  assert.match(incoming, /guard self\.registry === registry, enabled, !owner\.isEmpty else \{[\s\S]*?compliance\(completion\)\s+return\s+\}/);
  assert.ok(incoming.indexOf('guard self.registry') < incoming.indexOf('payload.dictionaryPayload'));
  const compliance = between(callkit, 'private func compliance(', 'private func incoming(');
  assert.match(compliance, /value\.localizedCallerName = "Halo"/);
  assert.match(compliance, /reportNewIncomingCall/);
  assert.match(compliance, /reportCall\(with: uuid, endedAt: Date\(\), reason: \.remoteEnded\)/);
  assert.doesNotMatch(compliance, /prepare\(|event\(|saveEvents\(/);
});

test('late incoming reports, timeouts and audio activation cannot resurrect a stopped call', () => {
  const incoming = between(callkit, 'private func incoming(', 'private func outgoing(');
  assert.match(incoming, /let generation = self\.generation/);
  assert.equal([...incoming.matchAll(/guard self\.enabled, generation == self\.generation/g)].length, 2);
  assert.match(between(callkit, 'private func event(', 'private func deadline('), /guard enabled, !owner\.isEmpty, text\(payload\["_recipient_owner"\]\) == owner else \{ return \}/);
  assert.match(between(callkit, 'didActivate audioSession:', 'func provider(_ provider: CXProvider, didDeactivate'), /guard enabled, !calls\.isEmpty else \{ return \}/);
});
