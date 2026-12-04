import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { parse } from '@babel/parser'

const source = readFileSync(new URL('../App.vue', import.meta.url), 'utf8')
const script = source.match(/<script setup>([\s\S]*?)<\/script>/)?.[1]
assert.ok(script, 'Real App setup script must be present')
const ast = parse(script, { sourceType: 'module' })
function functionSource(name) {
  const node = ast.program.body.find((item) => item.type === 'FunctionDeclaration' && item.id.name === name)
  assert.ok(node, `Product function ${name} must exist`)
  return script.slice(node.start, node.end)
}

function networkHarness({ initial = 'wifi', authenticated = true, ios = false } = {}) {
  const calls = { recovery: [], keepAlive: [], config: 0, callKit: 0 }
  let listener, interval, loggedIn = authenticated
  const authInProgress = { value: false }
  new Function('uni', 'isLoggedIn', 'ensureAndroidKeepAlive', 'preloadPublicConfig', 'recoverRuntime', 'isIOSCallKitRuntime', 'setInterval', 'authInProgress', 'flushPendingCallKitEvent', 'useCallStore', `
    let lastAppNetworkType = '', appWasOffline = false, callKitEventTimer = null;
    ${functionSource('setupAppRecovery')}
    setupAppRecovery();
  `)(
    { getNetworkType: ({ success }) => success({ networkType: initial }), onNetworkStatusChange: (fn) => { listener = fn } },
    () => loggedIn, (options) => { calls.keepAlive.push(options); return Promise.resolve() },
    () => { calls.config++; return Promise.resolve() }, (options) => { calls.recovery.push(options); return Promise.resolve() },
    () => ios, (fn, ms) => { assert.equal(ms, 750); interval = fn; return 1 }, authInProgress,
    (_store, options) => { assert.deepEqual(options, { ready: true }); calls.callKit++ }, () => ({}),
  )
  return { calls, authInProgress, setLoggedIn: (value) => { loggedIn = value }, emit: (isConnected, networkType) => listener({ isConnected, networkType }), interval }
}

let cases = 0
async function test(name, run) { await run(); cases++; console.log(`  PASS App recovery: ${name}`) }
await test('stable connected notifications do not rebuild the IM session', () => {
  const h = networkHarness(); h.emit(true, 'wifi'); h.emit(true, 'wifi')
  assert.deepEqual(h.calls.recovery, []); assert.deepEqual(h.calls.keepAlive, [{ forceReconnect: false }, { forceReconnect: false }])
})
await test('offline is remembered; first reconnect rebuilds once with resetSession', () => {
  const h = networkHarness(); h.emit(false, 'none'); assert.deepEqual(h.calls.recovery, []); assert.deepEqual(h.calls.keepAlive, [])
  h.emit(true, 'wifi'); h.emit(true, 'wifi')
  assert.deepEqual(h.calls.recovery, [{ resetSession: true }]); assert.equal(h.calls.keepAlive[0].forceReconnect, true)
})
await test('Wi-Fi to mobile handover forces Android keepalive and IM rebuilding', () => {
  const h = networkHarness(); h.emit(true, '4g')
  assert.deepEqual(h.calls.recovery, [{ resetSession: true }]); assert.deepEqual(h.calls.keepAlive, [{ forceReconnect: true }])
})
await test('launch while offline still rebuilds on the first online transition', () => {
  const h = networkHarness({ initial: 'none' }); h.emit(true, 'wifi')
  assert.deepEqual(h.calls.recovery, [{ resetSession: true }])
})
await test('logged-out stable/returned network reloads config without IM login', () => {
  const h = networkHarness({ authenticated: false }); h.emit(true, 'wifi'); h.emit(false, 'none'); h.emit(true, 'wifi')
  assert.equal(h.calls.config, 2); assert.deepEqual(h.calls.recovery, [])
})
await test('iOS pending-call polling is suppressed during auth and while logged out', () => {
  const h = networkHarness({ ios: true }); h.interval(); assert.equal(h.calls.callKit, 1)
  h.authInProgress.value = true; h.interval(); assert.equal(h.calls.callKit, 1)
  h.authInProgress.value = false; h.setLoggedIn(false); h.interval(); assert.equal(h.calls.callKit, 1)
})

