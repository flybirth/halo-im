import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import { parse, compileScript, compileTemplate } from '@vue/compiler-sfc'

const source = await readFile(new URL('../services/desktopLiveShare.js', import.meta.url), 'utf8')
const { createDesktopLiveShare, desktopLiveShareError, desktopLiveInviteText } = await import(`data:text/javascript;base64,${Buffer.from(source).toString('base64')}`)
const stream = { stream_id: 'live_abc123', title: '直播会议' }
const alice = { targetType: 'friend', targetID: 'alice' }, bob = { friendUserID: 'bob' }, group = { groupID: 'group' }
const deferred = () => { let resolve, reject; const promise = new Promise((a, b) => { resolve = a; reject = b }); return { promise, resolve, reject } }
let passed = 0
async function test(name, run) { await run(); passed++; process.stdout.write(`PASS ${name}\n`) }
function sdk(overrides = {}) {
  let ids = 0
  return {
    getLoginUserIDSync: () => 'owner', isIMSessionReady: () => true,
    getFriendList: async () => ({ data: [{ friendInfo: { friendUserID: 'alice' } }, { userID: 'bob' }] }),
    getJoinedGroupList: async () => ({ data: [{ groupID: 'group' }] }),
    getOneConversation: async () => ({}),
    createCustomMessage: async () => ({ clientMsgID: `message-${++ids}`, sendID: 'owner' }),
    sendMessage: async ({ message }) => ({ data: { ...message, status: 2 } }),
    ...overrides,
  }
}
function share(adapter, overrides = {}) {
  return createDesktopLiveShare({ sdk: adapter, getOwner: () => 'owner', getSession: () => 'session', ...overrides })
}

await test('original live-card, offline push and friend/group route contracts are preserved', async () => {
  const conversations = [], payloads = [], sends = []
  const adapter = sdk({
    getOneConversation: async value => { conversations.push(value); return { errCode: 0, data: {} } },
    createCustomMessage: async (raw, extension, description) => {
      const payload = JSON.parse(raw); payloads.push(payload)
      assert.equal(extension, 'linkx.live.invite.v1'); assert.equal(description, desktopLiveInviteText(stream))
      return JSON.stringify({ errCode: 0, data: { clientMsgID: `id-${payloads.length}`, sendID: 'owner' } })
    },
    sendMessage: async value => { sends.push(value); return { errCode: 0, data: { ...value.message, status: 2 } } },
  })
  const sender = share(adapter)
  const result = await sender.send(stream, [alice, alice, group])
  assert.equal(result.sent, 2); assert.equal(result.total, 2); assert.equal(result.retryCount, 0)
  assert.deepEqual(conversations, [{ sourceID: 'alice', sessionType: 1 }, { sourceID: 'group', sessionType: 3 }])
  assert.deepEqual(payloads[0], { protocol: 'linkx.live.invite.v1', customType: 230, stream_id: 'live_abc123', title: '直播会议' })
  assert.equal(sends[0].recvID, 'alice'); assert.equal(sends[0].groupID, '')
  assert.equal(sends[1].recvID, ''); assert.equal(sends[1].groupID, 'group')
  assert.equal(JSON.parse(sends[1].offlinePushInfo.ex).conversationType, 3)
  await sender.send(stream, [alice, group]); assert.equal(sends.length, 2, 'confirmed messages are not resent')
})

await test('SDK owner and readiness gates prevent even roster calls and preserve Chinese feedback', async () => {
  for (const override of [{ getLoginUserIDSync: () => 'other' }, { isIMSessionReady: () => false }, { isIMSessionReady: undefined }]) {
    let calls = 0
    const sender = share(sdk({ ...override, getFriendList: async () => { calls++; return [] }, getJoinedGroupList: async () => { calls++; return [] } }))
    assert.throws(sender.assertReady, /消息服务正在连接/)
    await assert.rejects(sender.send(stream, [alice]), /消息服务正在连接/)
    assert.equal(calls, 0)
  }
  assert.equal(desktopLiveShareError(new Error('raw secret token')), '邀请操作未完成，请稍后重试')
})

