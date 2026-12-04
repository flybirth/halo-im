import assert from 'node:assert/strict'
import { existsSync, readFileSync, readdirSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { parse, compileScript, compileTemplate, compileStyle } from '@vue/compiler-sfc'

const root = fileURLToPath(new URL('../', import.meta.url))
const read = file => readFileSync(path.join(root, file), 'utf8')
const load = async file => import(`data:text/javascript;base64,${Buffer.from(read(file)).toString('base64')}`)
const navigation = await load('desktop/navigation.js')
const resource = await load('desktop/services/ownedRequest.js')
let checks = 0
async function test(name, action) { await action(); checks++; console.log(`PASS ${name}`) }

await test('desktop entry is explicit, never an arbitrary redirect or default mobile takeover', () => {
  for (const hash of ['#/pages/desktop/index', '#/pages/desktop/index?section=contacts']) assert.equal(navigation.isDesktopEntry({ hash }), true)
  for (const hash of ['', '#/pages/login/index', '#https://example.com', '#/pages/desktop/index-extra']) assert.equal(navigation.isDesktopEntry({ hash }), false)
  assert.equal(navigation.desktopSection('unknown'), 'messages')
})
await test('desktop context survives explicit register/logout bridges within the same tab', () => {
  const state = new Map(), storage = { setItem: (key, value) => state.set(key, value), getItem: key => state.get(key) }
  assert.equal(navigation.wantsDesktopClient({ hash: '' }, storage), false)
  navigation.rememberDesktopClient(storage)
  assert.equal(navigation.wantsDesktopClient({ hash: '#/pages/login/register' }, storage), true)
  assert.equal(navigation.wantsDesktopClient({ hash: '' }, { getItem() { throw new Error('disabled') } }), false)
  navigation.rememberDesktopClient({ setItem() { throw new Error('disabled') } })
})
await test('desktop account requires matching authenticated SDK identity; cross-tab changes fail closed', () => {
  assert.equal(navigation.desktopIdentity({ storedOwner: 'a', sdkOwner: 'a', ready: true }), 'ready')
  assert.equal(navigation.desktopIdentity({ storedOwner: 'a', sdkOwner: 'a', ready: false }), 'connecting')
  assert.equal(navigation.desktopIdentity({ storedOwner: 'a', sdkOwner: null, ready: false }), 'connecting')
  assert.equal(navigation.desktopIdentity({ storedOwner: 'b', sdkOwner: 'a', ready: true }), 'conflict')
  assert.equal(navigation.desktopIdentity({ storedOwner: 'b', sdkOwner: 'b', ready: true, previousOwner: 'a' }), 'conflict')
  assert.equal(navigation.desktopIdentity({ storedOwner: '', sdkOwner: 'a', ready: true }), 'signed-out')
})
await test('keyboard navigation does not steal input, IME or OS shortcuts', () => {
  const event = { altKey: true, key: '2', target: { tagName: 'DIV' } }
  assert.equal(navigation.desktopShortcut(event), 'contacts')
  for (const patch of [{ ctrlKey: true }, { metaKey: true }, { shiftKey: true }, { isComposing: true }, { repeat: true }, { target: { tagName: 'INPUT' } }, { target: { isContentEditable: true } }, { target: { tagName: 'BUTTON', closest: () => ({ role: 'dialog' }) } }]) assert.equal(navigation.desktopShortcut({ ...event, ...patch }), '')
})
await test('links reject javascript, credentials, external redirects and malformed paths', () => {
  assert.equal(navigation.safeContentUrl('https://example.org/path'), 'https://example.org/path')
  for (const input of ['javascript:alert(1)', 'data:text/html,hi', 'https://user:password@example.org/', '//example.org', '']) assert.equal(navigation.safeContentUrl(input), '')
  assert.equal(navigation.safeDesktopRoute({ url: '/pages/live/watch?stream_id=live_example' }), '/pages/live/watch?stream_id=live_example')
  for (const input of ['https://example.org', '//example.org', '/pages/../secrets', '/pages/test\nurl']) assert.equal(navigation.safeDesktopRoute(input), '')
})
await test('copy resolves only after browser write; denial/empty value is an error', async () => {
  let finish, complete = false
  const pending = navigation.copyDesktopText(' invite ', { writeText: text => { assert.equal(text, 'invite'); return new Promise(resolve => { finish = resolve }) } }).then(() => { complete = true })
  await Promise.resolve(); assert.equal(complete, false); finish(); await pending; assert.equal(complete, true)
  await assert.rejects(navigation.copyDesktopText('x', { async writeText() { throw new Error('NotAllowedError') } }), /复制未完成/)
  await assert.rejects(navigation.copyDesktopText(' ', {}), /没有可复制/)
})
await test('resources ignore superseded, account-changed and disposed replies', () => {
  let owner = 'a'; const requests = resource.createOwnedRequest(() => owner)
  const old = requests.begin(), next = requests.begin(); assert.equal(old(), false); assert.equal(next(), true)
  owner = 'b'; assert.equal(next(), false)
  const current = requests.begin(); assert.equal(current(), true); requests.dispose(); assert.equal(current(), false)
  assert.equal(requests.begin()(), false)
})
await test('malformed list response is not silently reported as an empty list', () => {
  assert.deepEqual(resource.unwrapRecords({ data: { records: [] } }), [])
  assert.throws(() => resource.unwrapRecords({ data: { unknown: [] } }), /不完整/)
})

await test('all top-level desktop destinations have bundled assets and registered routes', () => {
  const pages = JSON.parse(read('pages.json')).pages.map(page => `/${page.path}`)
  assert.ok(pages.includes(navigation.DESKTOP_ENTRY))
  assert.equal(new Set(navigation.DESKTOP_SECTIONS.map(item => item.id)).size, 7)
  assert.deepEqual(navigation.visibleDesktopSections({}).map(item => item.id), ['messages', 'contacts', 'discover', 'favorites', 'account'])
  assert.equal(navigation.desktopSection('meetings', {}), 'messages')
  for (const item of navigation.DESKTOP_SECTIONS) assert.ok(existsSync(path.join(root, 'static/icons', item.icon)), item.icon)
  const files = readdirSync(path.join(root, 'desktop/components')).filter(file => file.endsWith('.vue'))
  for (const file of files) {
    const source = read(`desktop/components/${file}`)
    for (const match of source.matchAll(/['"`]((?:\/pages\/)[A-Za-z0-9/_-]+)/g)) assert.ok(pages.includes(match[1]), `${file}: unregistered ${match[1]}`)
    assert.doesNotMatch(source, /<iframe\b/i, `${file}: must not wrap the old application`)
    assert.doesNotMatch(source, /font-family:\s*(?:Arial|Inter|system-ui)/i)
  }
})
await test('every new desktop SFC compiles script, template and styles', () => {
  const files = ['pages/desktop/index.vue', ...readdirSync(path.join(root, 'desktop/components')).filter(file => file.endsWith('.vue')).map(file => `desktop/components/${file}`)]
  for (const filename of files) {
    const { descriptor, errors } = parse(read(filename), { filename }); assert.deepEqual(errors, [], filename)
    const script = compileScript(descriptor, { id: filename })
    const template = compileTemplate({ source: descriptor.template.content, filename, id: filename, compilerOptions: { bindingMetadata: script.bindings } })
    assert.deepEqual(template.errors, [], filename)
    for (const style of descriptor.styles) assert.deepEqual(compileStyle({ source: style.content, filename, id: filename }).errors, [], filename)
  }
})

// Execute the real Favorites setup script with isolated, in-memory dependencies.
function favoritesHarness(overrides = {}) {
  const source = read('desktop/components/DesktopFavorites.vue').match(/<script setup>([\s\S]*?)<\/script>/)[1].replace(/^import .*$/gm, '')
  const deps = {
    ref: value => ({ value }), watch() {}, onMounted() {}, onUnmounted() {}, defineProps: () => ({ active: true }), defineEmits: () => () => {},
    IMSDK: { on() {}, off() {} }, IMEvents: { OnNewRecvMessageRevoked: 'revoke' }, unwrapIMData: value => value?.data || value,
    getLoginUserIDSync: () => 'fixture-owner', isIMSessionReady: () => true,
    createOwnedRequest: resource.createOwnedRequest, unwrapRecords: resource.unwrapRecords, getIMUserID: () => 'fixture-owner',
    getAuthSessionID: () => 'fixture-session', getBusinessToken: () => 'fixture-token',
    config: { initializeRuntimeOrigin: async () => {}, getBusinessUrl: () => 'https://fixture.invalid' },
    uni: { showModal: async () => ({ confirm: true }) },
    ...overrides,
  }
  deps.createDesktopBusinessClient = () => ({get: overrides.get || (async () => ({data:{records:[],total:0}})),post:overrides.post || (async () => ({})),dispose(){}})
  delete deps.get; delete deps.post
  return new Function(...Object.keys(deps), `${source}\nreturn { load, confirmDelete, openOriginal, items, loading, deleting, confirming, loaded, query, appliedQuery, page, hasMore, error, feedback, onRevoked, snapshot, forwardItem, opening }`)(...Object.values(deps))
}
function deferred() {
  let resolve, reject
  const promise = new Promise((yes, no) => { resolve = yes; reject = no })
  return { promise, resolve, reject }
}
async function microtasks() { for (let i = 0; i < 5; i++) await Promise.resolve() }

await test('favorites never deletes during a list request or revives deleted items via stale load', async () => {
  let resolveList, deletes = 0, listCalls = 0
  const state = favoritesHarness({
    get: () => { listCalls++; if (listCalls === 1) return new Promise(resolve => { resolveList = resolve }); return Promise.resolve({ data: { records: [], total: 0 } }) },
    post: async () => { deletes++; return {} },
  })
  const pending = state.load(true); await state.confirmDelete({ id: 1 }); assert.equal(deletes, 0)
  resolveList({ data: { records: [{ id: 1 }], total: 1 } }); await pending
  await state.confirmDelete({ id: 1 }); assert.equal(deletes, 1); assert.deepEqual(state.items.value, []); assert.equal(listCalls, 2)
})
await test('favorites serializes confirmation, delayed delete POST, and mandatory refresh under one lock', async () => {
  const confirmation = deferred(), mutation = deferred(), refresh = deferred()
  let listCalls = 0, deletes = 0, confirmations = 0
  const queries = []
  const state = favoritesHarness({
    get: (_url, params) => { listCalls++; queries.push(params); return listCalls === 1 ? Promise.resolve({ data: { records: [{ id: 1 }, { id: 2 }], total: 2 } }) : refresh.promise },
    post: () => { deletes++; return mutation.promise },
    uni: { showModal: () => { confirmations++; return confirmation.promise } },
  })
  state.query.value = '原搜索'; await state.load(true)
  state.query.value = '尚未提交的搜索'
  const deletion = state.confirmDelete({ id: 1 })
  assert.equal(state.confirming.value, true)
  await state.load(true); await state.load(false); await state.confirmDelete({ id: 2 })
  assert.equal(listCalls, 1); assert.equal(confirmations, 1); assert.equal(deletes, 0)
  confirmation.resolve({ confirm: true }); await microtasks()
  assert.equal(deletes, 1); assert.equal(state.deleting.value, 1); assert.equal(state.confirming.value, false)
  // This is the original regression: public list loads must not begin while
  // DELETE is pending, otherwise its later refresh could be skipped.
  await state.load(true); await state.load(false); await state.confirmDelete({ id: 2 }); await state.openOriginal({ id: 2 })
  assert.equal(listCalls, 1); assert.equal(deletes, 1); assert.equal(confirmations, 1)
  mutation.resolve({}); await microtasks()
  assert.equal(listCalls, 2, 'successful deletion must immediately request page one')
  assert.equal(state.loading.value, true); assert.equal(state.deleting.value, 1)
  assert.deepEqual(state.items.value, [{ id: 2 }])
  assert.deepEqual(queries[1], { page: 1, page_size: 20, keyword: '原搜索' }, 'delete refresh retains the submitted filter')
  await state.load(true); await state.load(false); await state.confirmDelete({ id: 2 })
  assert.equal(listCalls, 2); assert.equal(deletes, 1)
  refresh.resolve({ data: { records: [{ id: 2 }], total: 1 } }); await deletion
  assert.deepEqual(state.items.value, [{ id: 2 }]); assert.equal(state.deleting.value, null); assert.equal(state.loading.value, false)
  assert.equal(state.feedback.value, '收藏已删除')
})
await test('favorites keeps successful deletion after refresh failure and unlocks first-page retry', async () => {
  let listCalls = 0
  const state = favoritesHarness({
    get: async () => {
      listCalls++
      if (listCalls === 2) throw new Error('network timeout')
      return { data: { records: listCalls === 1 ? [{ id: 1 }, { id: 2 }] : [{ id: 2 }], total: 2 } }
    },
  })
  await state.load(true); state.page.value = 3; state.hasMore.value = true
  await state.confirmDelete({ id: 1 })
  assert.deepEqual(state.items.value, [{ id: 2 }])
  assert.equal(state.error.value, '收藏已删除，但列表刷新失败，请重试')
  assert.equal(state.feedback.value, '收藏已删除'); assert.equal(state.hasMore.value, false); assert.equal(state.page.value, 1)
  assert.equal(state.deleting.value, null); assert.equal(state.loading.value, false); assert.equal(state.loaded.value, false)
  await state.load(true)
  assert.equal(listCalls, 3); assert.equal(state.error.value, ''); assert.equal(state.loaded.value, true)
})
await test('cancelled/failed favorite deletion preserves list and releases both locks', async () => {
  let listCalls = 0, deletes = 0, shouldConfirm = false
  const state = favoritesHarness({
    get: async () => { listCalls++; return { data: { records: [{ id: 1 }], total: 1 } } },
    post: async () => { deletes++; throw new Error('network timeout') },
    uni: { showModal: async () => ({ confirm: shouldConfirm }) },
  })
  await state.load(true); await state.confirmDelete({ id: 1 })
  assert.equal(deletes, 0); assert.equal(state.confirming.value, false); assert.equal(state.deleting.value, null)
  shouldConfirm = true; await state.confirmDelete({ id: 1 })
  assert.equal(deletes, 1); assert.equal(listCalls, 1); assert.deepEqual(state.items.value, [{ id: 1 }])
  assert.equal(state.error.value, '删除未完成，请重试'); assert.equal(state.confirming.value, false); assert.equal(state.deleting.value, null)
  await state.load(true); assert.equal(listCalls, 2)
})
await test('favorite mutation cannot refresh or update a different account or disposed workspace', async () => {
  for (const disposeInstead of [false, true]) {
    const mutation = deferred()
    let owner = 'fixture-owner', unmount, listCalls = 0
    const state = favoritesHarness({
      getIMUserID: () => owner,
      onUnmounted: callback => { unmount = callback },
      get: async () => { listCalls++; return { data: { records: [{ id: 1 }], total: 1 } } },
      post: () => mutation.promise,
    })
    await state.load(true)
    const deletion = state.confirmDelete({ id: 1 }); await microtasks()
    if (disposeInstead) unmount(); else owner = 'other-owner'
    mutation.resolve({}); await deletion
    assert.equal(listCalls, 1); assert.deepEqual(state.items.value, [{ id: 1 }]); assert.equal(state.feedback.value, '')
  }
})
await test('favorite original lookup is single-flight and cannot navigate after hide/reopen', async () => {
  const pending = deferred(), props = { active: true }, events = []; let activeChanged, calls = 0
  const state = favoritesHarness({
    defineProps: () => props, watch: (_source, callback) => { activeChanged = callback }, defineEmits: () => (...args) => events.push(args),
    useConversationStore: () => ({ conversationList: [] }), getOneConversation: () => { calls++; return pending.promise },
  })
  const item = { source_conversation_id: 'c1', source_message_id: 'm1', message_snapshot: { sendID: 'other' } }
  const first = state.openOriginal(item); assert.equal(state.opening.value, true)
  await state.openOriginal(item); assert.equal(calls, 1)
  props.active = false; activeChanged(false); props.active = true; state.loaded.value = true; activeChanged(true)
  pending.resolve({ data: { conversationID: 'c1' } }); await first
  assert.equal(events.length, 0); assert.equal(state.opening.value, false)
})
await test('favorite revocation closes forwarding and survives list refresh; foreign SDK is ignored', () => {
  let sdkOwner = 'fixture-owner'
  const state = favoritesHarness({ getLoginUserIDSync: () => sdkOwner })
  const item = { id: 1, message_snapshot: { clientMsgID: 'm1', contentType: 101 } }
  state.forwardItem.value = item; state.onRevoked({ data: { clientMsgID: 'm1' } })
  assert.equal(state.forwardItem.value, null); assert.equal(state.snapshot(item).contentType, 111)
  assert.equal(state.snapshot(JSON.parse(JSON.stringify(item))).isRevoked, true)
  sdkOwner = 'other-owner'; state.onRevoked({ data: { clientMsgID: 'm2' } })
  assert.equal(state.snapshot({ message_snapshot: { clientMsgID: 'm2', contentType: 101 } }).contentType, 101)
})
console.log(`Desktop workspace: ${checks} groups passed (offline; not real-account or media acceptance).`)
