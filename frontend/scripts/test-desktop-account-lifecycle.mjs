import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { computed, effectScope, nextTick, reactive, ref, watch } from 'vue'

// Execute the production Account setup, not a copied implementation. Every
// transport, SDK, browser permission, storage and navigation operation is local.
const read = file => readFileSync(new URL(file, import.meta.url), 'utf8').replace(/\r\n/g, '\n')
const load = async file => import(`data:text/javascript;base64,${Buffer.from(read(file)).toString('base64')}`)
const account = await load('../desktop/services/desktopAccount.js')
const navigation = await load('../desktop/navigation.js')
const { desktopBusinessError } = await load('../desktop/services/desktopBusiness.js')
const source = read('../desktop/components/DesktopAccount.vue').match(/<script setup>([\s\S]*?)<\/script>/)[1].replace(/^import .*$/gm, '')
let passed = 0
async function test(name, action) { await action(); passed++; console.log(`PASS ${name}`) }
const deferred = () => { let resolve, reject; const promise = new Promise((yes, no) => { resolve = yes; reject = no }); return { promise, resolve, reject } }
async function flush() { await nextTick(); for (let index = 0; index < 10; index++) await Promise.resolve(); await nextTick() }

async function harness(options = {}) {
  let owner = 'fixture-owner', session = 'fixture-session', sdkOwner = owner, ready = true
  const props = reactive({ active: true }), scope = effectScope(), unmount = [], calls = [], events = [], urls = [], storage = new Map()
  const initialProfile = { nickname: '原昵称', avatar: 'https://fixture.invalid/original.png', gender: 0, birthday: '', signature: '' }
  const userStore = { selfInfo: { userID: owner, nickname: initialProfile.nickname, faceURL: initialProfile.avatar }, resetUserState() { this.selfInfo = {}; calls.push(['resetUser']) } }
  const deps = {
    ...account, computed, reactive, ref, watch, defineProps: () => props, defineEmits: () => (...args) => events.push(args), defineExpose() {}, onUnmounted: callback => unmount.push(callback),
    config: { initializeRuntimeOrigin: async () => {}, getBusinessUrl: () => 'https://fixture.invalid' },
    getIMUserID: () => owner, getAuthSessionID: () => session, getBusinessToken: () => 'memory-only-token', getLoginUserIDSync: () => sdkOwner, isIMSessionReady: () => ready,
    getBundledAppVersionName: () => '0.0.0-fixture', safeContentUrl: navigation.safeContentUrl, copyDesktopText: async value => { calls.push(['copy', value]) }, desktopBusinessError,
    setSelfInfo: async value => { calls.push(['sdkProfile', value]); return options.sdkProfile?.(value) },
    logoutSDK: async () => { calls.push(['sdkLogout']); return options.sdkLogout?.() },
    clearAuth: () => { calls.push(['clearAuth']); owner = ''; session = '' }, useUserStore: () => userStore,
    useConversationStore: () => ({ resetConversationState() { calls.push(['resetConversation']) } }),
    useMessageStore: () => ({ resetMessageState() { calls.push(['resetMessage']) } }),
    useContactStore: () => ({ resetContactState() { calls.push(['resetContact']) } }),
    notificationPermission: () => 'default', notificationsEnabled: () => false,
    requestDesktopNotifications: async () => options.permission ? options.permission() : 'granted',
    setNotificationsEnabled: (valueOwner, enabled) => { calls.push(['notificationPreference', valueOwner, enabled]); return true },
    rememberDesktopClient: () => calls.push(['remember']), DESKTOP_ENTRY: '/pages/desktop/index',
    localStorage: { getItem: key => storage.get(key), setItem: (key, value) => storage.set(key, value), removeItem: key => { calls.push(['removeLocal', key]); storage.delete(key) } },
    sessionStorage: { getItem: key => storage.get(key), setItem: (key, value) => storage.set(key, value), removeItem: key => storage.delete(key) },
    navigator: { userAgent: 'offline-fixture' },
    window: { dispatchEvent: event => events.push([event.type]), location: { href: 'https://fixture.invalid/#/pages/desktop/index', assign: url => urls.push(url), replace: url => urls.push(url), reload: () => urls.push('reload') } },
    URL: class extends URL { static createObjectURL() { return 'blob:fixture-avatar' } static revokeObjectURL(url) { calls.push(['revokeBlob', url]) } },
    uni: { showModal: async value => { calls.push(['modal', value]); return options.confirm ? options.confirm(value) : { confirm: true } }, reLaunch: value => { urls.push(value.url); value.success?.(); value.complete?.() }, showToast: value => calls.push(['toast', value]), $emit: (...args) => events.push(args) },
    createDesktopBusinessClient: () => ({
      get: async path => { calls.push(['get', path]); return { code: 0, data: { ...initialProfile } } },
      post: async (path, data) => { calls.push(['post', path, data]); return options.post ? options.post(path, data) : { code: 0, data: {} } },
      upload: async (path, file) => { calls.push(['upload', path, file]); return options.upload ? options.upload(path, file) : { code: 0, data: { avatar: 'https://fixture.invalid/new.png' } } },
      dispose: () => calls.push(['disposeApi']),
    }),
  }
  const state = scope.run(() => new Function(...Object.keys(deps), `${source}\nreturn { saveProfile, chooseAvatar, enableNotifications, confirmExit, loadPanel, changePanel, profile, draft, avatarFile, avatarPreview, profileReady, busy, loading, error, notice, notifyEnabled }`)(...Object.values(deps)))
  await flush()
  assert.equal(state.profileReady.value, true, 'fixture must load the actual profile setup')
  return {
    ...state, props, userStore, calls, events, urls, storage,
    selectAvatar() { state.chooseAvatar({ target: { files: [new File(['synthetic'], 'avatar.png', { type: 'image/png' })], value: 'fixture' } }); state.draft.nickname = '新昵称' },
    async active(value) { props.active = value; await flush() },
    replaceIdentity(nextOwner, nextSession) { owner = nextOwner; session = nextSession },
    sdk(valueOwner, valueReady = true) { sdkOwner = valueOwner; ready = valueReady },
    dispose() { for (const callback of unmount) callback(); scope.stop() },
  }
}
const posts = run => run.calls.filter(call => call[0] === 'post')
const sdkWrites = run => run.calls.filter(call => call[0] === 'sdkProfile')

