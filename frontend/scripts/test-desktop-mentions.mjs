import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { test } from 'node:test'
import * as vue from 'vue'
import { createDesktopCompiler, desktopStylesPlugin } from '../desktop/build/native-controls.mjs'

const source = readFileSync(new URL('../desktop/services/desktopMentions.js', import.meta.url), 'utf8')
const serviceModule = await import(`data:text/javascript;base64,${Buffer.from(source).toString('base64')}`)
const { createDesktopMentions, normalizeMention, activeTextMentions, mergeMentionSelection, filterMentionMembers, mentionErrorMessage, MENTION_PAGE_SIZE, MAX_MENTIONS } = serviceModule
const envelope = data => ({ errCode: 0, data })
const person = (id, nickname = `成员${id}`) => ({ userID: id, nickname, groupID: 'group-a', roleLevel: 20 })
const alice = person('alice', '小林'), bob = person('bob', '小陈')
const turn = () => new Promise(resolve => setImmediate(resolve))
function deferred() { let resolve, reject; const promise = new Promise((yes, no) => { resolve = yes; reject = no }); return { promise, resolve, reject } }
function fixture(overrides = {}) {
  const state = { owner: 'owner-a', sdkOwner: 'owner-a', context: 'context-a', ready: true, active: true, joined: true, role: 20, status: 0, mute: 0, calls: [], roster: [alice, bob] }
  const sdk = {
    getLoginUserIDSync: () => state.sdkOwner, isIMSessionReady: () => state.ready,
    getSpecifiedGroupsInfo: async ids => { state.calls.push(['groups', ids]); return envelope([{ groupID: 'group-a', status: state.status }]) },
    getSpecifiedGroupMembersInfo: async params => { state.calls.push(['self', params]); return envelope([{ ...person(state.owner), roleLevel: state.role, muteEndTime: state.mute }]) },
    getGroupMemberList: async params => { state.calls.push(['roster', params]); return envelope(state.roster.slice(params.offset, params.offset + params.count)) },
    getAtAllTag: async () => { state.calls.push(['all']); return 'AtAllTag' },
    createTextAtMessage: async params => { state.calls.push(['createAt', params]); return envelope({ clientMsgID: 'mention-message', sendID: state.owner, contentType: 106, atTextElem: { text: params.text, atUserList: params.atUserIDList, atUsersInfo: params.atUsersInfo, quoteMessage: params.message } }) },
    createTextMessage: async text => { state.calls.push(['createText', text]); return envelope({ clientMsgID: 'text-message', sendID: state.owner, contentType: 101, textElem: { content: text } }) },
    createQuoteMessage: async (text, quote) => { state.calls.push(['createQuote', text, quote]); return envelope({ clientMsgID: 'quote-message', sendID: state.owner, contentType: 114 }) },
    ...overrides.sdk,
  }
  const getOwner = () => state.owner
  const getMembership = overrides.getMembership || (async (groupID, owner) => { state.calls.push(['membership', groupID, owner]); return state.joined })
  const service = createDesktopMentions({ sdk, getOwner, getContext: () => state.context, current: () => state.active, getMembership, now: () => 1000000 })
  return { state, sdk, getOwner, getMembership, service }
}

