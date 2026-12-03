import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { parseIMContainer } from '../utils/imResponse.js'

// Real wrapper and authentication functions, with synthetic in-memory SDK and
// storage. No network, real accounts, credentials or persistent storage.
const sdkSource = readFileSync(new URL('../composables/useIMSDK.js', import.meta.url), 'utf8')
const sdkFunctions = sdkSource.slice(sdkSource.indexOf('let _currentUserID = null'), sdkSource.indexOf('// ========== 好友相关 =========='))
  .replace(/^export /gm, '')
const sendFunction = sdkSource.slice(sdkSource.indexOf('export async function sendMessage(params)'), sdkSource.indexOf('\n}', sdkSource.indexOf('export async function sendMessage(params)')) + 2).replace('export ', '')
const authFunctions = readFileSync(new URL('../services/app-authentication.js', import.meta.url), 'utf8')
  .replace(/^import .*$/gm, '').replace(/^export /gm, '')
const nativeFunctions = readFileSync(new URL('../composables/openIMNative.js', import.meta.url), 'utf8')
  .replace(/^import .*$/gm, '').replace(/^export /gm, '')

function deferred() { let resolve; const promise = new Promise(done => { resolve = done }); return { promise, resolve } }
function harness({ logoutFails = false, repeat = false, ownerLookupFails = false, returnedOwner = null, ownerCode = 0, statusCode = 0,
  loginGate = null, ownerGate = null, logoutGate = null, nativeShape = null, statusGate = null, statusSequence = [], resolvedLoginError = null } = {}) {
  const storage = { userID: 'synthetic-a', sessionID: 'session-a', token: 'business-a', imToken: 'im-a' }
  const state = { actualOwner: 'synthetic-a', status: 3, saved: [], sent: [], loginCalls: 0, logoutCalls: 0, ownerReads: 0, statusReads: 0 }
  const IMSDK = {
    getLoginStatus: async () => { state.statusReads++; if (statusGate) await statusGate.promise; return { errCode: statusCode, data: statusSequence.length ? statusSequence.shift() : state.status } },
    getSelfUserInfo: async () => { state.ownerReads++; if (ownerGate) await ownerGate.promise; if (ownerLookupFails) throw Error('synthetic-owner-lookup-failed'); return nativeSDK ? nativeSDK.getSelfUserInfo() : { errCode: ownerCode, data: { userID: returnedOwner ?? state.actualOwner } } },
    login: async ({ userID }) => { state.loginCalls++; if (loginGate) await loginGate.promise; if (resolvedLoginError != null) return { errCode: resolvedLoginError, errMsg: 'synthetic-private-provider-error' }; if (repeat || state.actualOwner) throw { errCode: 10102 }; state.actualOwner = userID; state.status = 3 },
    logout: async () => { state.logoutCalls++; if (logoutGate) await logoutGate.promise; if (logoutFails) throw Error('synthetic-logout-failed'); state.actualOwner = ''; state.status = 1 },
    sendMessage: async value => { state.sent.push({ actualOwner: state.actualOwner, value }); return { errCode: 0 } },
  }
  // Execute the real native adapter against an inert plugin callback. The
  // adapter intentionally preserves bare objects and parses JSON data fields.
  const nativePlugin = { initSDK: () => true, getSelfUserInfo: (_operationID, callback) => {
    const owner = { userID: returnedOwner ?? state.actualOwner }
    callback(nativeShape === 'bare' ? (ownerCode ? { ...owner, errCode: ownerCode } : owner)
      : { errCode: ownerCode, data: nativeShape === 'json-data' ? JSON.stringify(owner) : owner })
  } }
  const nativeSDK = nativeShape ? new Function('parseIMContainer', 'uni', `${nativeFunctions}\nreturn createNativeOpenIMSDK();`)(parseIMContainer,
    { requireNativePlugin: () => nativePlugin }) : null
  const noop = () => {}
  const deps = { IMSDK, config: { initializeRuntimeOrigin: async () => {}, getApiUrl: () => 'https://fixture.invalid', getWsUrl: () => 'wss://fixture.invalid/ws' },
    realtime: { close: noop }, getOpenIMPlatformID: () => 5, getIMUserID: () => storage.userID, getIMToken: () => storage.imToken, getAuthSessionID: () => storage.sessionID,
    // Keep the real timer/deadline relationship, scaled 200x for bounded cases.
    // The separate real-SDK transport probe also exercises the actual 8 seconds.
    Date: { now: () => Date.now() * 200 },
    isLoggedIn: () => Boolean(storage.userID), console: { warn: noop },
    setTimeout: (callback, ms) => setTimeout(callback, Math.ceil(ms / 200)), clearTimeout }
  const sdk = new Function(...Object.keys(deps), `${sdkFunctions}\n${sendFunction}\nreturn {loginSDK,logoutSDK,getLoginStatus,getLoginUserIDSync,isIMSessionReady,setCurrentUserID,sendMessage};`)(...Object.values(deps))
  sdk.setCurrentUserID('synthetic-a')
  const authDeps = { ...sdk, setupIMListeners: noop, holdIMSyncEvents: () => noop, useUserStore: () => ({}),
    uni: { switchTab: ({ success }) => success?.(), reLaunch: ({ success }) => success?.() },
    wantsDesktopClient: () => false, DESKTOP_ENTRY: '/pages/desktop/index',
    getIMUserID: () => storage.userID, getIMToken: () => storage.imToken, getAuthSessionID: () => storage.sessionID, getBusinessToken: () => storage.token,
    saveAuthPayload: value => { state.saved.push(value.user_id); Object.assign(storage, { userID: value.user_id, sessionID: value.session_id, token: value.token, imToken: value.im_token }) },
    setupPushClient: noop, useCallStore: () => ({ startStatusPolling: noop, ensureActiveCallPage: noop }),
    startPostAuthBootstrap: async () => [], flushPendingPushClick: async () => false, console: { error: noop } }
  const complete = new Function(...Object.keys(authDeps), `${authFunctions}\nreturn completeAppAuthentication;`)(...Object.values(authDeps))
  const switchToB = () => complete({ user_id: 'synthetic-b', session_id: 'session-b', token: 'business-b', im_token: 'im-b', refresh_token: 'refresh-b' },
    { openHome: async () => {}, isCurrentAttempt: () => true })
  return { sdk, state, storage, switchToB }
}

