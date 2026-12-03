import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import { parse, compileScript, compileTemplate } from '@vue/compiler-sfc'
import { computed, nextTick, ref } from 'vue'
const source = await readFile(new URL('../desktop/services/desktopForward.js', import.meta.url), 'utf8')
const api = await import(`data:text/javascript;base64,${Buffer.from(source).toString('base64')}`)
const { createDesktopForward, forwardMessageReason, forwardPreview, forwardError, trapForwardFocus } = api
const original = { clientMsgID: 'source', contentType: 101, status: 2, sendID: 'sender', sessionType: 3, groupID: 'left-source-group', textElem: { content: '历史消息' } }
const deferred = () => { let resolve, reject; const promise = new Promise((a, b) => { resolve = a; reject = b }); return { promise, resolve, reject } }
const drain = async () => { for (let tick = 0; tick < 40; tick++) await Promise.resolve() }
let passed = 0
async function test(name, run) { await run(); passed++; console.log(`PASS ${name}`) }
function harness(overrides = {}) {
  const state = { owner: 'owner', session: 'auth', sdkOwner: 'owner', ready: true, active: true, visible: true, context: 'source-room', message: structuredClone(original) }
  const calls = [], updates = []; let generated = 0
  const sdk = {
    getLoginUserIDSync: () => state.sdkOwner, isIMSessionReady: () => state.ready,
    getFriendList: async () => ({ data: [{ friendInfo: { friendUserID: 'alice', remark: '好友甲' } }, { userID: 'bob', nickname: '好友乙' }] }),
    getJoinedGroupList: async () => ({ data: [{ groupID: 'group', groupName: '接收群' }] }), getBlackList: async () => [],
    checkFriend: async ids => ids.map(userID => ({ userID, result: 1 })),
    getSpecifiedGroupsInfo: async ids => ids.map(groupID => ({ groupID, status: 0 })),
    getOneConversation: async ({ sourceID, sessionType }) => ({ conversationID: `conversation-${sourceID}`, conversationType: sessionType, ...(sessionType === 3 ? { groupID: sourceID } : { userID: sourceID }) }),
    createForwardMessage: async message => ({ ...message, clientMsgID: `new-${++generated}`, sendID: 'owner', status: 1 }),
    IMSDK: {sendMessageNotOss:async({message})=>{calls.push({key:'sendMessageNotOss',args:[{message}]});return {...message,sessionType:undefined,groupID:undefined,status:2}}},
    sendMessage: async ({ message }) => ({ ...message, sessionType: undefined, groupID: undefined, status: 2 }), ...overrides.sdk,
  }
  for (const key of Object.keys(sdk).filter(key => typeof sdk[key]==='function' && !['getLoginUserIDSync', 'isIMSessionReady'].includes(key))) {
    const fn = sdk[key]; sdk[key] = (...args) => { calls.push({ key, args }); return fn(...args) }
  }
  const getMembership = overrides.getMembership || (async groupID => { assert.notEqual(groupID, 'left-source-group'); return true })
  const getMembers = overrides.getMembers || (async ({ groupID }) => [{ userID: 'owner', groupID, roleLevel: 20, muteEndTime: 0 }])
  const service = createDesktopForward({ sdk, getOwner: () => state.owner, getSession: () => state.session, getMessage: () => state.message, getContext: () => state.context, current: () => state.active, isVisible: () => state.visible,
    getMembership: (...args) => { calls.push({ key: 'membership', args }); return getMembership(...args) },
    getMembers: (...args) => { calls.push({ key: 'members', args }); return getMembers(...args) },
    hiddenIDs: overrides.hiddenIDs || (() => []), onChange: value => updates.push(value), now: () => 100000, ...(overrides.getMessages?{getMessages:overrides.getMessages}:{}), mode:overrides.mode||'individual',
  })
  return { state, sdk, service, calls, updates, count: key => calls.filter(call => call.key === key).length }
}