test('preserves the existing all-member policy and SDK protocol, without new backend routes', async () => {
  const legacy = readFileSync(new URL('../pages/conversation/chat/index.vue', import.meta.url), 'utf8')
  const requirement = readFileSync(new URL('../../docs/IM_APP_NINE_ISSUES_MODIFICATION_PLAN.md', import.meta.url), 'utf8')
  assert.match(requirement, /任意正常群成员都可以发送 `@所有人`/)
  assert.match(legacy, /createTextAtMessage\(\{[\s\S]*?atUserIDList:[\s\S]*?atUsersInfo:/)
  assert.doesNotMatch(source, /fetch\(|uni\.request|sendMessage\(/)
  for (const role of [20, 60, 100]) {
    const f = fixture(); f.state.role = role
    const message = await f.service.createMessage({ groupID: 'group-a', text: '@所有人 请查看', mentions: [{ userID: 'old-tag', nickname: '所有人', isAll: true }] })
    assert.equal(message.contentType, 106)
    const params = f.state.calls.find(call => call[0] === 'createAt')[1]
    assert.deepEqual(params.atUserIDList, ['AtAllTag'])
    assert.deepEqual(params.atUsersInfo, [])
    assert.equal(f.state.calls.some(call => call[0] === 'roster'), false, 'all mention never expands the group roster')
  }
})
test('member pagination advances by raw count, filters self, deduplicates and keeps private IDs out of search', async () => {
  const f = fixture()
  f.state.roster = [person('owner-a'), alice, alice, ...Array.from({ length: MENTION_PAGE_SIZE - 3 }, (_, index) => person(`member-${index}`)), bob]
  const first = await f.service.loadPage({ groupID: 'group-a' })
  assert.equal(first.nextOffset, MENTION_PAGE_SIZE); assert.equal(first.hasMore, true)
  assert.equal(first.members.length, MENTION_PAGE_SIZE - 2)
  assert.equal(first.members.some(row => row.userID === 'owner-a'), false)
  const second = await f.service.loadPage({ groupID: 'group-a', offset: first.nextOffset })
  assert.deepEqual(second.members.map(row => row.userID), ['bob']); assert.equal(second.hasMore, false)
  assert.deepEqual(f.state.calls.filter(call => call[0] === 'roster').map(call => call[1]), [{ groupID: 'group-a', filter: 0, offset: 0, count: 80 }, { groupID: 'group-a', filter: 0, offset: 80, count: 80 }])
  assert.deepEqual(filterMentionMembers(first.members, 'alice'), [])
  assert.equal(filterMentionMembers(first.members, '小林').length, 1)
  assert.equal((await f.service.resolvePick({ groupID: 'group-a', member: bob })).nickname, '小陈')
})
test('selection is deduplicated, all/member exclusive, capped at the actual SDK ten-recipient limit', () => {
  const all = { userID: 'AtAllTag', nickname: '所有人', isAll: true }
  assert.deepEqual(mergeMentionSelection([alice, bob], all), [all])
  assert.deepEqual(mergeMentionSelection([all], alice), [normalizeMention(alice)])
  assert.equal(mergeMentionSelection([alice], alice).length, 1)
  const ten = Array.from({ length: MAX_MENTIONS }, (_, index) => person(`id-${index}`))
  assert.throws(() => mergeMentionSelection(ten, alice), /最多提醒 10 位/)
  assert.equal(mergeMentionSelection(ten, ten[0]).length, 10)
  assert.deepEqual(mergeMentionSelection(ten, all), [all])
})
test('only still-present complete @ tokens participate; prefixes and regex characters are handled correctly', () => {
  const selected = [{ userID: 'a', nickname: 'Ann' }, { userID: 'b', nickname: 'Anna' }, { userID: 'c', nickname: 'A+B' }]
  assert.deepEqual(activeTextMentions('@Anna 看看 @A+B ', selected).map(row => row.userID), ['b', 'c'])
  assert.deepEqual(activeTextMentions('user@Ann.invalid', selected), [])
  assert.equal(activeTextMentions('（@Ann）', selected).length, 1)
})
test('ordinary mention uses fresh roster rather than cached specified-member data and preserves old payload fields', async () => {
  const f = fixture(), quote = { clientMsgID: 'quoted', contentType: 101, textElem: { content: '原消息' } }
  const result = await f.service.createMessage({ groupID: 'group-a', text: '@小林 看看', mentions: [alice, alice], quote })
  assert.equal(result.contentType, 106)
  const params = f.state.calls.find(call => call[0] === 'createAt')[1]
  assert.deepEqual(params.atUserIDList, ['alice'])
  assert.deepEqual(params.atUsersInfo, [{ atUserID: 'alice', groupNickname: '小林' }])
  assert.deepEqual(params.message, quote); assert.notEqual(params.message, quote)
  assert.ok(f.state.calls.some(call => call[0] === 'roster'))
  f.state.roster = [bob]
  await assert.rejects(f.service.createMessage({ groupID: 'group-a', text: '@小林 看看', mentions: [alice] }), /已不在群内/)
  assert.equal(f.state.calls.filter(call => call[0] === 'createAt').length, 1)
})
test('revalidation scans later pages but detects repeated/full pages without spinning forever', async () => {
  const f = fixture()
  f.state.roster = [...Array.from({ length: MENTION_PAGE_SIZE }, (_, index) => person(`id-${index}`)), alice]
  await f.service.createMessage({ groupID: 'group-a', text: '@小林 你好', mentions: [alice] })
  assert.deepEqual(f.state.calls.filter(call => call[0] === 'roster').map(call => call[1].offset), [0, 80])
  const repeated = fixture({ sdk: { getGroupMemberList: async () => envelope(Array.from({ length: 80 }, (_, index) => person(`id-${index}`))) } })
  await assert.rejects(repeated.service.createMessage({ groupID: 'group-a', text: '@小林 你好', mentions: [alice] }), /无法继续加载/)
})
test('quote objects are never mutated by SDK construction; deleted @ tokens fall back to normal quote/text', async () => {
  const f = fixture()
  const originalCreate = f.sdk.createTextAtMessage
  f.sdk.createTextAtMessage = async params => { params.message.contentType = 101; params.message.textElem = { content: 'SDK改写' }; return originalCreate(params) }
  const quote = { clientMsgID: 'quote', contentType: 114, quoteElem: { text: '原引用' } }
  await f.service.createMessage({ groupID: 'group-a', text: '@小林 你好', mentions: [alice], quote })
  assert.deepEqual(quote, { clientMsgID: 'quote', contentType: 114, quoteElem: { text: '原引用' } })
  assert.equal((await f.service.createMessage({ groupID: 'group-a', text: '没有提醒', mentions: [alice], quote })).contentType, 114)
  assert.equal((await f.service.createMessage({ groupID: 'group-a', text: '没有提醒', mentions: [alice] })).contentType, 101)
})
test('left, dissolved, individual mute, and group mute remain blocked without restricting normal-member all', async () => {
  for (const change of [{ joined: false }, { status: 2 }, { mute: 1001 }, { status: 3, role: 20 }]) {
    const f = fixture(); Object.assign(f.state, change)
    await assert.rejects(f.service.createMessage({ groupID: 'group-a', text: '@所有人 hi', mentions: [{ userID: 'AtAllTag', isAll: true }] }))
    assert.equal(f.state.calls.some(call => call[0] === 'createAt'), false)
  }
  const admin = fixture(); admin.state.status = 3; admin.state.role = 60
  assert.equal((await admin.service.createMessage({ groupID: 'group-a', text: '@所有人 hi', mentions: [{ userID: 'AtAllTag', isAll: true }] })).contentType, 106)
})
test('owner, SDK owner, ready and active gates reject before any read', async () => {
  for (const change of [{ owner: '' }, { sdkOwner: 'other' }, { ready: false }, { active: false }]) {
    const f = fixture(); Object.assign(f.state, change)
    await assert.rejects(f.service.loadPage({ groupID: 'group-a' }))
    assert.equal(f.state.calls.length, 0)
  }
})
test('every awaited load stage rejects late owner/context/readiness/deactivation results', async () => {
  for (const stage of ['membership', 'getSpecifiedGroupsInfo', 'getSpecifiedGroupMembersInfo', 'getGroupMemberList', 'getAtAllTag']) {
    for (const change of [{ owner: 'other' }, { sdkOwner: 'other' }, { context: 'next-thread' }, { ready: false }, { active: false }]) {
      const hold = deferred(), f = fixture()
      const original = stage === 'membership' ? f.getMembership : f.sdk[stage]
      let started = false
      const delayed = async (...args) => { started = true; await hold.promise; return original(...args) }
      const service = stage === 'membership' ? createDesktopMentions({ sdk: f.sdk, getOwner: f.getOwner, getContext: () => f.state.context, current: () => f.state.active, getMembership: delayed }) : f.service
      if (stage !== 'membership') f.sdk[stage] = delayed
      const pending = service.loadPage({ groupID: 'group-a' })
      const rejects = assert.rejects(pending)
      await turn(); assert.equal(started, true)
      Object.assign(f.state, change); hold.resolve()
      await rejects
    }
  }
})
test('dispose cancels prior pages and selections; all-tag errors never masquerade as a valid all choice', async () => {
  const hold = deferred(), f = fixture({ sdk: { getGroupMemberList: async () => hold.promise } })
  const pending = f.service.loadPage({ groupID: 'group-a' }), rejected = assert.rejects(pending)
  await turn(); f.service.dispose(); hold.resolve(envelope([alice])); await rejected
  await assert.rejects(f.service.resolvePick({ groupID: 'group-a', member: alice }))
  const unavailable = fixture({ sdk: { getAtAllTag: async () => ({ errCode: 1002, errMsg: 'Raw English backend internals' }) } })
  assert.equal((await unavailable.service.loadPage({ groupID: 'group-a' })).all, null)
  await assert.rejects(unavailable.service.resolvePick({ groupID: 'group-a', member: { userID: 'forged', isAll: true } }))
  assert.equal(mentionErrorMessage(new Error('Raw English backend internals')), '群成员暂时无法加载，请重试')
})
test('message creation also rechecks scope after SDK await and refuses forged/wrong-owner/wrong-protocol results', async () => {
  for (const change of [{ owner: 'other' }, { sdkOwner: 'other' }, { context: 'next' }, { active: false }, { ready: false }]) {
    const hold = deferred(), f = fixture({ sdk: { createTextAtMessage: async () => hold.promise } })
    const pending = f.service.createMessage({ groupID: 'group-a', text: '@小林 hi', mentions: [alice] }), rejected = assert.rejects(pending)
    await turn(); Object.assign(f.state, change)
    hold.resolve(envelope({ clientMsgID: 'late', sendID: 'owner-a', contentType: 106, atTextElem: { text: '@小林 hi', atUserList: ['alice'] } })); await rejected
  }
  for (const response of [null, {}, { clientMsgID: 'bad', contentType: 101 }, { clientMsgID: 'bad', contentType: 106, sendID: 'other' }, { clientMsgID: 'bad', contentType: 106, atTextElem: { text: '@小林 hi', atUserList: ['other'] } }]) {
    const f = fixture({ sdk: { createTextAtMessage: async () => envelope(response) } })
    await assert.rejects(f.service.createMessage({ groupID: 'group-a', text: '@小林 hi', mentions: [alice] }))
  }
})
test('malformed/foreign-member envelopes fail closed and never expose raw IDs as display labels', async () => {
  for (const result of [{ data: 'invalid' }, envelope([{}]), envelope([person('alice'), { ...bob, groupID: 'other-group' }]), { errCode: 1002, data: [] }]) {
    const f = fixture({ sdk: { getGroupMemberList: async () => result } })
    await assert.rejects(f.service.loadPage({ groupID: 'group-a' }))
  }
  assert.equal(normalizeMention({ userID: 'private-id' }).nickname, '群成员')
  const nested = fixture({ sdk: { getGroupMemberList: async () => JSON.stringify({ data: JSON.stringify([alice]) }) } })
  assert.equal((await nested.service.loadPage({ groupID: 'group-a' })).members[0].nickname, '小林')
})
test('namespace adapter resolves existing raw SDK member methods and rejects unsupported features', async () => {
  const f = fixture()
  f.sdk.IMSDK = { getSpecifiedGroupMembersInfo: f.sdk.getSpecifiedGroupMembersInfo }
  delete f.sdk.getSpecifiedGroupMembersInfo
  assert.equal((await f.service.loadPage({ groupID: 'group-a' })).members.length, 2)
  delete f.sdk.IMSDK.getSpecifiedGroupMembersInfo
  await assert.rejects(f.service.loadPage({ groupID: 'group-a' }), /当前版本暂不支持/)
})

const componentURL = new URL('../desktop/components/DesktopMentionPicker.vue', import.meta.url)
const componentSource = readFileSync(componentURL, 'utf8')
function componentFixture(f = fixture()) {
  const props = vue.reactive({ groupID: 'group-a', active: true, contextKey: 'thread-a', selected: [] })
  const events = [], unmount = [], mount = [], listeners = new Map()
  const document = { hidden: false, activeElement: null, addEventListener: (name, handler) => listeners.set(name, handler), removeEventListener: name => listeners.delete(name) }
  const makeControl = label => ({ label, isConnected: true, getClientRects: () => [{}], focus() { document.activeElement = this } })
  const trigger = makeControl('composer'); trigger.focus()
  const script = componentSource.match(/<script setup>([\s\S]*?)<\/script>/)[1].replace(/^import .*? from .*?\r?\n/gm, '')
  const dependencies = { ...serviceModule, computed: vue.computed, nextTick: vue.nextTick, ref: vue.ref, watch: vue.watch, onBeforeUnmount: callback => unmount.push(callback), onMounted: callback => mount.push(callback), defineProps: () => props, defineEmits: () => (...event) => events.push(event), sdk: f.sdk, getIMUserID: f.getOwner, getAuthSessionID: () => 'fixture-auth-session', getAuthoritativeGroupMembership: f.getMembership, document }
  const instance = new Function(...Object.keys(dependencies), `${script}\nreturn {pick,close,remove,onKeydown,load,visible,members,all,loading,error,panel,searchInput}`)(...Object.values(dependencies))
  mount.forEach(callback => callback())
  return { ...f, props, events, document, makeControl, trigger, instance, unmount: () => unmount.forEach(callback => callback()), hide: () => { document.hidden = true; listeners.get('visibilitychange')?.() } }
}
test('real component setup cannot emit late picks after close, hide, context switch, inactive or unmount', async () => {
  for (const invalidate of [f => f.instance.close(), f => f.hide(), f => { f.props.contextKey = 'thread-b' }, f => { f.props.active = false }, f => f.unmount()]) {
    const f = componentFixture(); await turn()
    assert.equal(f.instance.members.value.length, 2)
    const hold = deferred(), getGroups = f.sdk.getSpecifiedGroupsInfo
    f.sdk.getSpecifiedGroupsInfo = async ids => { await hold.promise; return getGroups(ids) }
    const picking = f.instance.pick(alice)
    await turn(); invalidate(f); hold.resolve(); await picking; await turn()
    assert.equal(f.events.some(event => event[0] === 'pick'), false)
    f.unmount()
  }
})
test('real component emits normalized selection, removable chips and stops over-limit selection before SDK calls', async () => {
  const f = componentFixture(); await turn()
  f.props.selected = [alice]
  f.instance.remove(normalizeMention(alice))
  assert.deepEqual(f.events.at(-1), ['remove', 'alice'])
  await f.instance.pick(alice)
  assert.deepEqual(f.events.find(event => event[0] === 'pick'), ['pick', { userID: 'alice', nickname: '小林', isAll: false }])
  assert.equal(f.instance.visible.value, false)
  assert.equal(f.document.activeElement, f.trigger)
  f.unmount()
  const limit = componentFixture(); await turn()
  limit.props.selected = Array.from({ length: 10 }, (_, index) => person(`chosen-${index}`))
  const before = limit.state.calls.length
  await limit.instance.pick(alice)
  assert.match(limit.instance.error.value, /最多提醒 10 位/)
  assert.equal(limit.state.calls.length, before)
  limit.unmount()
})
test('real panel keyboard supports arrows, bidirectional Tab wrapping, IME and Escape focus return', async () => {
  const f = componentFixture(); await turn()
  const close = f.makeControl('close'), search = f.makeControl('search'), first = f.makeControl('all'), last = f.makeControl('member')
  const controls = [close, search, first, last], options = [first, last]
  f.instance.panel.value = { querySelectorAll: selector => selector.startsWith('.pc-mention-option') ? options : controls }
  f.instance.searchInput.value = search
  let prevented = 0
  const key = (value, extra = {}) => f.instance.onKeydown({ key: value, preventDefault() { prevented++ }, stopPropagation() {}, ...extra })
  search.focus(); key('ArrowDown'); assert.equal(f.document.activeElement, first)
  key('ArrowUp'); assert.equal(f.document.activeElement, last)
  key('Tab'); assert.equal(f.document.activeElement, close)
  key('Tab', { shiftKey: true }); assert.equal(f.document.activeElement, last)
  key('Escape', { isComposing: true }); assert.equal(f.instance.visible.value, true)
  key('Escape'); assert.equal(f.instance.visible.value, false); assert.equal(f.document.activeElement, f.trigger)
  assert.ok(prevented >= 5); f.unmount()
})
test('new composer panel compiles through production native DOM/style pipeline, without old-page navigation', () => {
  const filename = fileURLToPath(componentURL), compiler = createDesktopCompiler()
  const transformed = desktopStylesPlugin().transform(componentSource, filename)
  const { descriptor, errors } = compiler.parse(transformed.code, { filename })
  assert.deepEqual(errors, [])
  const compiled = compiler.compileScript(descriptor, { id: 'data-v-mentions-test', inlineTemplate: true }).content
  assert.match(compiled, /data-pc-native/)
  assert.doesNotMatch(compiled, /resolveComponent\("(?:input|button)"\)/)
  for (const style of descriptor.styles) assert.deepEqual(compiler.compileStyle({ source: style.content, filename, id: 'data-v-mentions-test', scoped: true }).errors, [])
  assert.doesNotMatch(componentSource, /navigateTo|navigateBack|sendMessage|member\.userID\s*\}\}/)
  assert.match(componentSource, /type="button"/)
  assert.match(componentSource, /visibilitychange/)
})
