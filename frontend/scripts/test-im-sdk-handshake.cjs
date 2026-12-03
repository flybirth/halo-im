const assert = require('node:assert/strict')
const { readFileSync, writeFileSync, mkdirSync } = require('node:fs')
const { spawnSync } = require('node:child_process')
const { createHash } = require('node:crypto')
const path = require('node:path')

// Real installed SDK plus the shared application wrapper. Only transport,
// server sync and returned profile content are inert; login, onopen/onmessage,
// handshake processing, status checks and owner lookup keep their real code.
// Each child owns its SDK singleton/timers and cannot access a real account.
const frontend = path.resolve(__dirname, '..')
const artifacts = path.join(frontend, 'dist/desktop-verification')
mkdirSync(artifacts, { recursive: true })
const scenarios = ['success', 'logout-during-handshake', 'handshake-timeout']
const scenario = process.argv[2]
if (!scenario) {
  const results = scenarios.map(name => {
    const child = spawnSync(process.execPath, [__filename, name], {
      cwd: frontend, encoding: 'utf8', windowsHide: true, timeout: 20000, maxBuffer: 1024 * 1024,
    })
    assert.equal(child.status, 0, `${name}: ${child.error?.message || child.stderr || child.stdout}`)
    const line = child.stdout.split(/\r?\n/).find(value => value.startsWith('{"status":"PASS"'))
    assert.ok(line, `Missing bounded evidence for ${name}`)
    const result = JSON.parse(line)
    console.log(`PASS actual SDK handshake: ${name} (${result.elapsedMs} ms)`)
    return result
  })
  const evidence = { status: 'PASS', checks: results.length, results, networkAccess: false, realAccountAccess: false }
  writeFileSync(path.join(artifacts, 'actual-sdk-wrapper-handshake-regression.json'), JSON.stringify(evidence, null, 2))
  console.log(JSON.stringify(evidence))
} else {
  assert.ok(scenarios.includes(scenario), 'Unknown synthetic handshake scenario')
  let socket, externalCalls = 0
  global.fetch = () => { externalCalls++; throw Error('External request prohibited') }
  global.XMLHttpRequest = class { constructor() { externalCalls++; throw Error('External request prohibited') } }
  class InertWebSocket {
    static OPEN = 1; static CLOSED = 3
    OPEN = 1; CLOSED = 3; readyState = 0
    constructor() { socket = this }
    send() {}
    close() { this.readyState = 3 }
  }
  global.WebSocket = InertWebSocket
  const { getSDK, LogLevel } = require('@openim/client-sdk')
  const IMSDK = getSDK()
  const actualLogin = IMSDK.login
  IMSDK.login = (params, ...args) => actualLogin({ ...params, logLevel: LogLevel.Error }, ...args)
  for (const name of ['messageTrigger', 'relationTrigger', 'groupTrigger', 'userTrigger']) IMSDK[name].sync = async () => {}
  IMSDK.userTrigger.cache.getSelfUserInfo = () => ({ userID: 'synthetic-a' })
  const sdkSource = readFileSync(path.join(frontend, 'composables/useIMSDK.js'), 'utf8')
  const functions = sdkSource.slice(sdkSource.indexOf('let _currentUserID = null'), sdkSource.indexOf('// ========== 好友相关 ==========')).replace(/^export /gm, '')
  const storage = { owner: 'synthetic-a', session: 'synthetic-session', token: 'synthetic-token' }
  const dependencies = { IMSDK,
    config: { initializeRuntimeOrigin: async () => {}, getApiUrl: () => 'https://fixture.invalid', getWsUrl: () => 'wss://fixture.invalid/ws' },
    realtime: { close() {} }, getOpenIMPlatformID: () => 5, getIMUserID: () => storage.owner,
    getIMToken: () => storage.token, getAuthSessionID: () => storage.session, isLoggedIn: () => true,
    console: { warn() {} }, setTimeout, clearTimeout }
  const wrapper = new Function(...Object.keys(dependencies), `${functions}\nreturn {loginSDK,logoutSDK,isIMSessionReady,getLoginUserIDSync};`)(...Object.values(dependencies))
  const delay = milliseconds => new Promise(resolve => setTimeout(resolve, milliseconds))
  ;(async () => {
    let outcome = 'pending'
    const started = Date.now()
    const pending = wrapper.loginSDK(storage.owner, storage.token, { waitForSync: false })
      .then(() => { outcome = 'resolved' }, () => { outcome = 'rejected' })
    for (let i = 0; i < 30 && !socket; i++) await Promise.resolve()
    assert.ok(socket)
    socket.readyState = 1
    socket.onopen()
    await delay(40)
    const statusAfterOpen = (await IMSDK.getLoginStatus()).data
    const readyAfterOpen = wrapper.isIMSessionReady()
    assert.equal(statusAfterOpen, 2)
    assert.equal(readyAfterOpen, false)
    assert.equal(outcome, 'pending', 'Normal SDK state 2 must await the handshake, not reject or succeed immediately')
    if (scenario === 'logout-during-handshake') await wrapper.logoutSDK()
    if (scenario !== 'handshake-timeout') await socket.onmessage({ data: JSON.stringify({ errCode: 0 }) })
    await Promise.race([pending, delay(18000).then(() => { throw Error('Wrapper did not settle within 18 seconds') })])
    const elapsedMs = Date.now() - started
    if (scenario === 'success') {
      assert.equal(outcome, 'resolved'); assert.equal(wrapper.isIMSessionReady(), true)
      assert.equal(wrapper.getLoginUserIDSync(), storage.owner)
    } else {
      assert.equal(outcome, 'rejected'); assert.equal(wrapper.isIMSessionReady(), false)
    }
    if (scenario === 'handshake-timeout') {
      assert.ok(elapsedMs >= 7500 && elapsedMs < 11000, `Expected actual 8s product deadline, got ${elapsedMs}ms`)
      await socket.onmessage({ data: JSON.stringify({ errCode: 0 }) })
      await delay(100)
      assert.equal(wrapper.isIMSessionReady(), false, 'Late handshake must not revive a timed-out login')
    }
    assert.equal(externalCalls, 0)
    const evidence = { status: 'PASS', scenario, sourceSha256: createHash('sha256').update(sdkSource).digest('hex'),
      implementation: 'actual wrapper + installed SDK; inert transport and synthetic profile only',
      statusAfterOpen, readyAfterOpen, outcome, elapsedMs, readyAfterCompletion: wrapper.isIMSessionReady(),
      externalCalls, realAccountAccess: false }
    console.log(JSON.stringify(evidence))
  })().catch(error => { console.error(error.message); process.exitCode = 1 }).finally(async () => {
    await wrapper.logoutSDK()
    // The SDK creates maintenance timers unrelated to these completed cases.
    process.exit(process.exitCode || 0)
  })
}
