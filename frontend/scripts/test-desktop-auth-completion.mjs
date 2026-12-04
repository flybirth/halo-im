import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

// Execute the real helper with memory-only SDK, storage and navigation doubles.
// No business requests, persisted credentials or real logins occur here.
const source = readFileSync(new URL('../services/app-authentication.js', import.meta.url), 'utf8').replace(/^import .*$/gm, '').replace(/^export /gm, '')
const data = { user_id: 'next-account', session_id: 'next-session', token: 'fixture-business', im_token: 'fixture-im', refresh_token: 'fixture-refresh' }
const deferred = () => { let resolve, reject; const promise = new Promise((a, b) => { resolve = a; reject = b }); return { promise, resolve, reject } }
const drain = async () => { for (let tick = 0; tick < 16; tick++) await Promise.resolve() }
let passed = 0
async function test(name, run) { await run(); passed++; console.log(`PASS ${name}`) }
const expired = error => error?.authenticationAttemptExpired === true

function harness(options = {}) {
  const state = { userID: 'previous-account', sessionID: 'previous-session', token: 'previous-business', imToken: 'previous-im', sdkOwner: 'previous-account', ...options.initial }
  const original = { ...state }, calls = [], phases = [], errors = []
  let alive = true, sync = false
  const context = { state, calls, original, phases, invalidate: () => { alive = false }, replace: () => Object.assign(state, { userID: 'replacement-account', sessionID: 'replacement-session', token: 'replacement-business', imToken: 'replacement-im', sdkOwner: 'replacement-account' }) }
  const run = async (name, fallback, ...args) => { calls.push({ name, args }); return options[name] ? options[name](context, ...args) : fallback(...args) }
  const deps = {
    getLoginStatus: () => run('status', () => 3), getLoginUserIDSync: () => state.sdkOwner,
    loginSDK: (...args) => run('login', id => { state.sdkOwner = id }, ...args),
    logoutSDK: () => run('logout', () => { state.sdkOwner = '' }),
    setupIMListeners: () => { calls.push({ name: 'listeners' }); options.listeners?.(context) },
    holdIMSyncEvents: () => () => {},
    useUserStore: () => ({ get isSyncing() { return sync }, set isSyncing(value) { sync = value } }),
    getIMUserID: () => state.userID, getIMToken: () => state.imToken,
    getAuthSessionID: () => state.sessionID, getBusinessToken: () => state.token,
    saveAuthPayload: value => { calls.push({ name: 'save' }); Object.assign(state, { userID: value.user_id, sessionID: value.session_id, token: value.token, imToken: value.im_token }); options.save?.(context) },
    setupPushClient: () => { calls.push({ name: 'push' }); options.push?.(context) },
    useCallStore: () => ({ startStatusPolling: () => { calls.push({ name: 'poll' }); options.poll?.(context) }, ensureActiveCallPage: () => { calls.push({ name: 'call-page' }); options.callPage?.(context) } }),
    startPostAuthBootstrap: params => run('bootstrap', () => [], params), flushPendingPushClick: () => run('flush', () => false),
    console: { error: (...args) => errors.push(args) },
  }
  const complete = new Function(...Object.keys(deps), `${source}\nreturn completeAppAuthentication;`)(...Object.values(deps))
  const guard = ({ authenticated = false } = {}) => {
    phases.push(authenticated)
    return options.guard ? options.guard(context, authenticated) : alive && (authenticated || Object.keys(original).filter(key => key !== 'sdkOwner').every(key => state[key] === original[key]))
  }
  const perform = (guarded = true, payload = data) => complete(payload, { openHome: () => run('home', () => {}), ...(guarded ? { isCurrentAttempt: guard } : {}) })
  return { ...context, perform, count: name => calls.filter(call => call.name === name).length, errors }
}