function recoveryHarness() {
  let now = 10000, loggedIn = true, nextResolve, nextReject, refresh = 0
  const calls = [], warnings = []
  const recover = new Function('Date', 'isLoggedIn', 'recoverIMConnection', 'refreshRuntimeData', 'console', 'authInProgress', 'useConversationStore', `
    let lastRecoveryAt = 0, recoveryInFlight = null, recoveryResetsSession = false;
    ${functionSource('recoverRuntime')}
    return recoverRuntime;
  `)(
    { now: () => now }, () => loggedIn,
    (options) => { calls.push(options); return new Promise((resolve, reject) => { nextResolve = resolve; nextReject = reject }) },
    async () => { refresh++ }, { warn: (...args) => warnings.push(args) }, { value: false }, () => ({}),
  )
  return { recover, calls, warnings, resolve: (value) => nextResolve(value), reject: () => nextReject(new Error('offline fixture')), advance: (value) => { now += value }, logout: () => { loggedIn = false }, get refresh() { return refresh } }
}
await test('recovery is single-flight even forced; only a connected result refreshes data', async () => {
  const h = recoveryHarness(); const first = h.recover({ resetSession: true }); const second = h.recover({ force: true })
  assert.deepEqual(h.calls, [{ force: false, resetSession: true }]); assert.equal(h.refresh, 0)
  h.resolve(true); await Promise.all([first, second]); assert.equal(h.refresh, 1)
  await h.recover(); assert.equal(h.calls.length, 1)
  h.advance(1501); const later = h.recover(); h.resolve(false); await later
  assert.equal(h.calls.length, 2); assert.equal(h.refresh, 1)
})
await test('failed recovery releases single-flight lock and logged-out calls never reconnect', async () => {
  const h = recoveryHarness(); const first = h.recover(); h.reject(); await first
  assert.equal(h.warnings.length, 1); assert.equal(h.refresh, 0)
  const forced = h.recover({ force: true }); h.resolve(true); await forced; assert.equal(h.calls.length, 2)
  h.logout(); await h.recover({ force: true }); assert.equal(h.calls.length, 2)
})
await test('a full resume recovery queues behind a lighter recovery and coalesces duplicates', async () => {
  const h = recoveryHarness()
  const first = h.recover({ force: true })
  const resumed = h.recover({ resetSession: true })
  const duplicate = h.recover({ resetSession: true })
  assert.deepEqual(h.calls, [{ force: true, resetSession: false }])
  h.resolve(false)
  await first
  await Promise.resolve()
  assert.deepEqual(h.calls, [{ force: true, resetSession: false }, { force: false, resetSession: true }])
  h.resolve(true)
  await Promise.all([resumed, duplicate])
  assert.equal(h.refresh, 1)
})
await test('H5 visible/bfcache/online events preserve light versus full-rebuild semantics', () => {
  let now = 10000
  const browserEvents = {}, documentEvents = {}, calls = []
  const document = { hidden: false, addEventListener: (name, fn) => { documentEvents[name] = fn } }
  new Function('window', 'document', 'Date', 'recoverRuntime', `let hiddenAt = 0; ${functionSource('setupH5Recovery')}; setupH5Recovery()`)(
    { addEventListener: (name, fn) => { browserEvents[name] = fn } }, document, { now: () => now }, (options) => calls.push(options),
  )
  document.hidden = true; documentEvents.visibilitychange(); assert.deepEqual(calls, [])
  now += 1000; document.hidden = false; documentEvents.visibilitychange(); assert.deepEqual(calls.pop(), { force: false })
  document.hidden = true; documentEvents.visibilitychange(); now += 6000; document.hidden = false; documentEvents.visibilitychange(); assert.deepEqual(calls.pop(), { force: true })
  browserEvents.pageshow({ persisted: true }); assert.deepEqual(calls.pop(), { force: true })
  browserEvents.pageshow({ persisted: false }); assert.deepEqual(calls.pop(), { force: false })
  browserEvents.online(); assert.deepEqual(calls.pop(), { resetSession: true })
})
function foregroundHarness(h5) {
  const node = ast.program.body.find((item) => item.type === 'ExpressionStatement' && item.expression.type === 'CallExpression' && item.expression.callee.name === 'onShow')?.expression.arguments[0]
  assert.ok(node)
  let callback = script.slice(node.start, node.end)
  if (!h5) callback = callback.replace(/\/\/ #ifdef H5[\s\S]*?\/\/ #endif/g, '')
  let loggedIn = false
  const calls = [], authInProgress = { value: false }
  const effect = (name) => (...args) => { calls.push([name, ...args]); return Promise.resolve() }
  const deps = { setAndroidRuntimeForeground: effect('android-foreground'), setIOSRuntimeForeground: effect('ios-foreground'), Date: { now: () => 20000 }, isLoggedIn: () => loggedIn, authInProgress, preloadPublicConfig: effect('config'), realtime: { connect: effect('connect') }, ensureSystemRealtimeSubscriptions: effect('subscribe'), checkClientUpdate: effect('update'), ensureAndroidKeepAlive: effect('keepalive'), useCallStore: () => ({ startStatusPolling: effect('poll'), ensureActiveCallPage: effect('call-page') }), syncPushClient: effect('push'), flushPendingCallKitEvent: effect('callkit'), flushPendingPushClick: effect('push-click'), recoverRuntime: effect('recover'), console: { log() {}, warn() {} } }
  const show = new Function('env', `const {${Object.keys(deps).join(',')}} = env; let hiddenAt = 10000; return ${callback}`)(deps)
  return { show, calls, authInProgress, login: () => { loggedIn = true } }
}
await test('foreground defers polling during auth, then resumes it without native picker reconnection', async () => {
  const h = foregroundHarness(false); h.show(); assert.ok(h.calls.some(([name]) => name === 'config')); assert.ok(!h.calls.some(([name]) => name === 'poll'))
  h.login(); h.authInProgress.value = true; h.show(); assert.ok(!h.calls.some(([name]) => name === 'poll'))
  h.authInProgress.value = false; h.show(); for (let index = 0; index < 5; index++) await Promise.resolve()
  assert.equal(h.calls.filter(([name]) => name === 'poll').length, 1)
  assert.ok(h.calls.some(([name]) => name === 'push-click')); assert.ok(!h.calls.some(([name]) => name === 'recover'))
})
await test('authenticated suspended H5 resume requests recovery and durable call polling', async () => {
  const h = foregroundHarness(true); h.login(); h.show(); await Promise.resolve()
  assert.deepEqual(h.calls.find(([name]) => name === 'recover'), ['recover', { force: true }])
  assert.equal(h.calls.filter(([name]) => name === 'poll').length, 1)
})
console.log(`App/H5 real-source network recovery: ${cases} groups PASS (offline; native networking not accepted)`)