await test('eligibility accepts supported confirmed history and rejects notifications, revoked, pending and failed sources', () => {
  for (const contentType of [101, 102, 103, 104, 105, 106, 107, 108, 109, 110, 114, 115]) assert.equal(forwardMessageReason({ ...original, contentType }, 'owner'), '')
  for (const patch of [{ contentType: 111 }, { contentType: 1501 }, { contentType: 113 }, { sessionType: 4 }, { isRevoked: true }, { status: 1 }, { status: 3 }, { deliveryUnknown: true }, { clientMsgID: '' }, { status: undefined }]) assert.ok(forwardMessageReason({ ...original, ...patch }, 'owner'))
  assert.equal(forwardMessageReason({ ...original, status: undefined, seq: 22 }, 'owner'), '')
  assert.ok(forwardMessageReason({ ...original, status: undefined, seq: 22, sendID: 'owner' }, 'owner'))
  assert.match(forwardPreview({ ...original, contentType: 105, fileElem: { fileName: '说明.pdf' } }), /说明.pdf/)
})
await test('native target roster supports wrappers and excludes blocked/hidden recipients', async () => {
  const run = harness({ sdk: { getBlackList: async () => ({ data: [{ blackInfo: { userID: 'bob' } }] }) }, hiddenIDs: () => ['alice'] })
  assert.deepEqual((await run.service.loadTargets()).map(target => target.key), ['group:group'])
  assert.equal(run.count('createForwardMessage'), 0); assert.equal(run.count('sendMessage'), 0)
})
await test('one raw original message uses createForwardMessage and unchanged single/group send contracts', async () => {
  const run = harness(); await run.service.loadTargets()
  const result = await run.service.send(['friend:alice', 'friend:alice', 'group:group'])
  assert.equal(result.sent, 2); assert.equal(result.total, 2); assert.equal(result.complete, true); assert.equal(result.confirmed.length, 2)
  assert.equal(run.count('createForwardMessage'), 2)
  for (const create of run.calls.filter(call => call.key === 'createForwardMessage')) assert.deepEqual(create.args[0], original)
  const sends = run.calls.filter(call => call.key === 'sendMessage').map(call => call.args[0])
  assert.equal(sends[0].recvID, 'alice'); assert.equal(sends[0].groupID, '')
  assert.equal(sends[1].groupID, 'group'); assert.equal(JSON.parse(sends[1].offlinePushInfo.ex).conversationType, 3)
  assert.equal(run.count('membership'), 2, 'fresh target membership before create and before send')
  assert.deepEqual(run.state.message, original, 'source history is not mutated')
  await run.service.send(['friend:alice']); assert.equal(run.count('sendMessage'), 2)
})
await test('every supported source type is handed to the original SDK unchanged', async () => {
  for (const contentType of [102, 103, 104, 105, 106, 109, 110, 114, 115]) {
    const run = harness(); run.state.message.contentType = contentType
    Object.assign(run.state.message,{pictureElem:{sourcePicture:{url:'https://synthetic.invalid/image'},bigPicture:{url:'https://synthetic.invalid/image'},snapshotPicture:{url:'https://synthetic.invalid/preview'}},soundElem:{sourceUrl:'https://synthetic.invalid/audio'},videoElem:{videoUrl:'https://synthetic.invalid/video',snapshotUrl:'https://synthetic.invalid/preview'},fileElem:{sourceUrl:'https://synthetic.invalid/file'}})
    // Construct after assigning the source type, as the dialog does per message.
    const next = createDesktopForward({ sdk: run.sdk, getOwner: () => 'owner', getMessage: () => run.state.message })
    await next.loadTargets(); assert.equal((await next.send(['friend:alice'])).sent, 1)
    assert.equal(run.calls.find(call => call.key === 'createForwardMessage').args[0].contentType, contentType)
  }
})
await test('SDK identity/ready mismatch prevents even roster reads', async () => {
  for (const change of ['sdkOwner', 'ready']) {
    const run = harness(); run.state[change] = change === 'ready' ? false : 'other'
    await assert.rejects(run.service.loadTargets(), /消息服务正在连接/); assert.equal(run.calls.length, 0)
  }
})
await test('each SDK and membership await stops subsequent targets on account, context, readiness or source changes', async () => {
  for (const stage of ['checkFriend', 'getBlackList', 'getOneConversation', 'createForwardMessage', 'sendMessage', 'getSpecifiedGroupsInfo', 'membership', 'members']) {
    for (const change of ['owner', 'session', 'sdkOwner', 'ready', 'context', 'active', 'visible', 'revoke']) {
      const run = harness(); await run.service.loadTargets()
      const mutate = () => { if (change === 'revoke') run.state.message.contentType = 111; else run.state[change] = ['ready', 'active', 'visible'].includes(change) ? false : 'other' }
      const useGroup = ['getSpecifiedGroupsInfo', 'membership', 'members'].includes(stage)
      if (['membership', 'members'].includes(stage)) {
        // Inject through the actual wrapper by rebuilding after the initial roster.
        const service = createDesktopForward({ sdk: run.sdk, getOwner: () => run.state.owner, getSession: () => run.state.session, getMessage: () => run.state.message, getContext: () => run.state.context, current: () => run.state.active, isVisible: () => run.state.visible,
          getMembership: async () => { if (stage === 'membership') mutate(); return true },
          getMembers: async () => { if (stage === 'members') mutate(); return [{ userID: 'owner', groupID: 'group', roleLevel: 20, muteEndTime: 0 }] },
        })
        await service.loadTargets(); await service.send(['group:group', 'friend:bob']).catch(() => {})
      } else {
        const fn = run.sdk[stage]; run.sdk[stage] = async (...args) => { const value = await fn(...args); mutate(); return value }
        await run.service.send([useGroup ? 'group:group' : 'friend:alice', 'friend:bob']).catch(() => {})
      }
      assert.equal(run.count('sendMessage'), stage === 'sendMessage' ? 1 : 0, `${stage}/${change}`)
    }
  }
})
await test('receiving friend relationship and blacklist are rechecked after forward-message creation', async () => {
  for (const kind of ['removed', 'blocked']) {
    let created = false
    const run = harness({ sdk: {
      checkFriend: async ids => ids.map(userID => ({ userID, result: created && kind === 'removed' ? 0 : 1 })),
      getBlackList: async () => created && kind === 'blocked' ? [{ userID: 'alice' }] : [],
      createForwardMessage: async source => { created = true; return { ...source, clientMsgID: 'new-id', sendID: 'owner' } },
    } })
    await run.service.loadTargets(); const result = await run.service.send(['friend:alice'])
    assert.equal(result.failed, 1); assert.equal(result.unknown, 0); assert.equal(run.count('sendMessage'), 0)
  }
})
await test('receiving group membership, dissolution, mute and missing member evidence fail closed', async () => {
  for (const options of [
    { getMembership: async () => false }, { getMembership: async () => undefined },
    { sdk: { getSpecifiedGroupsInfo: async () => [{ groupID: 'group', status: 2 }] } },
    { sdk: { getSpecifiedGroupsInfo: async () => [{ groupID: 'group', status: 3 }] } },
    { getMembers: async () => [] }, { getMembers: async () => [{ userID: 'owner', groupID: 'group', roleLevel: 20, muteEndTime: 500 }] },
    { getMembers: async () => [{ userID: 'other', groupID: 'group', roleLevel: 100, muteEndTime: 0 }] },
    { getMembers: async () => [{ userID: 'owner', groupID: 'group' }] },
    { getMembers: async () => [{ userID: 'owner', groupID: 'group', roleLevel: null, muteEndTime: null }] },
    { sdk: { getSpecifiedGroupsInfo: async () => [{ groupID: 'group', status: null }] } },
  ]) {
    const run = harness(options); await run.service.loadTargets(); assert.equal((await run.service.send(['group:group'])).failed, 1); assert.equal(run.count('sendMessage'), 0)
  }
  let memberships = 0
  const kicked = harness({ getMembership: async () => ++memberships === 1 }); await kicked.service.loadTargets()
  assert.equal((await kicked.service.send(['group:group'])).failed, 1); assert.equal(kicked.count('createForwardMessage'), 1); assert.equal(kicked.count('sendMessage'), 0)
  const admin = harness({ sdk: { getSpecifiedGroupsInfo: async () => [{ groupID: 'group', status: 3 }] }, getMembers: async () => [{ userID: 'owner', groupID: 'group', roleLevel: 60, muteEndTime: 0 }] })
  await admin.service.loadTargets(); assert.equal((await admin.service.send(['group:group'])).sent, 1)
})
await test('invalid conversation/create result never submits a forward', async () => {
  for (const patch of [
    { getOneConversation: async () => ({}) }, { getOneConversation: async () => ({ conversationID: 'other', userID: 'wrong' }) },
    { createForwardMessage: async () => ({ clientMsgID: 'source' }) }, { createForwardMessage: async () => ({ clientMsgID: 'new-id', sendID: 'other' }) },
    { createForwardMessage: async () => ({ errCode: 1002, data: { clientMsgID: 'new-id' } }) },
  ]) { const run = harness({ sdk: patch }); await run.service.loadTargets(); assert.equal((await run.service.send(['friend:alice'])).failed, 1); assert.equal(run.count('sendMessage'), 0) }
})
await test('empty/error/wrong ACKs never succeed and explicit retries retain the exact generated message', async () => {
  for (const reply of [undefined, null, {}, { errCode: 1002, data: { clientMsgID: 'new-1', status: 2 } }, { clientMsgID: 'wrong' }, { clientMsgID: 'new-1', sendID: 'other' }, { clientMsgID: 'new-1', status: 1 }, { clientMsgID: 'new-1', status: 3 }, { clientMsgID: 'new-1', recvID: 'wrong' }]) {
    let sends = 0
    const run = harness({ sdk: { sendMessage: async ({ message }) => ++sends === 1 ? reply : { ...message, sessionType: 1, groupID: '', status: 2 } } })
    await run.service.loadTargets(); const first = await run.service.send(['friend:alice'])
    assert.equal(first.unknown, 1); assert.equal(first.sent, 0); assert.equal(first.confirmed.length, 0); assert.equal(sends, 1)
    const retry = await run.service.retry(); assert.equal(retry.sent, 1); assert.equal(retry.confirmed.length, 1); assert.equal(run.count('createForwardMessage'), 1)
    const attempts = run.calls.filter(call => call.key === 'sendMessage'); assert.equal(attempts[0].args[0].message, attempts[1].args[0].message)
  }
})
await test('partial results separate confirmed/unknown/blocked targets and retry skips already confirmed', async () => {
  let attempts = 0
  const run = harness({ getMembership: async () => false, sdk: { sendMessage: async ({ recvID, message }) => { attempts++; return recvID === 'bob' && attempts === 2 ? undefined : { ...message, sessionType: 1, groupID: '', status: 2 } } } })
  await run.service.loadTargets(); const first = await run.service.send(['friend:alice', 'friend:bob', 'group:group'])
  assert.equal(first.sent, 1); assert.equal(first.unknown, 1); assert.equal(first.failed, 1); assert.equal(first.confirmed.length, 1)
  const retry = await run.service.retry(); assert.equal(retry.sent, 1); assert.equal(retry.failed, 1); assert.equal(attempts, 3)
})
await test('single-flight and disposal prevent duplicate SDK sends or late success publication', async () => {
  const pending = deferred(), run = harness({ sdk: { sendMessage: async () => pending.promise } })
  await run.service.loadTargets(); const first = run.service.send(['friend:alice', 'friend:bob'])
  await assert.rejects(run.service.send(['friend:alice']), /正在转发/); await drain(); assert.equal(run.count('sendMessage'), 1)
  const count = run.updates.length; run.service.dispose(); pending.resolve({ clientMsgID: 'new-1', status: 2 })
  await assert.rejects(first); assert.equal(run.count('sendMessage'), 1); assert.equal(run.updates.length, count)
})
await test('unknown result remains unknown if retry is later blocked before invoking SDK', async () => {
  let friend = true
  const run = harness({ sdk: { sendMessage: async () => { throw Error('transport lost') }, checkFriend: async ids => ids.map(userID => ({ userID, result: friend ? 1 : 0 })) } })
  await run.service.loadTargets(); assert.equal((await run.service.send(['friend:alice'])).unknown, 1)
  friend = false; assert.equal((await run.service.retry()).unknown, 1); assert.equal(run.count('sendMessage'), 1)
  assert.equal(forwardError(new Error('raw secret server message')), '转发操作未完成，请稍后重试')
})
await test('dialog Tab trap wraps, recovers escaped focus and handles an empty focus set', () => {
  let focused = '', prevented = 0
  const item = name => ({ hidden: false, getAttribute: () => null, getClientRects: () => [{}], focus: () => { focused = name } })
  const first = item('first'), last = item('last'), dialog = { querySelectorAll: () => [first, last], ownerDocument: { activeElement: last }, focus: () => { focused = 'dialog' } }
  const event = { key: 'Tab', shiftKey: false, currentTarget: dialog, preventDefault: () => { prevented++ } }
  trapForwardFocus(event); assert.equal(focused, 'first'); dialog.ownerDocument.activeElement = first; event.shiftKey = true
  trapForwardFocus(event); assert.equal(focused, 'last'); dialog.querySelectorAll = () => []; trapForwardFocus(event); assert.equal(focused, 'dialog'); assert.equal(prevented, 3)
})
const component = await readFile(new URL('../desktop/components/DesktopForwardDialog.vue', import.meta.url), 'utf8')
function dialogHarness(overrides = {}) {
  const run = harness(overrides), hooks = { mounted: [], unmounted: [] }, events = [], listeners = new Map()
  let focusCount = 0
  const opener = { isConnected: true, getClientRects: () => [{}], focus: () => { focusCount++ } }
  const document = { hidden: false, activeElement: opener, addEventListener: (name, fn) => listeners.set(name, fn), removeEventListener: name => listeners.delete(name) }
  const props = { message: run.state.message, messages: [], forwardMode:'individual',contextKey: run.state.context, active: true }
  const script = component.match(/<script setup>([\s\S]*?)<\/script>/)[1].replace(/^import .*$/gm, '')
  const deps = { computed, nextTick, ref, watch: (_source, fn, options) => { if (options?.immediate) void fn() }, onMounted: fn => hooks.mounted.push(fn), onBeforeUnmount: fn => hooks.unmounted.push(fn),
    defineProps: () => props, defineEmits: () => (...args) => events.push(args), document, sdk: run.sdk,
    getAuthSessionID: () => run.state.session, getIMUserID: () => run.state.owner, getHiddenCustomerServiceUserIDs: () => [], getAuthoritativeGroupMembership: async () => true,
    createDesktopForward, forwardError, forwardPreview, trapForwardFocus,
  }
  const ui = new Function(...Object.keys(deps), `${script}\nreturn {state,selected,send,retry,requestClose,visibilityChanged};`)(...Object.values(deps))
  hooks.mounted.forEach(fn => fn())
  return { ...run, ui, props, document, hooks, events, listeners, focused: () => focusCount }
}
await test('real dialog hide/show invalidates immediately before parent props update and never resumes sending or steals focus', async () => {
  const pending = deferred(), run = dialogHarness({ sdk: { getOneConversation: () => pending.promise } })
  await drain(); run.ui.selected.value = ['friend:alice', 'friend:bob']; const task = run.ui.send(); await drain()
  assert.equal(run.count('getOneConversation'), 1)
  run.document.hidden = true; run.listeners.get('visibilitychange')()
  assert.equal(run.props.active, true, 'parent update deliberately delayed')
  run.document.hidden = false; run.listeners.get('visibilitychange')()
  pending.resolve({ conversationID: 'target', userID: 'alice', conversationType: 1 }); await task
  assert.equal(run.count('createForwardMessage'), 0); assert.equal(run.count('sendMessage'), 0)
  assert.deepEqual(run.events.map(event => event[0]), ['close'])
  run.hooks.unmounted.forEach(fn => fn()); assert.equal(run.focused(), 0); assert.equal(run.listeners.size, 0)
})
await test('source revocation during real dialog send releases busy state so the invalidated dialog can close', async () => {
  const pending = deferred(), run = dialogHarness({ sdk: { createForwardMessage: () => pending.promise } })
  await drain(); run.ui.selected.value = ['friend:alice']; const task = run.ui.send(); await drain()
  assert.equal(run.ui.state.value.busy, true); run.state.message.contentType = 111
  pending.resolve({ clientMsgID: 'new-id', sendID: 'owner' }); await task
  assert.equal(run.ui.state.value.busy, false); assert.equal(run.count('sendMessage'), 0)
  run.ui.requestClose(); assert.equal(run.events.at(-1)[0], 'close')
})
await test('focus restoration is suppressed after owner/context/deactivation changes or a hidden tab', async () => {
  for (const change of ['owner', 'context', 'active', 'hidden']) {
    const run = dialogHarness(); await drain()
    if (change === 'owner') run.state.owner = 'other'
    if (change === 'context') run.props.contextKey = 'other'
    if (change === 'active') run.props.active = false
    if (change === 'hidden') run.document.hidden = true
    run.hooks.unmounted.forEach(fn => fn()); assert.equal(run.focused(), 0)
  }
})
await test('native dialog compiles with search, scoped context, close confirmation and explicit retry', () => {
  const { descriptor, errors } = parse(component); assert.deepEqual(errors, [])
  const script = compileScript(descriptor, { id: 'desktop-forward' })
  const output = compileTemplate({ source: descriptor.template.content, filename: 'DesktopForwardDialog.vue', id: 'desktop-forward', compilerOptions: { bindingMetadata: script.bindings } })
  assert.deepEqual(output.errors, [])
  assert.match(component, /getMembership: getAuthoritativeGroupMembership/); assert.match(component, /getSpecifiedGroupMembersInfo/)
  assert.match(component, /emit\('sent', result\)/); assert.match(component, /emit\('close'\)/)
  assert.doesNotMatch(component, /contactChoose|navigateTo|<iframe|readOnlyReason/)
  assert.match(component, /finally \{ if \(valid\(epoch\)\) state.value = activeService.snapshot\(\)/)
})
await test('multiple selection forwards every source individually without replaying confirmed messages',async()=>{
  const messages=[structuredClone(original),{...structuredClone(original),clientMsgID:'second'}];let attempts=0
  const h=harness({getMessages:()=>messages,sdk:{sendMessage:async({message})=>{if(++attempts===2)return undefined;return {...message,status:2,sessionType:undefined,groupID:undefined}}}})
  await h.service.loadTargets();const first=await h.service.send(['friend:alice']);assert.equal(first.sent,1);assert.equal(first.unknown,1);assert.equal(h.count('createForwardMessage'),2)
  const retry=await h.service.retry();assert.equal(retry.sent,1);assert.equal(h.count('createForwardMessage'),2);assert.equal(attempts,3)
  const calls=h.calls.filter(c=>c.key==='sendMessage');assert.equal(calls[1].args[0].message,calls[2].args[0].message)
})
await test('merged selection uses existing createMergerMessage contract once and retries the exact same 107 message',async()=>{
  const messages=[structuredClone(original),{...structuredClone(original),clientMsgID:'second',contentType:105,fileElem:{fileName:'合成.pdf'}}];const creations=[];let attempts=0
  const h=harness({getMessages:()=>messages,mode:'merge',sdk:{IMSDK:{createMergerMessage:async p=>{creations.push(p);return {clientMsgID:'merged',contentType:107,sendID:'owner',status:1,mergeElem:{title:p.title,multiMessage:p.messageList}}}},sendMessage:async({message})=>{if(++attempts===1)return undefined;return {...message,status:2}}}})
  await h.service.loadTargets();assert.equal((await h.service.send(['friend:alice'])).unknown,1);assert.equal(creations.length,1);assert.deepEqual(creations[0].messageList,messages);assert.equal(creations[0].title,'聊天记录');assert.equal(creations[0].summaryList.length,2);assert.equal(h.count('createForwardMessage'),0)
  assert.equal((await h.service.retry()).sent,1);assert.equal(creations.length,1);assert.equal(h.calls.filter(c=>c.key==='sendMessage').length,2)
})
await test('revoking any selected source while preparing merged content stops all sends',async()=>{
  const messages=[structuredClone(original),{...structuredClone(original),clientMsgID:'second'}],pending=deferred()
  const h=harness({getMessages:()=>messages,mode:'merge',sdk:{IMSDK:{createMergerMessage:()=>pending.promise}}});await h.service.loadTargets();const sending=h.service.send(['friend:alice']);await drain();messages[1].contentType=111;pending.resolve({clientMsgID:'merged',sendID:'owner',contentType:107});await assert.rejects(sending);assert.equal(h.count('sendMessage'),0)
})
await test('remote attachments use NotOss without upload, and unknown replies retry the original forwarding ID',async()=>{
  const sends=[];let attempts=0
  const h=harness({sdk:{IMSDK:{sendMessageNotOss:async p=>{sends.push(p);if(++attempts===1)throw Error('timeout');return {...p.message,status:2,sessionType:1,groupID:'',recvID:p.recvID}}}}})
  Object.assign(h.state.message,{contentType:105,fileElem:{sourceUrl:'https://synthetic.invalid/file'}})
  const s=createDesktopForward({sdk:h.sdk,getOwner:()=>h.state.owner,getMessage:()=>h.state.message});await s.loadTargets();assert.equal((await s.send(['friend:alice'])).unknown,1);assert.equal((await s.retry()).sent,1)
  assert.equal(h.count('sendMessage'),0);assert.equal(h.count('createForwardMessage'),1);assert.equal(sends[0].message.clientMsgID,sends[1].message.clientMsgID)
})
await test('missing, blob, credentialed and unsafe attachment URLs cannot invoke either send path',async()=>{
  for(const sourceUrl of ['', 'blob:local-only','javascript:alert(1)','https://user:pass@synthetic.invalid/file']){
    const h=harness();Object.assign(h.state.message,{contentType:105,fileElem:{sourceUrl}});const s=createDesktopForward({sdk:h.sdk,getOwner:()=>h.state.owner,getMessage:()=>h.state.message});await s.loadTargets();const result=await s.send(['friend:alice']);assert.equal(result.failed,1);assert.equal(h.count('sendMessage'),0);assert.equal(h.count('sendMessageNotOss'),0)
  }
})
console.log(`Desktop forward: ${passed} groups passed (offline only; no login or message delivery).`)