await test('legacy default authentication keeps successful order and original background behavior', async () => {
  const run = harness(); await run.perform(false); await drain()
  assert.deepEqual(run.calls.map(call => call.name), ['listeners', 'status', 'logout', 'login', 'save', 'home', 'push', 'poll', 'bootstrap', 'flush', 'call-page'])
  assert.deepEqual(run.calls.find(call => call.name === 'login').args, [data.user_id, data.im_token, { waitForSync: false }])
  assert.equal(run.state.userID, data.user_id); assert.equal(run.phases.length, 0)
})
await test('guard transitions only after credential commit and never awaits noncritical bootstrap', async () => {
  const pending = deferred(), flush = deferred()
  const run = harness({ bootstrap: () => pending.promise, flush: () => flush.promise })
  await run.perform()
  assert.equal(run.count('home'), 1); assert.equal(run.count('bootstrap'), 1); assert.equal(run.count('call-page'), 0)
  assert.ok(run.phases.includes(false)); assert.ok(run.phases.includes(true))
  const firstTrue = run.phases.indexOf(true); assert.ok(run.phases.slice(firstTrue).every(Boolean))
  pending.resolve([]); flush.resolve(false); await drain(); assert.equal(run.count('call-page'), 1)
})
await test('expired or throwing caller ticket blocks all SDK and storage writes immediately', async () => {
  for (const guard of [() => false, () => { throw Error('invalid ticket') }]) {
    const run = harness({ guard }); await assert.rejects(run.perform(), expired); assert.equal(run.calls.length, 0)
  }
})
await test('identity/lifetime changes while SDK status is pending stop login and cleanup on resolve or reject', async () => {
  for (const change of ['userID', 'sessionID', 'token', 'imToken', 'sdkOwner', 'disposed']) {
    for (const rejects of [false, true]) {
      const pending = deferred(), run = harness({ status: () => pending.promise })
      const task = run.perform()
      if (change === 'disposed') run.invalidate(); else run.state[change] = 'replacement'
      rejects ? pending.reject(Error('status failed')) : pending.resolve(3)
      await assert.rejects(task, expired)
      assert.equal(run.count('logout'), 0); assert.equal(run.count('login'), 0); assert.equal(run.count('save'), 0)
    }
  }
})
await test('replacement during original logout prevents login or a second cleanup logout', async () => {
  for (const rejects of [false, true]) {
    const pending = deferred(), run = harness({ logout: () => pending.promise })
    const task = run.perform(); await drain(); assert.equal(run.count('logout'), 1)
    run.replace(); rejects ? pending.reject(Error('logout failed')) : pending.resolve()
    await assert.rejects(task, expired); assert.equal(run.count('logout'), 1); assert.equal(run.count('login'), 0)
  }
})
await test('late login cannot save, navigate, logout or restore over a replacement account', async () => {
  for (const rejects of [false, true]) {
    const pending = deferred(), run = harness({ login: () => pending.promise })
    const task = run.perform(); await drain(); assert.equal(run.count('login'), 1)
    run.replace(); rejects ? pending.reject(Error('late failure')) : pending.resolve()
    await assert.rejects(task, expired)
    assert.equal(run.state.userID, 'replacement-account'); assert.equal(run.count('save'), 0); assert.equal(run.count('home'), 0)
    assert.equal(run.count('logout'), 1); assert.equal(run.count('login'), 1)
  }
})
await test('unmounted attempt cannot commit an SDK login that completes later', async () => {
  const pending = deferred(), run = harness({ login: () => pending.promise })
  const task = run.perform(); await drain(); run.invalidate(); pending.resolve()
  await assert.rejects(task, expired); assert.equal(run.count('save'), 0); assert.equal(run.count('logout'), 1)
})
await test('normal failed account switch still cleans up and restores previous SDK session', async () => {
  for (const guarded of [false, true]) {
    const originalError = Error('login rejected')
    const run = harness({ login: (context, id) => { if (id === data.user_id) throw originalError; context.state.sdkOwner = id } })
    await assert.rejects(run.perform(guarded), error => error === originalError)
    assert.equal(run.count('logout'), 2)
    assert.deepEqual(run.calls.filter(call => call.name === 'login').map(call => call.args[0]), [data.user_id, 'previous-account'])
    assert.equal(run.count('save'), 0); assert.equal(run.count('home'), 0)
  }
})
await test('replacement during failure cleanup prevents restoring the previous session', async () => {
  const cleanup = deferred(); let logouts = 0
  const run = harness({ login: () => { throw Error('failed login') }, logout: context => { if (++logouts === 2) return cleanup.promise; context.state.sdkOwner = '' } })
  const task = run.perform(); await drain(); assert.equal(logouts, 2)
  run.replace(); cleanup.resolve()
  await assert.rejects(task, expired); assert.equal(run.count('login'), 1); assert.equal(run.state.sdkOwner, 'replacement-account')
})
await test('replacement while restoring an old session is not swallowed or followed by more work', async () => {
  const restoring = deferred()
  const run = harness({ login: (_context, id) => { if (id === data.user_id) throw Error('failed login'); return restoring.promise } })
  const task = run.perform(); await drain(); assert.equal(run.count('login'), 2)
  run.replace(); restoring.reject(Error('late restoration failure'))
  await assert.rejects(task, expired); assert.equal(run.count('logout'), 2); assert.equal(run.count('save'), 0); assert.equal(run.errors.length, 0)
})
await test('post-commit navigation rechecks submitted owner, auth session and both tokens independently of caller', async () => {
  for (const change of ['userID', 'sessionID', 'token', 'imToken', 'sdkOwner', 'disposed']) {
    const pending = deferred(), run = harness({ home: () => pending.promise })
    const task = run.perform(); await drain(); assert.equal(run.count('save'), 1)
    if (change === 'disposed') run.invalidate(); else run.state[change] = 'replacement'
    pending.resolve(); await assert.rejects(task, expired)
    assert.equal(run.count('push'), 0); assert.equal(run.count('bootstrap'), 0); assert.equal(run.count('flush'), 0); assert.equal(run.count('logout'), 1)
  }
})
await test('ordinary navigation failure preserves completed login; stale failure is not mislabeled', async () => {
  const failure = Error('navigation failed'), run = harness({ home: () => { throw failure } })
  await assert.rejects(run.perform(), error => error.authenticationCompleted === true && error.cause === failure)
  assert.equal(run.count('save'), 1); assert.equal(run.count('logout'), 1); assert.equal(run.count('bootstrap'), 0)
  const stale = harness({ home: context => { context.replace(); throw failure } })
  await assert.rejects(stale.perform(), expired); assert.equal(stale.count('logout'), 1)
})
await test('synchronous replacement during post-login setup stops subsequent bootstrap and push navigation', async () => {
  for (const stage of ['push', 'poll', 'bootstrap']) {
    const run = harness({ [stage]: context => { context.replace(); return [] } })
    await assert.rejects(run.perform(), expired); await drain()
    assert.equal(run.count('flush'), 0)
    if (stage !== 'bootstrap') assert.equal(run.count('bootstrap'), 0)
  }
})
await test('late push completion after replacement cannot open a call page even on rejection', async () => {
  for (const rejects of [false, true]) {
    const pending = deferred(), run = harness({ flush: () => pending.promise })
    await run.perform(); assert.equal(run.count('flush'), 1)
    run.replace(); rejects ? pending.reject(Error('late push failure')) : pending.resolve(false)
    await drain(); assert.equal(run.count('call-page'), 0); assert.equal(run.count('logout'), 1)
  }
})
await test('guard invalidation is sticky and cannot enter cleanup if a caller later returns true again', async () => {
  let rejectNext = false
  const run = harness({ login: () => { rejectNext = true }, guard: () => { if (rejectNext) { rejectNext = false; return false } return true } })
  await assert.rejects(run.perform(), expired); assert.equal(run.count('logout'), 1); assert.equal(run.count('save'), 0); assert.equal(run.count('login'), 1)
})
await test('missing credentials are rejected before SDK initialization', async () => {
  const run = harness(); await assert.rejects(run.perform(true, { user_id: 'incomplete' }), /凭据不完整/); assert.equal(run.calls.length, 0)
})
console.log(`Desktop auth completion: ${passed} groups passed (offline only; no real login or stored credentials).`)