await test('hiding during avatar upload prevents a later metadata POST or SDK write', async () => {
  const upload = deferred(), run = await harness({ upload: () => upload.promise })
  try {
    run.selectAvatar(); const pending = run.saveProfile(); await flush(); await run.active(false)
    upload.resolve({ data: { avatar: 'https://fixture.invalid/new.png' } }); await pending
    assert.equal(posts(run).length, 0); assert.equal(sdkWrites(run).length, 0)
    assert.equal(run.profile.value.avatar, 'https://fixture.invalid/new.png')
    assert.equal(run.userStore.selfInfo.faceURL, 'https://fixture.invalid/new.png')
    assert.equal(run.draft.nickname, '新昵称'); assert.match(run.notice.value, /头像已更新/); assert.equal(run.busy.value, false)
  } finally { run.dispose() }
})

await test('hiding then reopening does not revive the old upload continuation', async () => {
  const upload = deferred(), run = await harness({ upload: () => upload.promise })
  try {
    run.selectAvatar(); const pending = run.saveProfile(); await flush(); await run.active(false); await run.active(true)
    upload.resolve({ data: { avatar: 'https://fixture.invalid/new.png' } }); await pending
    assert.equal(posts(run).length, 0); assert.equal(sdkWrites(run).length, 0)
  } finally { run.dispose() }
})

await test('SDK profile writes require the initiating SDK owner and a ready session', async () => {
  for (const [sdkOwner, sdkReady] of [['other-owner', true], ['fixture-owner', false]]) {
    const run = await harness()
    try {
      run.draft.nickname = '新昵称'; run.sdk(sdkOwner, sdkReady); await run.saveProfile()
      assert.equal(posts(run).length, 1); assert.equal(sdkWrites(run).length, 0)
      assert.equal(run.userStore.selfInfo.nickname, '新昵称')
    } finally { run.dispose() }
  }
})

