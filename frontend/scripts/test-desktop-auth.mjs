import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { computed, nextTick, reactive, ref } from 'vue'

const source = readFileSync(new URL('../desktop/services/desktopAuth.js', import.meta.url), 'utf8')
const auth = await import(`data:text/javascript;base64,${Buffer.from(source).toString('base64')}`)
const valid = { username: ' 测试用户 ', email: ' Example@EXAMPLE.test ', code: '123456', password: 'example password', confirmPassword: 'example password', invitationCode: ' INVITE ' }
const device = { platformID: 5, deviceID: 'offline-device' }
const credentials = { user_id: 'fixture-user', im_token: 'fixture-im', token: 'fixture-token', refresh_token: 'fixture-refresh' }
let checks = 0
async function test(name, action) { await action(); checks++; console.log(`PASS ${name}`) }
function deferred() { let resolve, reject; const promise = new Promise((yes, no) => { resolve = yes; reject = no }); return { promise, resolve, reject } }

await test('registration and reset preserve original routes, field names and device identity', async () => {
  const calls = []
  const service = auth.createDesktopAuth({ post: async (...args) => { calls.push(args); return { code: 0, data: args[0].includes('/reset') ? null : credentials } } })
  assert.deepEqual(await service.submit('register', valid, device), credentials)
  assert.deepEqual(calls[0], ['/front/api/register/email', { username: '测试用户', email: 'example@example.test', email_code: '123456', password: valid.password, invitation_code: 'INVITE', platform_id: 5, device_id: device.deviceID }, { silent: true, ignoreAuthExpired: true }])
  assert.deepEqual(await service.submit('recover', valid, device), { email: 'example@example.test', reset: true })
  assert.deepEqual(calls[1][1], { email: 'example@example.test', code: '123456', new_password: valid.password })
  assert.equal(calls[1][0], '/front/api/password/reset')
  await service.submit('login', { account: ' test-account ', password: ' exact password ' }, device)
  assert.equal(calls[2][0], '/front/api/login'); assert.equal(calls[2][1].password, ' exact password ')
})
await test('invalid form fields never reach business requests', async () => {
  let writes = 0
  const service = auth.createDesktopAuth({ post: async () => { writes++ } })
  for (const patch of [{ username: ' ' }, { email: 'bad' }, { code: '12345' }, { password: 'short' }, { confirmPassword: 'different' }]) {
    await assert.rejects(async () => service.submit('register', { ...valid, ...patch }, device), auth.DesktopAccountError)
  }
  await assert.rejects(async () => service.submit('login', { account: '', password: '' }, device), /请输入/)
  assert.equal(writes, 0)
})
await test('email cooldown is per purpose and normalized email, based on deadline rather than timer ticks', async () => {
  let clock = 1000; const routes = []
  const service = auth.createDesktopAuth({ now: () => clock, post: async path => { routes.push(path); return { code: 0, data: { sent: true, delivery_configured: true } } } })
  await service.sendCode('register', valid.email)
  assert.equal(service.remaining('register', 'example@example.test'), 60)
  await assert.rejects(service.sendCode('register', 'EXAMPLE@example.test'), /稍候/)
  assert.equal(service.remaining('recover', valid.email), 0)
  const reset = await service.sendCode('recover', valid.email)
  assert.match(reset.message, /若该邮箱已绑定账号/, 'Do not confirm that a reset email exists')
  clock += 61000
  assert.equal(service.remaining('register', valid.email), 0)
  await service.sendCode('register', valid.email)
  assert.deepEqual(routes, ['/front/api/register/send_code', '/front/api/password/send_code', '/front/api/register/send_code'])
})
await test('unconfigured or uncertain email delivery never starts a success countdown', async () => {
  for (const data of [null, {}, { sent: false }, { sent: true, delivery_configured: false }]) {
    const service = auth.createDesktopAuth({ post: async () => ({ code: 0, data }) })
    await assert.rejects(service.sendCode('register', valid.email), auth.DesktopAccountError)
    assert.equal(service.remaining('register', valid.email), 0)
  }
})
await test('registration, reset and code requests share a duplicate-write lock', async () => {
  const pending = deferred(); let calls = 0
  const service = auth.createDesktopAuth({ post: () => { calls++; return pending.promise } })
  const first = service.submit('register', valid, device)
  await assert.rejects(service.submit('register', valid, device), /处理中/)
  await assert.rejects(service.sendCode('recover', valid.email), /处理中/)
  pending.resolve({ code: 0, data: credentials }); await first; assert.equal(calls, 1)
})
await test('deactivation and session changes reject late account or email responses', async () => {
  for (const kind of ['register', 'code']) {
    const pending = deferred(); let active = true
    const service = auth.createDesktopAuth({ current: () => active, post: () => pending.promise })
    const result = kind === 'register' ? service.submit('register', valid, device) : service.sendCode('register', valid.email)
    active = false; pending.resolve({ code: 0, data: kind === 'register' ? credentials : { sent: true } })
    await assert.rejects(result, /账号或页面已改变/)
    assert.equal(service.remaining('register', valid.email), 0)
  }
  const pending = deferred(); let epoch = 1
  const service = auth.createDesktopAuth({ scope: () => epoch, post: () => pending.promise })
  const result = service.submit('recover', valid); epoch++; pending.resolve({ code: 0, data: null })
  await assert.rejects(result, /页面已改变/)
})
await test('write failures and unknown results are not replayed or declared successful', async () => {
  for (const response of [undefined, {}, { code: 401 }, { code: 500 }, { code: 0, data: {} }]) {
    let calls = 0
    const service = auth.createDesktopAuth({ post: async () => { calls++; return response } })
    await assert.rejects(service.submit('register', valid, device), auth.DesktopAccountError)
    assert.equal(calls, 1)
  }
  let calls = 0
  const service = auth.createDesktopAuth({ post: async () => { calls++; throw new Error('Network timeout') } })
  await assert.rejects(service.submit('recover', valid)); assert.equal(calls, 1)
  for (const response of [{ code: 0 }, { code: 0, data: {} }, { code: 0, data: { reset: false } }]) {
    const reset = auth.createDesktopAuth({ post: async () => response })
    await assert.rejects(reset.submit('recover', valid), auth.DesktopAccountError)
  }
})
await test('user feedback is Chinese and does not echo raw internal exception details', () => {
  for (const message of ['Error 1002 NoPermissionError', 'HTTP 500', '验证码错误 /internal/path secret_token']) {
    const text = auth.desktopAccountError(new Error(message))
    assert.match(text, /[\u3400-\u9fff]/); assert.doesNotMatch(text, /1002|500|internal|secret_token/)
  }
  assert.equal(auth.desktopAccountError(new Error('验证码错误')), '验证码不正确，请检查后重试')
  assert.equal(auth.desktopAccountError(new Error('聊天登录未完成，请重新登录')), '聊天连接未完成，请稍后重试')
  assert.equal(auth.desktopAccountError(new Error('用户不存在')), '账号或密码不正确，请检查后重试')
  assert.equal(auth.desktopAccountError(new Error('登录已完成，但会话页面打开失败，请重启应用')), '登录已完成，但页面没有打开，请刷新后再进')
})