await test('every awaited SDK phase rechecks owner, auth session, SDK identity and readiness', async () => {
  for (const stage of ['getFriendList', 'getJoinedGroupList', 'getOneConversation', 'createCustomMessage', 'sendMessage']) {
    for (const mutation of ['owner', 'auth', 'sdk', 'ready', 'page']) {
      let owner = 'owner', auth = 'session', sdkOwner = 'owner', ready = true, active = true, sends = 0
      const adapter = sdk({ getLoginUserIDSync: () => sdkOwner, isIMSessionReady: () => ready, sendMessage: async ({ message }) => { sends++; return { ...message, status: 2 } } })
      const original = adapter[stage]
      adapter[stage] = async (...args) => {
        const value = await original(...args)
        if (mutation === 'owner') owner = 'other'
        if (mutation === 'auth') auth = 'new-login'
        if (mutation === 'sdk') sdkOwner = 'other'
        if (mutation === 'ready') ready = false
        if (mutation === 'page') active = false
        return value
      }
      const sender = share(adapter, { getOwner: () => owner, getSession: () => auth, current: () => active })
      const outcome = await sender.send(stream, [alice, bob]).then(value => value, error => error)
      assert.equal(sends, stage === 'sendMessage' ? 1 : 0, `${stage}/${mutation}`)
      assert.equal(sender.snapshot().sent, 0)
      if (['owner', 'auth', 'page'].includes(mutation)) assert.ok(outcome instanceof Error)
      if (stage === 'sendMessage') assert.equal(sender.snapshot().unknown, 1)
    }
  }
})

await test('invalid/removed recipients are never sent and malformed roster results fail closed', async () => {
  let sends = 0
  const sender = share(sdk({ sendMessage: async ({ message }) => { sends++; return { ...message, status: 2 } } }))
  const result = await sender.send(stream, [{ targetID: 'removed', targetType: 'friend' }, group])
  assert.equal(result.failed, 1); assert.equal(result.sent, 1); assert.equal(sends, 1)
  for (const roster of [undefined, null, {}, { errCode: 1002, data: [] }, { data: { errCode: 1002, data: [] } }]) {
    const failed = share(sdk({ getFriendList: async () => roster, sendMessage: async () => { sends++ } }))
    const outcome = await failed.send(stream, [alice]); assert.equal(outcome.sent, 0); assert.equal(outcome.failed, 1)
  }
  assert.equal(sends, 1)
})

await test('conversation/create errors or foreign sender do not submit a message', async () => {
  for (const override of [
    { getOneConversation: async () => ({ errCode: 1002, data: {} }) },
    { createCustomMessage: async () => ({ errCode: 1002, data: { clientMsgID: 'bad' } }) },
    { createCustomMessage: async () => ({}) },
    { createCustomMessage: async () => ({ clientMsgID: 'foreign', sendID: 'other' }) },
  ]) {
    let sends = 0
    const result = await share(sdk({ ...override, sendMessage: async () => { sends++ } })).send(stream, [alice])
    assert.equal(result.failed, 1); assert.equal(result.unknown, 0); assert.equal(sends, 0)
  }
})

await test('empty/error/mismatched ACK is uncertain; explicit retry keeps the same object and message ID', async () => {
  for (const invalid of [undefined, null, {}, { errCode: 1002, data: { clientMsgID: 'stable', status: 2 } }, { data: { errCode: 1002, clientMsgID: 'stable' } }, { clientMsgID: 'different', status: 2 }, { clientMsgID: 'stable', sendID: 'other' }, { clientMsgID: 'stable', status: 1 }, { clientMsgID: 'stable', status: 3 }]) {
    let creates = 0, sends = 0; const attempts = []
    const sender = share(sdk({ createCustomMessage: async () => { creates++; return { clientMsgID: 'stable' } }, sendMessage: async ({ message }) => { sends++; attempts.push(message); return sends === 1 ? invalid : { errCode: 0, data: JSON.stringify({ clientMsgID: 'stable', status: 2 }) } } }))
    const result = await sender.send(stream, [alice])
    assert.equal(result.sent, 0); assert.equal(result.unknown, 1); assert.equal(result.retryCount, 1)
    assert.match(result.notice, /尚未确认.*先查看聊天记录.*原邀请/)
    assert.equal(sends, 1, 'no automatic retry')
    assert.equal((await sender.retry()).sent, 1); assert.equal(creates, 1); assert.equal(attempts[0], attempts[1]); assert.equal(attempts[1].clientMsgID, 'stable')
    await sender.retry(); assert.equal(sends, 2)
  }
})

await test('send rejection remains uncertain and a later preparation failure does not erase uncertainty', async () => {
  let attempts = 0, available = true
  const sender = share(sdk({
    getFriendList: async () => available ? [{ friendUserID: 'alice' }] : [],
    sendMessage: async () => { attempts++; throw Error('transport ended') },
  }))
  assert.equal((await sender.send(stream, [alice])).unknown, 1)
  available = false
  const retry = await sender.retry(); assert.equal(retry.unknown, 1); assert.equal(retry.failed, 0); assert.equal(attempts, 1)
})