if (process.argv.includes('--observe-current-bug')) {
  const run = harness({ logoutFails: true })
  let result = 'resolved'
  try { await run.switchToB() } catch { result = 'rejected' }
  console.log(JSON.stringify({ fixture: 'real_wrapper_plus_real_auth_completion_memory_only', result,
    actualSdkOwner: run.state.actualOwner, declaredSdkOwner: run.sdk.getLoginUserIDSync(), storedBusinessOwner: run.storage.userID,
    ready: run.sdk.isIMSessionReady(), savedOwners: run.state.saved, ownerReads: run.state.ownerReads,
    falseAccountCommit: run.storage.userID !== run.state.actualOwner, networkAccess: false, realAccountAccess: false }))
} else {
  let checks = 0
  async function check(name, callback) { await callback(); checks++; console.log(`PASS ${name}`) }
  await check('failed logout plus repeat login can never commit business B over actual SDK A', async () => {
    const run = harness({ logoutFails: true })
    await assert.rejects(run.switchToB())
    assert.equal(run.storage.userID, 'synthetic-a'); assert.equal(run.state.actualOwner, 'synthetic-a')
    assert.deepEqual(run.state.saved, [])
    assert.notEqual(run.sdk.getLoginUserIDSync(), 'synthetic-b')
    assert.deepEqual(run.state.sent, [])
  })
  await check('repeat login for another actual owner is rejected and readiness remains closed', async () => {
    const run = harness({ repeat: true })
    await assert.rejects(run.sdk.loginSDK('synthetic-b', 'synthetic-token', { waitForSync: false }))
    assert.notEqual(run.sdk.getLoginUserIDSync(), 'synthetic-b'); assert.equal(run.sdk.isIMSessionReady(), false)
    assert.equal(run.state.actualOwner, 'synthetic-a')
  })
  await check('repeat login for the same confirmed SDK owner is allowed', async () => {
    const run = harness({ repeat: true })
    await run.sdk.loginSDK('synthetic-a', 'synthetic-token', { waitForSync: false })
    assert.equal(run.sdk.getLoginUserIDSync(), 'synthetic-a'); assert.equal(run.sdk.isIMSessionReady(), true)
    assert.ok(run.state.ownerReads > 0)
  })
  await check('unavailable SDK owner evidence rejects repeated login', async () => {
    const run = harness({ repeat: true, ownerLookupFails: true })
    await assert.rejects(run.sdk.loginSDK('synthetic-a', 'synthetic-token', { waitForSync: false }))
    assert.equal(run.sdk.isIMSessionReady(), false)
  })
  await check('normal verified account switch still commits once', async () => {
    const run = harness()
    await run.switchToB()
    assert.equal(run.storage.userID, 'synthetic-b'); assert.equal(run.state.actualOwner, 'synthetic-b')
    assert.equal(run.sdk.getLoginUserIDSync(), 'synthetic-b'); assert.equal(run.sdk.isIMSessionReady(), true)
    assert.deepEqual(run.state.saved, ['synthetic-b'])
  })
  await check('successful SDK login is still rejected for wrong, empty, failing or unavailable owner evidence', async () => {
    for (const options of [{ returnedOwner: 'synthetic-a' }, { returnedOwner: '' }, { ownerCode: 10001 }, { ownerLookupFails: true }, { statusCode: 10001 }]) {
      const run = harness(options)
      await run.sdk.logoutSDK()
      await assert.rejects(run.sdk.loginSDK('synthetic-b', 'im-b', { waitForSync: false }))
      assert.equal(run.sdk.isIMSessionReady(), false)
      assert.notEqual(run.sdk.getLoginUserIDSync(), 'synthetic-b')
    }
  })
  await check('real native bridge preserves verified envelope, JSON-data and bare self-info compatibility', async () => {
    for (const nativeShape of ['envelope', 'json-data', 'bare']) {
      const run = harness({ nativeShape })
      await run.sdk.loginSDK('synthetic-a', 'im-a', { waitForSync: false })
      assert.equal(run.sdk.isIMSessionReady(), true)
      assert.equal(run.sdk.getLoginUserIDSync(), 'synthetic-a')
      for (const options of [{ returnedOwner: 'synthetic-b' }, { returnedOwner: '' }, { ownerCode: 10001 }]) {
        const denied = harness({ nativeShape, ...options })
        await assert.rejects(denied.sdk.loginSDK('synthetic-a', 'im-a', { waitForSync: false }))
        assert.equal(denied.sdk.isIMSessionReady(), false)
      }
    }
  })
  await check('repeat is rejected unless the SDK is actually logged in', async () => {
    const run = harness({ repeat: true })
    run.state.status = 2
    await assert.rejects(run.sdk.loginSDK('synthetic-a', 'im-a', { waitForSync: false }))
    assert.equal(run.sdk.isIMSessionReady(), false)
  })
  await check('failed logout closes sending even when a caller passed an earlier readiness check', async () => {
    const run = harness({ logoutFails: true })
    await run.sdk.loginSDK('synthetic-a', 'im-a', { waitForSync: false })
    assert.equal(run.sdk.isIMSessionReady(), true)
    const permission = deferred()
    const send = (async () => { await permission.promise; return run.sdk.sendMessage({ message: { sendID: 'synthetic-a' } }) })()
    const rejected = assert.rejects(send)
    assert.equal(await run.sdk.logoutSDK(), false)
    permission.resolve(); await rejected
    assert.equal(run.sdk.isIMSessionReady(), false); assert.deepEqual(run.state.sent, [])
    assert.equal(run.sdk.getLoginUserIDSync(), 'synthetic-a')
  })
  await check('final send rejects changed business owner or mismatched prepared sender', async () => {
    const run = harness()
    await run.sdk.loginSDK('synthetic-a', 'im-a', { waitForSync: false })
    await assert.rejects(run.sdk.sendMessage({ message: { sendID: 'synthetic-b' } }))
    run.storage.userID = 'synthetic-b'
    await assert.rejects(run.sdk.sendMessage({ message: { sendID: 'synthetic-a' } }))
    assert.deepEqual(run.state.sent, [])
  })
  await check('verified same-account send continues to reach the SDK exactly once', async () => {
    const run = harness()
    await run.sdk.loginSDK('synthetic-a', 'im-a', { waitForSync: false })
    await run.sdk.sendMessage({ message: { sendID: 'synthetic-a' } })
    assert.equal(run.state.sent.length, 1)
  })
  await check('logout invalidates a late successful login without claiming its owner', async () => {
    const gate = deferred(), run = harness({ loginGate: gate })
    await run.sdk.logoutSDK()
    const pending = run.sdk.loginSDK('synthetic-b', 'im-b', { waitForSync: false })
    const rejected = assert.rejects(pending)
    await Promise.resolve(); await Promise.resolve()
    await run.sdk.logoutSDK(); gate.resolve(); await rejected
    assert.equal(run.sdk.isIMSessionReady(), false); assert.notEqual(run.sdk.getLoginUserIDSync(), 'synthetic-b')
  })
  await check('logout invalidates a late self-info result', async () => {
    const gate = deferred(), run = harness({ ownerGate: gate })
    const pending = run.sdk.loginSDK('synthetic-a', 'im-a', { waitForSync: false })
    const rejected = assert.rejects(pending)
    for (let index = 0; index < 100 && !run.state.ownerReads; index++) await Promise.resolve()
    assert.equal(run.state.ownerReads, 1)
    await run.sdk.logoutSDK(); gate.resolve(); await rejected
    assert.equal(run.sdk.isIMSessionReady(), false)
  })
  await check('logout in the owner-verification promise microtask gap cannot reopen readiness', async () => {
    for (const logoutFails of [false, true]) {
      const gate = deferred(), run = harness({ ownerGate: gate, logoutFails })
      const pending = run.sdk.loginSDK('synthetic-a', 'im-a', { waitForSync: false })
      const rejected = assert.rejects(pending)
      for (let index = 0; index < 100 && !run.state.ownerReads; index++) await Promise.resolve()
      assert.equal(run.state.ownerReads, 1)
      gate.resolve()
      // getSelfUserInfo resumes first, then confirmSDKOwner; queue the logout
      // precisely before performSDKLogin resumes from that helper's promise.
      let logout
      queueMicrotask(() => queueMicrotask(() => { logout = run.sdk.logoutSDK() }))
      await rejected; await logout
      assert.equal(run.sdk.isIMSessionReady(), false)
      await assert.rejects(run.sdk.sendMessage({ message: { sendID: 'synthetic-a' } }))
      assert.deepEqual(run.state.sent, [])
    }
  })
  await check('changed stored session or IM token invalidates late same-user login evidence', async () => {
    for (const field of ['sessionID', 'imToken']) {
      const gate = deferred(), run = harness({ ownerGate: gate })
      const pending = run.sdk.loginSDK('synthetic-a', 'im-a', { waitForSync: false })
      const rejected = assert.rejects(pending)
      for (let index = 0; index < 100 && !run.state.ownerReads; index++) await Promise.resolve()
      assert.equal(run.state.ownerReads, 1)
      run.storage[field] = 'replacement-ticket'; gate.resolve(); await rejected
      assert.equal(run.sdk.isIMSessionReady(), false)
    }
  })
  await check('login cannot race an unfinished logout', async () => {
    const gate = deferred(), run = harness({ logoutGate: gate })
    const logout = run.sdk.logoutSDK()
    await assert.rejects(run.sdk.loginSDK('synthetic-a', 'im-a', { waitForSync: false }))
    assert.equal(run.state.loginCalls, 0)
    gate.resolve(); await logout
    assert.equal(run.sdk.isIMSessionReady(), false)
  })
  await check('logging status 2 waits for authenticated status 3 before verifying owner', async () => {
    const run = harness({ statusSequence: [2, 2, 3] })
    const login = run.sdk.loginSDK('synthetic-a', 'im-a', { waitForSync: false })
    for (let index = 0; index < 30 && !run.state.statusReads; index++) await Promise.resolve()
    assert.equal(run.sdk.isIMSessionReady(), false); assert.equal(run.state.ownerReads, 0)
    await login
    assert.equal(run.state.statusReads, 3); assert.equal(run.sdk.isIMSessionReady(), true)
  })
  await check('status 2 is bounded by the overall deadline and never reaches owner lookup', async () => {
    const run = harness(); run.state.status = 2
    const started = Date.now()
    await assert.rejects(run.sdk.loginSDK('synthetic-a', 'im-a', { waitForSync: false }))
    assert.ok(Date.now() - started < 1000); assert.equal(run.state.ownerReads, 0)
    assert.equal(run.sdk.isIMSessionReady(), false)
    const finishedReads = run.state.statusReads
    await new Promise(resolve => setTimeout(resolve, 20))
    assert.equal(run.state.statusReads, finishedReads)
  })
  await check('logout or stored-session change while waiting status 2 prevents all owner checks and sends', async () => {
    for (const action of ['logout', 'replace-session']) {
      const run = harness({ logoutFails: true }); run.state.status = 2
      const login = run.sdk.loginSDK('synthetic-a', 'im-a', { waitForSync: false })
      const rejected = assert.rejects(login)
      for (let index = 0; index < 30 && !run.state.statusReads; index++) await Promise.resolve()
      if (action === 'logout') await run.sdk.logoutSDK()
      else run.storage.sessionID = 'replacement-session'
      run.state.status = 3
      await rejected
      assert.equal(run.sdk.isIMSessionReady(), false); assert.equal(run.state.ownerReads, 0)
      await assert.rejects(run.sdk.sendMessage({ message: { sendID: 'synthetic-a' } }))
      assert.deepEqual(run.state.sent, [])
    }
  })
  await check('status 1 after socket open waits for authenticated status 3 before verifying owner', async () => {
    const run = harness({ statusSequence: [1, 1, 3] })
    const login = run.sdk.loginSDK('synthetic-a', 'im-a', { waitForSync: false })
    for (let index = 0; index < 30 && !run.state.statusReads; index++) await Promise.resolve()
    assert.equal(run.sdk.isIMSessionReady(), false); assert.equal(run.state.ownerReads, 0)
    await login
    assert.equal(run.state.statusReads, 3); assert.equal(run.sdk.isIMSessionReady(), true)
  })
  await check('status 1 that never logs in is bounded and never reaches owner lookup', async () => {
    const run = harness(); run.state.status = 1
    const started = Date.now()
    await assert.rejects(run.sdk.loginSDK('synthetic-a', 'im-a', { waitForSync: false }))
    assert.ok(Date.now() - started < 1000); assert.equal(run.state.ownerReads, 0)
    assert.equal(run.sdk.isIMSessionReady(), false)
  })
  await check('resolved login errors are rejected safely; resolved repeat still requires the actual owner', async () => {
    const denied = harness({ resolvedLoginError: 10006 })
    await assert.rejects(denied.sdk.loginSDK('synthetic-a', 'im-a', { waitForSync: false }), error =>
      error.errCode === 10006 && !error.message.includes('synthetic-private-provider-error'))
    assert.equal(denied.state.ownerReads, 0); assert.equal(denied.sdk.isIMSessionReady(), false)
    const same = harness({ resolvedLoginError: 10102 })
    await same.sdk.loginSDK('synthetic-a', 'im-a', { waitForSync: false })
    assert.equal(same.sdk.isIMSessionReady(), true)
    const different = harness({ resolvedLoginError: 10102 })
    await assert.rejects(different.sdk.loginSDK('synthetic-b', 'im-b', { waitForSync: false }))
    assert.equal(different.sdk.isIMSessionReady(), false)
  })
  await check('hung status or owner callback has a total deadline and a late result cannot reopen readiness', async () => {
    for (const callback of ['statusGate', 'ownerGate']) {
      const gate = deferred(), run = harness({ [callback]: gate })
      const started = Date.now()
      await assert.rejects(run.sdk.loginSDK('synthetic-a', 'im-a', { waitForSync: false }))
      assert.ok(Date.now() - started < 1000); assert.equal(run.sdk.isIMSessionReady(), false)
      const reads = run.state.statusReads
      gate.resolve(); await new Promise(resolve => setTimeout(resolve, 5))
      assert.equal(run.state.statusReads, reads); assert.equal(run.sdk.isIMSessionReady(), false)
      await assert.rejects(run.sdk.sendMessage({ message: { sendID: 'synthetic-a' } }))
    }
  })
  console.log(JSON.stringify({ status: 'PASS', checks, execution: 'real_source_memory_fixtures', networkAccess: false, realAccountAccess: false }))
}