await test('owner or same-owner session replacement ignores a late avatar result entirely', async () => {
  for (const [nextOwner, nextSession] of [['other-owner', 'other-session'], ['fixture-owner', 'new-session']]) {
    const upload = deferred(), run = await harness({ upload: () => upload.promise })
    try {
      run.selectAvatar(); const pending = run.saveProfile(); await flush(); run.replaceIdentity(nextOwner, nextSession)
      run.userStore.selfInfo = { userID: nextOwner, nickname: '新会话', faceURL: 'https://fixture.invalid/current.png' }
      upload.resolve({ data: { avatar: 'https://fixture.invalid/stale.png' } }); await pending
      assert.equal(posts(run).length, 0); assert.equal(sdkWrites(run).length, 0)
      assert.equal(run.userStore.selfInfo.faceURL, 'https://fixture.invalid/current.png')
    } finally { run.dispose() }
  }
})

await test('committed avatar updates local store even when metadata POST fails, without losing unsaved text', async () => {
  const run = await harness({ post: async () => { throw new Error('synthetic failure') } })
  try {
    run.selectAvatar(); await run.saveProfile()
    assert.equal(run.profile.value.avatar, 'https://fixture.invalid/new.png')
    assert.equal(run.userStore.selfInfo.faceURL, 'https://fixture.invalid/new.png')
    assert.equal(run.userStore.selfInfo.nickname, '原昵称'); assert.equal(run.draft.nickname, '新昵称')
    assert.match(run.notice.value, /头像已更新/); assert.ok(run.error.value); assert.equal(sdkWrites(run).length, 0)
    assert.equal(run.avatarFile.value, null); assert.equal(run.avatarPreview.value, '')
  } finally { run.dispose() }
})

await test('invalid avatar acknowledgement cannot dispatch metadata or claim success', async () => {
  const run = await harness({ upload: async () => ({ data: { avatar: 'javascript:alert(1)' } }) })
  try {
    run.selectAvatar(); await run.saveProfile()
    assert.equal(posts(run).length, 0); assert.equal(sdkWrites(run).length, 0)
    assert.equal(run.userStore.selfInfo.faceURL, 'https://fixture.invalid/original.png'); assert.match(run.error.value, /返回地址异常/)
  } finally { run.dispose() }
})

await test('normal confirmed profile save updates business profile and matching SDK exactly once', async () => {
  const run = await harness()
  try {
    run.selectAvatar(); await run.saveProfile()
    assert.deepEqual(posts(run).map(call => call[1]), ['/front/api/user/update_profile'])
    assert.equal(sdkWrites(run).length, 1); assert.equal(run.userStore.selfInfo.nickname, '新昵称')
    assert.equal(run.userStore.selfInfo.faceURL, 'https://fixture.invalid/new.png'); assert.equal(run.busy.value, false)
  } finally { run.dispose() }
})

await test('late browser notification grant cannot enable preferences after hide/reopen', async () => {
  const permission = deferred(), run = await harness({ permission: () => permission.promise })
  try {
    const pending = run.enableNotifications(); await run.active(false); await run.active(true)
    permission.resolve('granted'); await pending
    assert.equal(run.calls.filter(call => call[0] === 'notificationPreference').length, 0)
    assert.equal(run.notifyEnabled.value, false)
  } finally { run.dispose() }
})

await test('a logout confirmation accepted after hide/reopen cannot act on the newer view', async () => {
  const confirmation = deferred(), run = await harness({ confirm: () => confirmation.promise })
  try {
    const pending = run.confirmExit(false); await run.active(false); await run.active(true)
    confirmation.resolve({ confirm: true }); await pending
    assert.equal(posts(run).length, 0); assert.equal(run.calls.some(call => call[0] === 'clearAuth'), false)
  } finally { run.dispose() }
})