// Exercise actual component setup with in-memory dependencies. There is no
// transport, storage write, external account or real registration in this test.
function harness(overrides = {}) {
  const source = readFileSync(new URL('../desktop/components/DesktopLogin.vue', import.meta.url), 'utf8').match(/<script setup>([\s\S]*?)<\/script>/)[1].replace(/^import .*$/gm, '')
  const hooks = { mounted: [], unmounted: [] }, events = []
  const deps = {
    computed, nextTick, reactive, ref, onMounted: fn => hooks.mounted.push(fn), onUnmounted: fn => hooks.unmounted.push(fn),
    defineProps: () => ({ restoring: false }), defineEmits: () => (...args) => events.push(args),
    post: async () => ({ code: 0, data: credentials }), getIMUserID: () => '', getAuthSessionID: () => 'fixture-session', getClientDeviceID: () => device.deviceID, getOpenIMPlatformID: () => device.platformID,
    authInProgress: ref(false), startAuthFlow: (_source, task) => ({ started: true, promise: Promise.resolve().then(task) }), completeAppAuthentication: async (_data, { openHome }) => openHome(),
    createDesktopAuth: auth.createDesktopAuth, desktopAccountError: auth.desktopAccountError,
    setInterval: () => 123, clearInterval: () => {}, ...overrides,
  }
  const state = new Function(...Object.keys(deps), `${source}\nreturn {form,mode,error,feedback,busy,sendingCode,submit,sendCode,changeMode,countdown,locked}`)(...Object.values(deps))
  return { ...state, hooks, events }
}
await test('real desktop form completes registration through original authentication and never redirects to old form', async () => {
  const state = harness(); await state.changeMode('register'); Object.assign(state.form, valid)
  await state.submit()
  assert.deepEqual(state.events, [['authenticated']]); assert.equal(state.form.password, ''); assert.equal(state.form.code, '')
})
await test('reset returns to new login with email and explicit success, never authenticates automatically', async () => {
  let authenticated = 0
  const state = harness({ post: async () => ({ code: 0, data: null }), completeAppAuthentication: async () => { authenticated++ } })
  await state.changeMode('recover'); Object.assign(state.form, valid); await state.submit()
  assert.equal(state.mode.value, 'login'); assert.equal(state.form.account, 'example@example.test'); assert.equal(state.form.password, '')
  assert.match(state.feedback.value, /密码已重置/); assert.equal(authenticated, 0); assert.deepEqual(state.events, [])
})
await test('form mode changes and unmount remove passwords/code; restore state cannot submit', async () => {
  let writes = 0, cleared = 0
  const state = harness({ post: async () => { writes++ }, clearInterval: () => { cleared++ } })
  Object.assign(state.form, valid); await state.changeMode('recover'); assert.equal(state.form.password, ''); assert.equal(state.form.code, '')
  Object.assign(state.form, valid); state.hooks.unmounted.forEach(fn => fn()); assert.equal(state.form.password, ''); assert.equal(cleared, 1)
  const restoring = harness({ defineProps: () => ({ restoring: true }), post: async () => { writes++ } })
  Object.assign(restoring.form, valid); await restoring.submit(); await restoring.sendCode(); assert.equal(writes, 0)
})
await test('real form ignores a late registration response after another account becomes active', async () => {
  let owner = ''; const pending = deferred(); let authenticated = 0
  const state = harness({ getIMUserID: () => owner, post: () => pending.promise, completeAppAuthentication: async () => { authenticated++ } })
  await state.changeMode('register'); Object.assign(state.form, valid)
  const result = state.submit(); await Promise.resolve(); owner = 'different-owner'; pending.resolve({ code: 0, data: credentials }); await result
  assert.equal(authenticated, 0); assert.deepEqual(state.events, [])
})
await test('same-account session replacement invalidates a late form response too', async () => {
  let session = 'session-one'; const pending = deferred(); let authenticated = 0
  const state = harness({ getAuthSessionID: () => session, post: () => pending.promise, completeAppAuthentication: async () => { authenticated++ } })
  await state.changeMode('register'); Object.assign(state.form, valid)
  const result = state.submit(); await Promise.resolve(); session = 'session-two'; pending.resolve({ code: 0, data: credentials }); await result
  assert.equal(authenticated, 0); assert.deepEqual(state.events, [])
})
console.log(`Desktop account: ${checks} groups passed (offline only; no real login, email, registration or reset).`)