await test('multi-recipient partial results do not hide uncertainty and retry only unfinished recipients', async () => {
  const attempts = new Map(), ids = new Map()
  const sender = share(sdk({ sendMessage: async ({ recvID, groupID, message }) => {
    const id = recvID || groupID, count = (attempts.get(id) || 0) + 1; attempts.set(id, count)
    if (ids.has(id)) assert.equal(message.clientMsgID, ids.get(id)); else ids.set(id, message.clientMsgID)
    if (id === 'bob' && count === 1) return null
    return { ...message, status: 2 }
  } }))
  const first = await sender.send(stream, [alice, bob, group]); assert.equal(first.sent, 2); assert.equal(first.unknown, 1)
  assert.match(first.notice, /已分享给 2 个会话.*1 个会话的送达结果尚未确认/)
  await sender.retry(); assert.deepEqual([...attempts], [['alice', 1], ['bob', 2], ['group', 1]])
})

await test('single-flight lock prevents repeated UI callbacks or retry from submitting twice', async () => {
  let sends = 0; const ack = deferred()
  const sender = share(sdk({ sendMessage: async ({ message }) => { sends++; const result = await ack.promise; return { ...message, ...result } } }))
  const first = sender.send(stream, [alice])
  await assert.rejects(sender.send(stream, [alice]), /正在发送/)
  for (let tick = 0; tick < 30 && !sends; tick++) await Promise.resolve()
  assert.equal(sends, 1); assert.equal(sender.snapshot().busy, true)
  ack.resolve({ status: 2 }); assert.equal((await first).sent, 1); assert.equal(sends, 1)
})

await test('late completion after disposal cannot publish or start the next recipient', async () => {
  const ack = deferred(), updates = []; let sends = 0
  const sender = share(sdk({ sendMessage: async ({ message }) => { sends++; await ack.promise; return { ...message, status: 2 } } }), { onChange: state => updates.push(state) })
  const first = sender.send(stream, [alice, bob])
  for (let tick = 0; tick < 30 && !sends; tick++) await Promise.resolve()
  const before = updates.length; sender.dispose(); ack.resolve()
  await assert.rejects(first); assert.equal(updates.length, before); assert.equal(sends, 1)
})

await test('invalid stream/selection never enters SDK or creates retry records', async () => {
  let calls = 0
  const sender = share(sdk({ getFriendList: async () => { calls++; return [] } }))
  await assert.rejects(sender.send({ stream_id: 'https://unexpected.example' }, [alice]))
  await assert.rejects(sender.send(stream, []))
  await assert.rejects(sender.send(stream, [null, { targetID: '' }]))
  assert.equal(calls, 0); assert.equal(sender.snapshot().retryCount, 0)
})

const component = await readFile(new URL('../components/DesktopLive.vue', import.meta.url), 'utf8')
await test('native invitation selection opens only for current active account and valid stream', async () => {
  const body = component.match(/function invite\(stream\) \{([\s\S]*?)\n\}/)?.[1]
  assert.ok(body)
  let valid = true; const invitation={value:null},props={active:true}
  const invite = new Function('current','props','invitation',`return function invite(stream) {${body}\n}`)(()=>valid,props,invitation)
  invite(stream);assert.equal(invitation.value.stream_id,stream.stream_id);assert.notEqual(invitation.value,stream)
  invite({...stream,title:'changed'});assert.equal(invitation.value.title,stream.title)
  invitation.value=null;valid=false;invite(stream);assert.equal(invitation.value,null)
  valid=true;props.active=false;invite(stream);assert.equal(invitation.value,null)
  props.active=true;invite({stream_id:'https://example.invalid'});assert.equal(invitation.value,null)
})

await test('new live component compiles and uses only independent safe sharing with explicit retry', async () => {
  const { descriptor, errors } = parse(component); assert.deepEqual(errors, [])
  const script = compileScript(descriptor, { id: 'desktop-live' })
  const compiled = compileTemplate({ source: descriptor.template.content, filename: 'DesktopLive.vue', id: 'desktop-live', compilerOptions: { bindingMetadata: script.bindings } })
  assert.deepEqual(compiled.errors, [])
  assert.doesNotMatch(component, /utils\/liveShare|shareLiveSession|sdk\.(sendMessage|createCustomMessage)\(/)
  assert.match(component, /DesktopMediaInvitation/);assert.doesNotMatch(component,/contactChoose|uni\.navigateTo/)
  const invitation = await readFile(new URL('../components/DesktopMediaInvitation.vue', import.meta.url), 'utf8')
  assert.match(invitation,/await liveShare\.retry\(\)/);assert.match(invitation,/getSession:getAuthSessionID/);assert.match(invitation,/liveShare\.dispose\(\)/)
})
process.stdout.write(`Desktop live sharing: ${passed} behavioral groups passed (offline only).\n`)