await test('sign-out coordinator starts both cleanups and exits within its deadline if SDK never settles', async () => {
  const calls = []
  await account.completeDesktopSignOut({
    current: () => true, deadlineMs: 5,
    revoke: async () => { calls.push('revoke'); return {} },
    disconnect: () => { calls.push('disconnect'); return new Promise(() => {}) },
    clearLocal: () => calls.push('clear'), finish: () => calls.push('finish'),
  })
  assert.deepEqual(calls.slice(0, 2).sort(), ['disconnect', 'revoke'])
  assert.deepEqual(calls.slice(2), ['clear', 'finish'])
})

await test('failed server revocation cannot prevent local credential removal and final navigation', async () => {
  const calls = []
  await account.completeDesktopSignOut({
    current: () => true, deadlineMs: 5,
    revoke: async () => { throw new Error('offline synthetic revocation failure') },
    disconnect: async () => {}, clearLocal: () => calls.push('clear'), finish: () => calls.push('finish'),
  })
  assert.deepEqual(calls, ['clear', 'finish'])
})

await test('sign-out coordinator cannot clear a replacement login while old cleanup settles or times out', async () => {
  for (const settle of [true, false]) {
    const revoke = deferred(), disconnect = deferred(), calls = []
    let current = true
    const pending = account.completeDesktopSignOut({
      current: () => current, deadlineMs: 5, revoke: () => revoke.promise, disconnect: () => disconnect.promise,
      clearLocal: () => calls.push('clear'), finish: () => calls.push('finish'),
    })
    await flush(); current = false
    if (settle) { revoke.resolve({}); disconnect.resolve() }
    await pending
    assert.deepEqual(calls, [])
    revoke.resolve({}); disconnect.resolve(); await flush(); assert.deepEqual(calls, [])
  }
})

await test('late cleanup completion cannot repeat clear/finish after a bounded local exit', async () => {
  const revoke = deferred(), disconnect = deferred(), calls = []
  await account.completeDesktopSignOut({
    current: () => true, deadlineMs: 5, revoke: () => revoke.promise, disconnect: () => disconnect.promise,
    clearLocal: () => calls.push('clear'), finish: () => calls.push('finish'),
  })
  assert.deepEqual(calls, ['clear', 'finish'])
  revoke.resolve({}); disconnect.resolve(); await flush()
  assert.deepEqual(calls, ['clear', 'finish'])
})

await test('actual Account exits locally and performs full browser navigation even if SDK logout never settles', async () => {
  const run = await harness({ sdkLogout: () => new Promise(() => {}) })
  try {
    await run.confirmExit(false)
    assert.deepEqual(posts(run).map(call => call[1]), ['/front/api/logout'])
    for (const expected of ['sdkLogout', 'clearAuth', 'resetUser', 'resetConversation', 'resetMessage', 'resetContact']) {
      assert.equal(run.calls.filter(call => call[0] === expected).length, 1, expected)
    }
    // Replacing only the hash remains in the same document. The following reload
    // is required to destroy the stuck SDK before the next sign-in can start.
    assert.deepEqual(run.urls, ['https://fixture.invalid/#/pages/desktop/index', 'reload'])
    assert.equal(run.storage.get('linkx.desktop.signed-out'), 'confirmed')
  } finally { run.dispose() }
})

await test('actual failed server logout still removes local settings and records a truthful one-shot notice', async () => {
  const run = await harness({ post: async () => { throw new Error('offline synthetic revocation failure') } })
  try {
    await run.confirmExit(true)
    assert.equal(run.calls.filter(call => call[0] === 'clearAuth').length, 1)
    assert.deepEqual(run.calls.filter(call => call[0] === 'removeLocal').map(call => call[1]), [
      'LinkxDesktopNotificationsV1:fixture-owner', 'linkx.desktop.drafts.v1:fixture-owner', 'linkx.desktop.browser-recents.v1:fixture-owner',
    ])
    assert.equal(run.storage.get('linkx.desktop.signed-out'), 'local-only')
    assert.equal(run.urls.at(-1), 'reload')
  } finally { run.dispose() }
})

console.log(`Desktop account lifecycle: ${passed} groups passed (actual setup; entirely offline).`)
