const assert = require('node:assert/strict')
const { readFileSync, mkdirSync, writeFileSync } = require('node:fs')
const { spawnSync } = require('node:child_process')
const path = require('node:path')
const root = path.resolve(__dirname, '..')
const scenarios = ['fast-sync', 'account-change', 'logout', 'sync-failed']
const scenario = process.argv[2]
if (!scenario) {
  for (const item of scenarios) {
    const child = spawnSync(process.execPath, [__filename, item], { cwd: root, encoding: 'utf8', windowsHide: true, timeout: 22000 })
    const diagnostic = (child.stderr || child.stdout || child.error?.message || '')
      .split(/\r?\n/).map(line => line.length > 1200 ? `${line.slice(0, 600)} ... [truncated] ... ${line.slice(-400)}` : line)
      .slice(-20).join('\n')
    assert.equal(child.status, 0, `${item}: ${diagnostic}`)
    console.log(child.stdout.trim())
  }
} else {
  assert.ok(scenarios.includes(scenario))
  let socket, externalCalls = 0, finishEvents = 0
  global.fetch = () => { externalCalls++; throw Error('No external transport permitted') }
  global.XMLHttpRequest = class { constructor() { externalCalls++; throw Error('No external transport permitted') } }
  global.WebSocket = class {
    static OPEN = 1; static CLOSED = 3; OPEN = 1; CLOSED = 3; readyState = 0
    constructor() { socket = this }
    send() {}
    close() { this.readyState = 3 }
  }
  const { getSDK, CbEvents, LogLevel } = require('@openim/client-sdk')
  const sdk = getSDK(), login = sdk.login
  sdk.login = (params, ...rest) => login({ ...params, logLevel: LogLevel.Error }, ...rest)
  for (const name of ['messageTrigger', 'relationTrigger', 'groupTrigger', 'userTrigger']) sdk[name].sync = async () => {}
  if (scenario === 'sync-failed') sdk.messageTrigger.sync = async () => { throw Error('synthetic sync failure') }
  sdk.userTrigger.cache.getSelfUserInfo = () => ({ userID: 'synthetic-one' })
  const storage = { owner: 'synthetic-one', session: 'session-one', token: 'token-one' }
  const calls = [], user = { isSyncing: false }
  const conversation = {
    getConversationList: async () => { calls.push('list') },
    getUnReadCount: async () => { calls.push('unread') },
  }
  const quietConsole = { log() {}, warn() {}, error() {} }
  const shared = { IMSDK: sdk, console: quietConsole, setTimeout, clearTimeout,
    getIMUserID: () => storage.owner, getAuthSessionID: () => storage.session, getIMToken: () => storage.token,
    config: { initializeRuntimeOrigin: async () => {}, getApiUrl: () => 'https://fixture.invalid', getWsUrl: () => 'wss://fixture.invalid/ws' },
    realtime: { close() {} }, getOpenIMPlatformID: () => 5, isLoggedIn: () => true,
  }
  const sdkSource = readFileSync(path.join(root, 'composables/useIMSDK.js'), 'utf8')
  const body = sdkSource.slice(sdkSource.indexOf('let _currentUserID = null'), sdkSource.indexOf('// ========== 好友相关 ==========')).replace(/^export /gm, '')
  const wrapper = new Function(...Object.keys(shared), `${body}\nreturn { loginSDK, logoutSDK, isIMSessionReady, getLoginUserIDSync, getLoginUserID, setCurrentUserID, recoverIMConnection, notifySyncComplete, notifySyncFailed, waitForIMOwnerVerification: typeof waitForIMOwnerVerification === 'function' ? waitForIMOwnerVerification : undefined };`)(...Object.values(shared))
  const listener = readFileSync(path.join(root, 'composables/useIMListener.js'), 'utf8')
    .replace(/^import[\s\S]*?from\s+['"][^'"]+['"]\s*\n/gm, '').replace(/^export /gm, '')
  const dependencies = { ...shared, ...wrapper, CbEvents,
    useUserStore: () => user, useConversationStore: () => conversation, useMessageStore: () => ({}),
    useContactStore: () => ({}), useCallStore: () => ({}),
    unwrapIMData: value => value?.data ?? value, extractIMArray: value => value?.data ?? value,
    logIMError() {}, updateUnreadBadge() {}, shouldPlayMessageSound: () => false,
    playMessageNotificationSound() {}, isAndroidRuntimeForeground: () => true, enqueueGroupInviteNotice() {},
    refreshSession() { throw Error('Unexpected recovery') }, exitExpiredSession() { throw Error('Unexpected exit') },
    uni: {}, document: { hidden: false },
  }
  new Function(...Object.keys(dependencies), `${listener}\nsetupIMListeners()`)(...Object.values(dependencies))
  let ownerAtFinish = null
  sdk.on(CbEvents.OnSyncServerFinish, () => { finishEvents++; ownerAtFinish = wrapper.getLoginUserIDSync() })
  const delay = ms => new Promise(resolve => setTimeout(resolve, ms))
  ;(async () => {
    let outcome = 'pending'
    const started = Date.now()
    const pending = wrapper.loginSDK(storage.owner, storage.token, { requireSync: true })
      .then(() => { outcome = 'resolved' }, () => { outcome = 'rejected' })
    for (let n = 0; n < 30 && !socket; n++) await Promise.resolve()
    assert.ok(socket); socket.readyState = 1; socket.onopen()
    await delay(40)
    assert.equal(wrapper.isIMSessionReady(), false)
    await socket.onmessage({ data: JSON.stringify({ errCode: 0 }) })
    if (scenario === 'account-change') { storage.owner = 'synthetic-two'; storage.session = 'session-two' }
    if (scenario === 'logout') await wrapper.logoutSDK()
    await Promise.race([pending, delay(16000).then(() => { throw Error('Unbounded login') })])
    const result = { scenario, outcome, elapsedMs: Date.now() - started, finishEvents, ownerAtFinish, calls,
      ready: wrapper.isIMSessionReady(), externalCalls, actualSdkAndListener: true, transport: 'inert' }
    mkdirSync(path.join(root, 'dist/desktop-verification'), { recursive: true })
    writeFileSync(path.join(root, 'dist/desktop-verification', `actual-initial-sync-${scenario}.json`), JSON.stringify(result, null, 2))
    assert.equal(externalCalls, 0)
    if (scenario === 'fast-sync') {
      assert.equal(outcome, 'resolved', 'An authentic fast sync must not be lost during owner confirmation')
      assert.equal(wrapper.isIMSessionReady(), true)
      assert.deepEqual(calls, ['list', 'unread'])
    } else {
      assert.equal(outcome, 'rejected')
      assert.equal(wrapper.isIMSessionReady(), false)
      assert.deepEqual(calls, [])
    }
    console.log(JSON.stringify({ status: 'PASS', ...result }))
  })().catch(error => { console.error(error.message); process.exitCode = 1 }).finally(async () => {
    await wrapper.logoutSDK(); process.exit(process.exitCode || 0)
  })
}
