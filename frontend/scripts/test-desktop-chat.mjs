import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

const sourceURL = new URL('../desktop/services/desktopChat.js', import.meta.url)
const source = readFileSync(sourceURL, 'utf8').replace(/from '(\.\.\/[^']+)'/g, (_, path) => `from '${new URL(path, sourceURL).href}'`)
const { createDesktopChatSession, messageBelongsTo, shouldSendOnEnter, safeMediaURL, normalizeDesktopMessage } = await import(`data:text/javascript;base64,${Buffer.from(source).toString('base64')}`)
const deferred = () => { let resolve, reject; const promise = new Promise((yes, no) => { resolve = yes; reject = no }); return { promise, resolve, reject } }
const tick = () => new Promise((resolve) => setImmediate(resolve))
const conversation = (id = 'alice', type = 1) => ({ conversationID: `conversation-${id}`, conversationType: type, userID: type === 1 ? id : '', groupID: type === 3 ? id : '', showName: id })
const message = (id, extra = {}) => ({ clientMsgID: id, contentType: 101, sendID: 'alice', recvID: 'me', sessionType: 1, sendTime: 100, textElem: { content: id }, status: 2, ...extra })
let pass = 0
async function test(name, run) { await run(); pass += 1; console.log(`PASS ${name}`) }
function harness(overrides = {}) {
  let account = 'me'
  let next = 0
  let state
  const calls = []
  const adapter = {
    getUserID: () => account,
    getSDKUserID: () => account,
    isSessionReady: () => true,
    getHistory: async () => ({ data: { messageList: [], isEnd: true } }),
    createText: async (text) => message(`outgoing-${++next}`, { sendID: 'me', recvID: 'alice', textElem: { content: text }, status: 1 }),
    createQuote: async (text, quote) => message(`quote-${++next}`, { sendID: 'me', contentType: 114, quoteElem: { text, quoteMessage: quote } }),
    send: async (params) => { calls.push(params); return { data: { ...params.message, status: 2 } } },
    checkSendAccess: async () => '',
    onChange: (next) => { state = next },
    ...overrides,
  }
  const session = createDesktopChatSession(adapter)
  return { session, adapter, calls, get state() { return state || session.snapshot() }, account: (next) => { account = next } }
}

await test('conversation switching ignores late history and keeps each draft scoped', async () => {
  const pending = deferred()
  const h = harness({ getHistory: (params) => params.conversationID === 'conversation-alice' ? pending.promise : Promise.resolve({ data: { messageList: [message('bob-msg', { sendID: 'bob' })], isEnd: true } }) })
  const first = h.session.select(conversation())
  h.session.setDraft('Alice 草稿')
  await h.session.select(conversation('bob'))
  h.session.setDraft('Bob 草稿')
  pending.resolve({ data: { messageList: [message('alice-msg')], isEnd: true } })
  await first
  assert.equal(h.state.conversation.userID, 'bob')
  assert.deepEqual(h.state.messages.map((item) => item.clientMsgID), ['bob-msg'])
  assert.equal(h.state.draft, 'Bob 草稿')
  await h.session.select(conversation())
  assert.equal(h.state.draft, 'Alice 草稿')
  assert.equal(h.state.messages[0].clientMsgID, 'alice-msg')
})

await test('older history deduplicates and passes cursor without removing live messages', async () => {
  const histories = []
  const forty = Array.from({ length: 40 }, (_, index) => message(`m${index}`, { sendTime: index + 100 }))
  const h = harness({ getHistory: async (params) => { histories.push(params); return histories.length === 1 ? { data: JSON.stringify({ messageList: forty, isEnd: false, lastMinSeq: 45 }) } : { data: { messageList: [message('older', { sendTime: 1 }), forty[0]], isEnd: true } } } })
  await h.session.select(conversation())
  h.session.receive([message('realtime', { sendTime: 150 })])
  await h.session.load(true)
  assert.equal(histories[1].startClientMsgID, 'm0')
  assert.equal(histories[1].lastMinSeq, 45)
  assert.equal(h.state.messages.length, 42)
  assert.equal(h.state.messages[0].clientMsgID, 'older')
  assert.equal(h.state.messages.at(-1).clientMsgID, 'realtime')
  assert.equal(h.state.hasMore, false)
})

await test('account switch drops late history, drafts and send effects', async () => {
  const pending = deferred()
  const h = harness({ getHistory: () => pending.promise })
  const loading = h.session.select(conversation())
  h.session.setDraft('私密草稿')
  h.account('other-user')
  h.session.syncAccount()
  pending.resolve({ data: { messageList: [message('secret')], isEnd: true } })
  await loading
  assert.equal(h.state.conversation, null)
  assert.deepEqual(h.state.messages, [])
  assert.deepEqual(h.state.drafts, {})
})

await test('single-flight text send clears only submitted draft and preserves next typed text', async () => {
  const pending = deferred()
  const h = harness({ send: (params) => { h.calls.push(params); return pending.promise } })
  await h.session.select(conversation())
  h.session.setDraft('第一条')
  const first = h.session.sendText()
  const duplicate = h.session.sendText()
  await tick()
  assert.equal(h.calls.length, 1)
  assert.equal(await duplicate, false)
  assert.equal(h.state.draft, '')
  h.session.setDraft('下一条')
  pending.resolve({ data: { ...h.calls[0].message, status: 2 } })
  assert.equal(await first, true)
  assert.equal(h.state.draft, '下一条')
  assert.equal(h.state.messages.length, 1)
  assert.equal(h.state.messages[0].status, 2)
})

await test('switch during asynchronous create never sends to former or new conversation', async () => {
  const pending = deferred()
  const h = harness({ createText: () => pending.promise })
  await h.session.select(conversation())
  h.session.setDraft('不应发出')
  const sending = h.session.sendText()
  await tick()
  await h.session.select(conversation('bob'))
  pending.resolve(message('prepared', { sendID: 'me' }))
  assert.equal(await sending, false)
  assert.equal(h.calls.length, 0)
  await h.session.select(conversation())
  assert.equal(h.state.draft, '不应发出')
})

await test('in-flight submitted send completes in original thread without touching new composer', async () => {
  const pending = deferred()
  const h = harness({ send: (params) => { h.calls.push(params); return pending.promise } })
  await h.session.select(conversation())
  h.session.setDraft('发送给 Alice')
  const sending = h.session.sendText()
  await tick()
  await h.session.select(conversation('bob'))
  h.session.setDraft('给 Bob 的草稿')
  pending.resolve({ data: { ...h.calls[0].message, status: 2 } })
  await sending
  assert.equal(h.state.messages.length, 0)
  assert.equal(h.state.draft, '给 Bob 的草稿')
  await h.session.select(conversation())
  assert.equal(h.state.messages[0].status, 2)
})

await test('account logout while SDK send pending cannot publish completion or expose message', async () => {
  const pending = deferred()
  let sent = 0
  const h = harness({ send: () => pending.promise, onSent: () => { sent += 1 } })
  await h.session.select(conversation())
  h.session.setDraft('secret')
  const sending = h.session.sendText()
  await tick()
  h.account('')
  h.session.syncAccount()
  pending.resolve({ data: message('outgoing-1') })
  assert.equal(await sending, false)
  assert.equal(sent, 0)
  assert.equal(h.state.messages.length, 0)
})

await test('left/dissolved/unavailable group is fail-closed before creating a message', async () => {
  for (const gate of ['无法在已退出群聊中发送消息', '群聊已解散，无法发送消息', '暂时无法确认群聊状态，请重试']) {
    let creates = 0
    const h = harness({ checkSendAccess: async () => gate, createText: async () => { creates += 1; return message('wrong') } })
    await h.session.select(conversation('group', 3))
    h.session.setDraft('消息')
    assert.equal(await h.session.sendText(), false)
    assert.equal(creates, 0)
    assert.equal(h.calls.length, 0)
    assert.equal(h.state.error, gate)
  }
})

await test('group removal during attachment preparation is checked again before send', async () => {
  let access = ''
  const pending = deferred()
  const h = harness({ checkSendAccess: async () => access })
  await h.session.select(conversation('group', 3))
  const sending = h.session.sendPrepared(() => pending.promise)
  await tick()
  access = '无法在已退出群聊中发送消息'
  pending.resolve(message('file', { sendID: 'me', contentType: 105, sessionType: 3, groupID: 'group', fileElem: { fileName: 'report.txt' } }))
  assert.equal(await sending, false)
  assert.equal(h.calls.length, 0)
  assert.equal(h.state.messages.length, 0)
})

await test('timeout never auto-replays, explicit retry preserves same message ID', async () => {
  let attempt = 0
  const h = harness({ send: async (params) => { h.calls.push(params); if (++attempt === 1) throw new Error('network timeout'); return { data: params.message } } })
  await h.session.select(conversation())
  h.session.setDraft('需要确认的消息')
  assert.equal(await h.session.sendText(), false)
  assert.equal(h.calls.length, 1)
  assert.equal(h.state.messages[0].deliveryUnknown, true)
  assert.equal(h.state.messages[0].status, 3)
  assert.equal(await h.session.retryMessage('outgoing-1'), true)
  assert.equal(h.calls.length, 2)
  assert.equal(h.calls[0].message.clientMsgID, h.calls[1].message.clientMsgID)
  assert.equal(h.state.messages.length, 1)
  assert.equal(h.state.messages[0].status, 2)
})

await test('receive echo is stronger delivery evidence than later send timeout', async () => {
  const pending = deferred()
  const h = harness({ send: (params) => { h.calls.push(params); return pending.promise } })
  await h.session.select(conversation())
  h.session.setDraft('echo')
  const sending = h.session.sendText()
  await tick()
  h.session.receive([{ ...h.calls[0].message, status: 2 }])
  pending.reject(new Error('network timeout'))
  assert.equal(await sending, true)
  assert.equal(h.state.messages[0].status, 2)
  assert.equal(await h.session.retryMessage('outgoing-1'), false)
})

await test('history confirmation reconciles a previously uncertain send without retry', async () => {
  let calls = 0
  const h = harness({ getHistory: async () => ({ data: { messageList: calls++ ? [message('outgoing-1', { sendID: 'me' })] : [], isEnd: true } }), send: async () => { throw new Error('timeout') } })
  await h.session.select(conversation())
  h.session.setDraft('hello')
  await h.session.sendText()
  assert.equal(h.state.messages[0].status, 3)
  await h.session.load(false)
  assert.equal(h.state.messages[0].status, 2)
  assert.equal(await h.session.retryMessage('outgoing-1'), false)
})

await test('SDK error envelope is not treated as successful history/send', async () => {
  const h = harness({ getHistory: async () => ({ errCode: 1002, errMsg: 'NoPermissionError' }) })
  await h.session.select(conversation())
  assert.equal(h.state.status, 'error')
  assert.equal(/NoPermission|1002/.test(h.state.error), false)
  const sender = harness({ send: async () => ({ errCode: 1002, errMsg: 'NoPermissionError' }) })
  await sender.session.select(conversation())
  sender.session.setDraft('test')
  assert.equal(await sender.session.sendText(), false)
  assert.equal(sender.state.messages[0].status, 3)
  assert.equal(sender.state.messages[0].deliveryUnknown, false)
})

await test('missing recipients and notification sessions cannot send', async () => {
  const h = harness()
  await h.session.select({ ...conversation(), userID: '' })
  h.session.setDraft('不得误投递')
  assert.equal(await h.session.sendText(), false)
  assert.equal(h.state.error, '会话信息不完整，请重新打开聊天')
  assert.equal(h.calls.length, 0)
  await h.session.select(conversation('notifications', 4))
  h.session.setDraft('不得发送')
  assert.equal(await h.session.sendText(), false)
  assert.equal(h.calls.length, 0)
})

await test('empty send acknowledgement is uncertain, never invents delivery', async () => {
  const h = harness({ send: async () => ({ data: {} }) })
  await h.session.select(conversation())
  h.session.setDraft('未确认')
  assert.equal(await h.session.sendText(), false)
  assert.equal(h.state.messages[0].status, 3)
  assert.equal(h.state.messages[0].deliveryUnknown, true)
})

await test('quoted text uses original quote creator and file payload remains intact', async () => {
  const h = harness()
  await h.session.select(conversation())
  h.session.setQuote(message('quoted'))
  h.session.setDraft('回复')
  assert.equal(await h.session.sendText(), true)
  assert.equal(h.calls[0].message.quoteElem.quoteMessage.clientMsgID, 'quoted')
  const file = { bytes: new Uint8Array([1, 2, 3]) }
  await h.session.sendPrepared(async () => message('file', { sendID: 'me', contentType: 105, file, fileElem: { fileName: '测试.txt' } }))
  assert.equal(h.calls[1].message.file, file)
  assert.equal(h.state.quote, null)
})

await test('destroyed component cannot receive late responses or emit mutations', async () => {
  const pending = deferred()
  let changes = 0
  const h = harness({ getHistory: () => pending.promise, onChange: () => { changes += 1 } })
  const loading = h.session.select(conversation())
  h.session.destroy()
  const before = changes
  pending.resolve({ data: { messageList: [message('late')], isEnd: true } })
  await loading
  h.session.receive([message('late')])
  assert.equal(changes, before)
  assert.equal(h.session.snapshot().messages.length, 0)
})

await test('IME, shifted Enter, protocol safety and account-aware message matching', async () => {
  assert.equal(shouldSendOnEnter({ key: 'Enter', isComposing: true }), false)
  assert.equal(shouldSendOnEnter({ key: 'Enter', keyCode: 229 }), false)
  assert.equal(shouldSendOnEnter({ key: 'Enter', shiftKey: true }), false)
  assert.equal(shouldSendOnEnter({ key: 'Enter' }, true), false)
  assert.equal(shouldSendOnEnter({ key: 'Enter' }), true)
  assert.equal(safeMediaURL('javascript:alert(1)'), '')
  assert.equal(safeMediaURL('data:text/html,hello'), '')
  assert.equal(safeMediaURL('https://user:password@example.test/file'), '')
  assert.equal(safeMediaURL('https://example.test/file'), 'https://example.test/file')
  assert.equal(messageBelongsTo(message('ok'), conversation(), 'me'), true)
  assert.equal(messageBelongsTo(message('wrong', { recvID: 'another-account' }), conversation(), 'me'), false)
  assert.equal(messageBelongsTo(message('group', { sessionType: 3, groupID: 'g1' }), conversation('g1', 3), 'me'), true)
  assert.equal(normalizeDesktopMessage({ clientMsgID: 'partial' }).contentType, undefined)
})

await test('confirmed attachment history replaces empty local resource URLs after uncertain delivery', async () => {
  let reads = 0
  const file = message('upload', { contentType: 105, sendID: 'me', fileElem: { fileName: 'report.pdf', sourceUrl: '' } })
  const h = harness({
    getHistory: async () => ({ data: { messageList: reads++ ? [{ ...file, status: 2, fileElem: { fileName: 'report.pdf', sourceUrl: 'https://files.example.test/report.pdf' } }] : [], isEnd: true } }),
    send: async () => { throw new Error('network timeout') },
  })
  await h.session.select(conversation())
  await h.session.sendPrepared(async () => file)
  assert.equal(h.state.messages[0].status, 3)
  await h.session.load(false)
  assert.equal(h.state.messages[0].status, 2)
  assert.equal(h.state.messages[0].fileElem.sourceUrl, 'https://files.example.test/report.pdf')
  assert.equal(await h.session.retryMessage('upload'), false)
})

await test('authoritative history can revoke cached text, while later realtime revocation survives stale history', async () => {
  let reads = 0
  const pending = deferred()
  const h = harness({ getHistory: async () => ++reads === 1 ? { data: { messageList: [message('cached')], isEnd: true } }
    : reads === 2 ? { data: { messageList: [message('cached', { contentType: 111 })], isEnd: true } } : pending.promise })
  await h.session.select(conversation())
  await h.session.load(false)
  assert.equal(h.state.messages[0].contentType, 111)
  const request = h.session.load(false)
  h.session.patchMessages((item) => item.clientMsgID === 'cached', { contentType: 111, revokerNickname: '管理员' })
  pending.resolve({ data: { messageList: [message('cached')], isEnd: true } })
  await request
  assert.equal(h.state.messages[0].contentType, 111)
  assert.equal(h.state.messages[0].revokerNickname, '管理员')
})

await test('per-field event generations preserve later receipts but still merge server attachment metadata', async () => {
  let reads = 0
  const pending = deferred()
  const attachment = message('file', { contentType: 105, fileElem: { sourceUrl: '' } })
  const h = harness({ getHistory: async () => reads++ ? pending.promise : { data: { messageList: [attachment], isEnd: true } } })
  await h.session.select(conversation())
  const loading = h.session.load(false)
  h.session.patchMessages((item) => item.clientMsgID === 'file', { isRead: true })
  pending.resolve({ data: { messageList: [{ ...attachment, isRead: false, fileElem: { sourceUrl: 'https://files.example.test/confirmed' } }], isEnd: true } })
  await loading
  assert.equal(h.state.messages[0].isRead, true)
  assert.equal(h.state.messages[0].fileElem.sourceUrl, 'https://files.example.test/confirmed')
})

await test('later realtime resource update wins over earlier in-flight history snapshot', async () => {
  let reads = 0
  const pending = deferred()
  const attachment = message('file', { contentType: 105, fileElem: { sourceUrl: 'https://files.example.test/old' } })
  const h = harness({ getHistory: async () => reads++ ? pending.promise : { data: { messageList: [attachment], isEnd: true } } })
  await h.session.select(conversation())
  const loading = h.session.load(false)
  h.session.receive([{ ...attachment, fileElem: { sourceUrl: 'https://files.example.test/new' } }])
  pending.resolve({ data: { messageList: [attachment], isEnd: true } })
  await loading
  assert.equal(h.state.messages[0].fileElem.sourceUrl, 'https://files.example.test/new')
})

await test('hide and reshow during message preparation cancels unsent operation and retains draft', async () => {
  const pending = deferred()
  const h = harness({ createText: () => pending.promise })
  await h.session.select(conversation())
  h.session.setDraft('保留草稿')
  const sending = h.session.sendText()
  await tick()
  h.session.setActive(false)
  h.session.setActive(true)
  pending.resolve(message('prepared', { sendID: 'me' }))
  assert.equal(await sending, false)
  assert.equal(h.calls.length, 0)
  assert.equal(h.state.draft, '保留草稿')
  assert.equal(h.state.sending, false)
})

await test('hiding after SDK submission retains its result without replaying the send', async () => {
  const pending = deferred()
  const h = harness({ send: (params) => { h.calls.push(params); return pending.promise } })
  await h.session.select(conversation())
  h.session.setDraft('已经提交')
  const sending = h.session.sendText()
  await tick()
  h.session.setActive(false)
  pending.resolve({ data: { ...h.calls[0].message, status: 2 } })
  assert.equal(await sending, true)
  assert.equal(h.calls.length, 1)
  assert.equal(h.state.messages[0].status, 2)
  h.session.setDraft('隐藏时不可发送')
  assert.equal(await h.session.sendText(), false)
  assert.equal(h.calls.length, 1)
})

await test('SDK/business identity mismatch blocks history, create and send without clearing account drafts', async () => {
  let sdkUser = 'me'; let reads = 0; let creates = 0
  const h = harness({ getSDKUserID: () => sdkUser, getHistory: async () => { reads += 1; return { data: { messageList: [], isEnd: true } } }, createText: async () => { creates += 1; return message('wrong', { sendID: 'previous-account' }) } })
  await h.session.select(conversation())
  h.session.setDraft('账号草稿')
  sdkUser = 'previous-account'
  assert.equal(await h.session.load(false), false)
  assert.equal(await h.session.sendText(), false)
  assert.equal(reads, 1)
  assert.equal(creates, 0)
  assert.equal(h.calls.length, 0)
  assert.equal(h.state.draft, '账号草稿')
  assert.equal(h.state.error, '消息服务正在连接，请稍后重试')
  sdkUser = 'me'
  await h.session.load(false)
  assert.equal(h.state.draft, '账号草稿')
})

await test('SDK reconnect gate preserves draft and blocks a prepared file before submission', async () => {
  let ready = true
  const pending = deferred()
  const h = harness({ isSessionReady: () => ready })
  await h.session.select(conversation())
  h.session.setDraft('重连时的草稿')
  const sending = h.session.sendPrepared(() => pending.promise)
  await tick()
  ready = false
  pending.resolve(message('file', { sendID: 'me', contentType: 105 }))
  assert.equal(await sending, false)
  assert.equal(h.calls.length, 0)
  assert.equal(h.state.draft, '重连时的草稿')
  assert.equal(h.state.sending, false)
  ready = true
  assert.equal(await h.session.sendText(), true)
})

await test('message factory from wrong SDK account is rejected before write', async () => {
  const h = harness({ createText: async () => message('wrong', { sendID: 'previous-account' }) })
  await h.session.select(conversation())
  h.session.setDraft('不能以旧账号发送')
  assert.equal(await h.session.sendText(), false)
  assert.equal(h.calls.length, 0)
  assert.equal(h.state.draft, '不能以旧账号发送')
})

await test('acknowledgement for another message is not accepted as delivery', async () => {
  const h = harness({ send: async () => ({ data: message('another-client-message', { sendID: 'me' }) }) })
  await h.session.select(conversation())
  h.session.setDraft('需要正确回执')
  assert.equal(await h.session.sendText(), false)
  assert.equal(h.state.messages[0].status, 3)
  assert.equal(h.state.messages[0].deliveryUnknown, true)
})

await test('a delayed success acknowledgement cannot resurrect a realtime-revoked message', async () => {
  const pending = deferred()
  let announced
  const h = harness({ send: (params) => { h.calls.push(params); return pending.promise }, onSent: (_, message) => { announced = message } })
  await h.session.select(conversation())
  h.session.setDraft('撤回竞态')
  const sending = h.session.sendText()
  await tick()
  h.session.patchMessages((item) => item.clientMsgID === 'outgoing-1', { contentType: 111 })
  pending.resolve({ data: { ...h.calls[0].message, status: 2 } })
  assert.equal(await sending, true)
  assert.equal(h.state.messages[0].contentType, 111)
  assert.equal(announced.contentType, 111)
})

// Execute the real component setup without DOM/network. Service tests above
// cover payloads; these checks cover UI lifetime around the actual callbacks.
const responseHelpers = await import(new URL('../utils/imResponse.js', import.meta.url).href)
const errorHelpers = await import(new URL('../utils/imError.js', import.meta.url).href)
const groupHelpers = await import(new URL('../utils/groupAccess.js', import.meta.url).href)
const mentionHelpers = await import(new URL('../desktop/services/desktopMentions.js', import.meta.url).href)
const forwardHelpers = await import(new URL('../desktop/services/desktopForward.js', import.meta.url).href)
const inboxHelpers = await import(new URL('../desktop/services/desktopInbox.js', import.meta.url).href)
const cameraHelpers = await import(new URL('../desktop/services/desktopCamera.js', import.meta.url).href)
const stickerHelpers = await import(new URL('../config/stickers.js', import.meta.url).href)
const presentationHelpers = await import(new URL('../desktop/services/desktopMessagePresentation.js', import.meta.url).href)
function componentHarness(overrides = {}) {
  const componentSource = readFileSync(new URL('../desktop/components/DesktopMessages.vue', import.meta.url), 'utf8')
    .match(/<script setup>([\s\S]*?)<\/script>/)[1].replace(/^import .*$/gm, '')
  const props = { active: true }
  const doc = { hidden: false, addEventListener() {}, removeEventListener() {} }
  const markedRead = []; const sends = []; let sdkUser = 'me'; let ready = true
  const store = {
    conversationList: [], currentConversation: null, conversationLoadStatus: 'ready',
    setCurrentConversation(value) { this.currentConversation = value },
    setChatViewActive(value) { this.chatViewActive = value },
    markConversationReadLocally(id) { markedRead.push(id) }, updateConversations() {},
    getConversationList: async () => [], groupAccessState: () => 'member',
    getCurrentGroup: async () => {}, getCurrentMemberInGroup: async () => 'member',
  }
  const deps = {
    ref: (value) => ({ value }), shallowRef: (value) => ({ value }), computed: (read) => ({ get value() { return read() } }),
    watch() {}, nextTick: async () => {}, onMounted() {}, onBeforeUnmount() {}, defineExpose() {},
    defineProps: () => props, defineEmits: () => () => {},
    useConversationStore: () => store, useUserStore: () => ({ selfInfo: { userID: 'me' }, isSyncing: false }), useCallStore: () => ({ startOutgoing: async () => {} }),
    useContactStore: () => ({ friendList: [{ friendUserID: 'alice' }], blackList: [] }),
    accessErrorMessage: () => '', localCallAccessDenied: () => '',
    IMSDK: { getAdvancedHistoryMessageList: async () => ({ data: { messageList: [], isEnd: true } }), createFileMessageByFile:async p=>message('restored-sdk-cache',{sendID:'me',contentType:105,fileElem:{...p,file:undefined}}),on() {}, off() {} }, IMEvents: {},
    getLoginUserIDSync: () => sdkUser, isIMSessionReady: () => ready, getIMUserID: () => 'me', isLoggedIn: () => true,
    getConversationHistoryClearBoundary: () => 0,
    getAuthSessionID: () => 'fixture-session', getAuthoritativeGroupMembership: async () => true, desktopIM: {}, ...mentionHelpers, ...forwardHelpers, ...inboxHelpers, ...cameraHelpers, ...stickerHelpers,
    createTextMessage: async (text) => message('component-outgoing', { sendID: 'me', recvID: 'alice', textElem: { content: text }, status: 1 }),
    createQuoteMessage: async () => {}, createImageMessage: async () => {}, createFileMessage: async () => {},
    sendMessage: async (params) => { sends.push(params); return { ...params.message, status: 2 } },
    markConversationMessageAsRead: async () => ({}), sdkRevokeMessage: async () => ({}),
    ...responseHelpers, ...errorHelpers, ...groupHelpers, ...presentationHelpers,
    formatConversationTime: () => '', formatMessageTime: () => '', parseMessageByType: () => '',
    isLiveInviteMessage: () => false, isMeetingInviteMessage: () => false, getCustomMessageData: () => ({}), isOfficialCustomerService: () => false,
    createDesktopChatSession, messageID: (value) => String(value?.clientMsgID || value?.serverMsgID || ''), safeMediaURL, shouldSendOnEnter,
    document: doc, navigator: {}, uni: { showModal: async () => ({ confirm: true }) },
    ...overrides,
  }
  const page = new Function(...Object.keys(deps), `${componentSource}\nreturn { session, state, selectConversation, submitMessage, markRead, syncVisibility, composerInput, sdkReady, retryMessage, revokeMessage, startCall, stageFile, releaseConfirmedAttachment, stageVoice, toggleVoice, showVoice, pendingFile, pendingFiles, pickMention, removeMention, selectedMentions, mentionDrafts, forwardID, forwarded, openForward, insertEmoji, setComposerDraft, stageVideo, sendSticker, clearOwnedDrafts, conversationChanged, attachmentSources }`)(...Object.values(deps))
  return { ...page, props, document: doc, markedRead, sends, store, setSDKUser: (value) => { sdkUser = value }, setReady: (value) => { ready = value } }
}

await test('real component does not clear unread locally after a read response arrives while hidden', async () => {
  const pending = deferred(); let reads = 0
  const page = componentHarness({ markConversationMessageAsRead: () => { reads += 1; return pending.promise } })
  await page.selectConversation(conversation())
  page.session.receive([message('visible-message')])
  const marking = page.markRead()
  assert.equal(reads, 1)
  page.props.active = false; page.syncVisibility()
  pending.resolve({})
  await marking
  assert.deepEqual(page.markedRead, [])
  await page.markRead()
  assert.equal(reads, 1)
  assert.equal(page.store.chatViewActive, false)
})

await test('real component does not focus hidden composer after a committed send resolves', async () => {
  const pending = deferred(); let params; let focused = 0
  const page = componentHarness({ sendMessage: (value) => { params = value; return pending.promise } })
  await page.selectConversation(conversation())
  page.composerInput.value = { focus: () => { focused += 1 } }
  page.session.setDraft('后台完成')
  const sending = page.submitMessage()
  await tick()
  assert.ok(params)
  page.props.active = false; page.syncVisibility()
  pending.resolve({ ...params.message, status: 2 })
  await sending
  assert.equal(focused, 0)
  assert.equal(page.state.value.messages[0].status, 2)
})

await test('real component refuses read receipts and new sends when SDK identity differs', async () => {
  let reads = 0
  const page = componentHarness({ markConversationMessageAsRead: async () => { reads += 1 } })
  await page.selectConversation(conversation())
  page.session.receive([message('history')])
  page.session.setDraft('保留账号草稿')
  page.setSDKUser('previous-account'); page.syncVisibility()
  await page.markRead(); await page.submitMessage()
  assert.equal(page.sdkReady.value, false)
  assert.equal(reads, 0)
  assert.equal(page.sends.length, 0)
  assert.equal(page.state.value.draft, '保留账号草稿')
  assert.equal(page.store.chatViewActive, false)
})

await test('real component treats SDK read-error envelopes as failure, not local unread clearance', async () => {
  const page = componentHarness({ markConversationMessageAsRead: async () => ({ errCode: 1002, errMsg: 'NoPermissionError' }) })
  await page.selectConversation(conversation())
  page.session.receive([message('history')])
  await page.markRead()
  assert.deepEqual(page.markedRead, [])
})

await test('successful attachment releases exactly its own blob URL after server URLs replace it', async () => {
  const revoked = []
  const page = componentHarness({
    URL: { createObjectURL: () => 'blob:fixture-owned', revokeObjectURL: (url) => revoked.push(url) },
    createFileMessage: async (file, filePath) => message('file-owned', { sendID: 'me', contentType: 105, fileElem: { fileName: file.name, filePath, sourceUrl: '' } }),
    sendMessage: async (params) => ({ ...params.message, status: 2, fileElem: { ...params.message.fileElem, sourceUrl: 'https://files.example.test/confirmed' } }),
  })
  await page.selectConversation(conversation())
  page.stageFile({ name: 'report.pdf', size: 42, type: 'application/pdf' }, 'file')
  await page.submitMessage()
  assert.deepEqual(revoked, ['blob:fixture-owned'])
  const delivered = page.state.value.messages[0]
  assert.equal(delivered.fileElem.sourceUrl, 'https://files.example.test/confirmed')
  page.releaseConfirmedAttachment(delivered)
  page.releaseConfirmedAttachment(message('external', { contentType: 105, fileElem: { sourceUrl: 'blob:someone-else' } }))
  assert.deepEqual(revoked, ['blob:fixture-owned'])
})

await test('uncertain attachment keeps owned blob for same-message retry, then releases on confirmation', async () => {
  const revoked = []; let created = 0; let attempts = 0
  const page = componentHarness({
    URL: { createObjectURL: () => { created += 1; return 'blob:retry-owned' }, revokeObjectURL: (url) => revoked.push(url) },
    createFileMessage: async (file, filePath) => message('retry-file', { sendID: 'me', contentType: 105, fileElem: { uuid:'retry-uuid',fileName: file.name, filePath, sourceUrl: '' } }),
    sendMessage: async (params) => { if (++attempts === 1) throw new Error('network timeout'); return { ...params.message, status: 2, fileElem: { ...params.message.fileElem, sourceUrl: 'https://files.example.test/confirmed' } } },
  })
  await page.selectConversation(conversation())
  page.stageFile({ name: 'retry.pdf', size: 42, type: 'application/pdf' }, 'file')
  await page.submitMessage()
  assert.equal(page.state.value.messages[0].status, 3)
  assert.deepEqual(revoked, [])
  await page.retryMessage(page.state.value.messages[0])
  assert.equal(created, 1)
  assert.equal(attempts, 2)
  assert.deepEqual(revoked, ['blob:retry-owned'])
})

await test('attachment preparation cancelled by hiding releases unused owned blob without sending', async () => {
  const pending = deferred(); const revoked = []
  const page = componentHarness({
    URL: { createObjectURL: () => 'blob:cancel-owned', revokeObjectURL: (url) => revoked.push(url) },
    createFileMessage: () => pending.promise,
  })
  await page.selectConversation(conversation())
  page.stageFile({ name: 'cancel.pdf', size: 42, type: 'application/pdf' }, 'file')
  const sending = page.submitMessage()
  await tick()
  page.props.active = false; page.syncVisibility()
  pending.resolve(message('cancel-file', { sendID: 'me', contentType: 105, fileElem: { sourceUrl: '' } }))
  await sending
  assert.equal(page.sends.length, 0)
  assert.deepEqual(revoked, ['blob:cancel-owned'])
})

await test('a newer quote selected during preparation is not discarded by the earlier send', async()=>{
  const pending=deferred(),h=harness({createQuote:()=>pending.promise})
  await h.session.select(conversation());h.session.setDraft('先发这个');h.session.setQuote(message('old-quote'))
  const task=h.session.sendText();await tick();h.session.setQuote(message('new-quote'))
  pending.resolve(message('prepared-quote',{sendID:'me',contentType:114}));await task
  assert.equal(h.state.quote.clientMsgID,'new-quote')
})

await test('voice preparation never sends automatically and active recorder blocks text send',async()=>{
  const h=componentHarness();await h.selectConversation(conversation());h.session.setDraft('等待语音取消')
  h.toggleVoice();await h.submitMessage();assert.equal(h.sends.length,0)
  h.stageVoice({file:{name:'record.wav',type:'audio/wav',size:32044},duration:1})
  assert.equal(h.showVoice.value,false);assert.equal(h.pendingFile.value.kind,'sound');assert.equal(h.sends.length,0)
  await h.selectConversation(conversation('bob'));assert.equal(h.pendingFile.value,null)
  await h.selectConversation(conversation());assert.equal(h.pendingFile.value.duration,1)
})

await test('retrying an earlier message or sending an attachment never consumes a new text quote',async()=>{
  let attempts=0;const h=harness({send:async p=>{if(++attempts===1)throw Error('timeout');return p.message}})
  await h.session.select(conversation());h.session.setDraft('第一条');await h.session.sendText()
  const id=h.state.messages[0].clientMsgID;h.session.setDraft('下一条');h.session.setQuote(message('next-quote'))
  await h.session.retryMessage(id);assert.equal(h.state.quote.clientMsgID,'next-quote');assert.equal(h.state.draft,'下一条')
  await h.session.sendPrepared(async()=>message('file',{sendID:'me',contentType:105}));assert.equal(h.state.quote.clientMsgID,'next-quote');assert.equal(h.state.draft,'下一条')
})

await test('voice validation rejects malformed, empty, too-long and hidden recordings',async()=>{
  const h=componentHarness();await h.selectConversation(conversation())
  for(const value of [{file:{type:'audio/webm',size:200},duration:2},{file:{type:'audio/wav',size:0},duration:2},{file:{type:'audio/wav',size:200},duration:61},{file:{type:'audio/wav',size:200},duration:1.5}]){h.stageVoice(value);assert.equal(h.pendingFile.value,null)}
  h.props.active=false;h.syncVisibility();h.stageVoice({file:{type:'audio/wav',size:200},duration:2});assert.equal(h.pendingFile.value,null)
})

await test('voice uses existing 103 contract, owns its URL and reuses same ID after uncertain send',async()=>{
  let created=0,attempts=0,payload;const revoked=[]
  const h=componentHarness({URL:{createObjectURL:()=> 'blob:voice-owned',revokeObjectURL:v=>revoked.push(v)},
    IMSDK:{getAdvancedHistoryMessageList:async()=>({data:{messageList:[],isEnd:true}}),createSoundMessageByFile:async p=>{payload=p;created++;return message('voice-1',{sendID:'me',contentType:103,soundElem:{...p,file:undefined,sourceUrl:'',duration:p.duration}})}},
    sendMessage:async p=>{if(++attempts===1)throw Error('network timeout');return {...p.message,status:2,soundElem:{sourceUrl:'https://files.example.test/voice.wav',duration:2}}}})
  await h.selectConversation(conversation());const file={name:'record.wav',type:'audio/wav',size:64044};h.stageVoice({file,duration:2});await h.submitMessage()
  assert.equal(created,1);assert.equal(payload.file,file);assert.equal(payload.soundType,'audio/wav');assert.equal(payload.soundPath,'blob:voice-owned');assert.equal(payload.duration,2);assert.equal(payload.dataSize,64044)
  assert.equal(h.state.value.messages[0].contentType,103);assert.equal(h.state.value.messages[0].status,3);assert.deepEqual(revoked,[]);assert.equal(h.pendingFile.value,null)
  await h.retryMessage(h.state.value.messages[0]);assert.equal(created,2);assert.equal(attempts,2);assert.deepEqual(revoked,['blob:voice-owned']);assert.equal(h.attachmentSources.size,0)
})

await test('voice factory failure releases owned URL and preserves attachment for explicit retry',async()=>{
  const revoked=[];const h=componentHarness({URL:{createObjectURL:()=> 'blob:voice-error',revokeObjectURL:v=>revoked.push(v)},IMSDK:{getAdvancedHistoryMessageList:async()=>({data:{messageList:[],isEnd:true}}),createSoundMessageByFile:async()=>{throw Error('factory failed')}}})
  await h.selectConversation(conversation());h.stageVoice({file:{type:'audio/wav',size:64044},duration:2});await h.submitMessage()
  assert.equal(h.state.value.messages.length,0);assert.equal(h.pendingFile.value.kind,'sound');assert.deepEqual(revoked,['blob:voice-error'])
})

await test('mention chips follow actual tokens, remain per conversation and enforce all/member exclusivity',async()=>{
  const h=componentHarness();await h.selectConversation(conversation('group',3));h.pickMention({userID:'alice',nickname:'阿里',isAll:false})
  assert.equal(h.selectedMentions.value.length,1);h.session.setDraft('删除提醒了');assert.equal(h.selectedMentions.value.length,0)
  h.pickMention({userID:'AtAllTag',nickname:'所有人',isAll:true});assert.match(h.state.value.draft,/@所有人/)
  h.pickMention({userID:'bob',nickname:'博文',isAll:false});assert.doesNotMatch(h.state.value.draft,/@所有人/);assert.equal(h.selectedMentions.value[0].userID,'bob')
  await h.selectConversation(conversation('elsewhere',3));assert.equal(h.selectedMentions.value.length,0)
  await h.selectConversation(conversation('group',3));assert.equal(h.selectedMentions.value[0].userID,'bob');h.removeMention('bob');assert.equal(h.selectedMentions.value.length,0);assert.doesNotMatch(h.state.value.draft,/@博文/)
})

await test('mention send preserves quote, uses prepared 106 and leaves new draft intact',async()=>{
  let options;const pending=deferred()
  const h=componentHarness({createDesktopMentions:()=>({createMessage:p=>{options=p;return pending.promise},dispose(){}})})
  await h.selectConversation(conversation('group',3));h.pickMention({userID:'alice',nickname:'阿里'});h.session.setQuote(message('reference'))
  const task=h.submitMessage();await tick();h.session.setDraft('另外的新文字')
  pending.resolve(message('at1',{sendID:'me',contentType:106,atTextElem:{text:options.text,atUserList:['alice']}}));await task
  assert.equal(options.quote.clientMsgID,'reference');assert.equal(options.groupID,'group');assert.equal(h.sends[0].message.contentType,106);assert.equal(h.sends[0].groupID,'group');assert.equal(h.state.value.draft,'另外的新文字');assert.equal(h.selectedMentions.value.length,0)
})

await test('mention preparation errors stay Chinese and keep original reminder draft',async()=>{
  const h=componentHarness({createDesktopMentions:()=>({createMessage:async()=>{throw new mentionHelpers.DesktopMentionError('部分提醒对象已不在群内，请重新选择')},dispose(){}})})
  await h.selectConversation(conversation('group',3));h.pickMention({userID:'alice',nickname:'阿里'});await h.submitMessage()
  assert.equal(h.sends.length,0);assert.equal(h.state.value.error,'部分提醒对象已不在群内，请重新选择');assert.equal(h.selectedMentions.value.length,1)
})

await test('forward completion updates only confirmed same-owner previews and never changes selection',async()=>{
  const h=componentHarness(),updates=[];h.store.updateConversations=rows=>updates.push(...rows)
  await h.selectConversation(conversation());h.session.setDraft('当前草稿')
  const confirmed={conversation:conversation('bob'),message:message('forward-1',{sendID:'me',recvID:'bob',status:2})}
  h.forwarded({confirmed:[confirmed,{...confirmed,message:{...confirmed.message,sendID:'other'}}]})
  assert.equal(updates.length,1);assert.equal(updates[0].conversationID,'conversation-bob');assert.equal(h.state.value.conversation.userID,'alice');assert.equal(h.state.value.draft,'当前草稿')
})
await test('late forwarded ACK cannot revive a revoked message in cached or uncached conversation previews',async()=>{
  for(const cached of [true,false]){
    const h=componentHarness(),updates=[];h.store.updateConversations=rows=>updates.push(...rows)
    const target=conversation('bob'),revoked=message('forward-revoked',{sendID:'me',recvID:'bob',contentType:111,isRead:true})
    if(cached){await h.selectConversation(target);h.session.receive([revoked])}
    await h.selectConversation(conversation());h.store.conversationList=[{...target,latestMsg:JSON.stringify(revoked),latestMsgSendTime:revoked.sendTime}]
    h.forwarded({confirmed:[{conversation:target,message:{...revoked,contentType:101,isRead:false,textElem:{content:'迟到原文'}}}]})
    assert.equal(JSON.parse(updates[0].latestMsg).contentType,111);assert.equal(JSON.parse(updates[0].latestMsg).isRead,true)
    if(cached)assert.equal(h.session.getMessage(target.conversationID,'forward-revoked').contentType,111)
  }
})
await test('late server echo and history confirmation release owned failed-attachment URLs, including inactive conversations',async()=>{
  for(const recovery of ['echo','history','revocation']){
    const revoked=[];let response={data:{messageList:[],isEnd:true}}
    const h=componentHarness({URL:{createObjectURL:()=> 'blob:late-owned',revokeObjectURL:v=>revoked.push(v)},
      IMSDK:{getAdvancedHistoryMessageList:async()=>response},
      createFileMessage:async()=>message('late-file',{sendID:'me',recvID:'alice',contentType:105,fileElem:{sourceUrl:''}}),sendMessage:async()=>{throw Error('timeout')}})
    await h.selectConversation(conversation());h.stageFile({name:'late.pdf',size:500,type:'application/pdf'},'file');await h.submitMessage();assert.deepEqual(revoked,[])
    const confirmed=message('late-file',{sendID:'me',recvID:'alice',contentType:105,fileElem:{sourceUrl:'https://files.example.test/late.pdf'}})
    if(recovery==='history'){response={data:{messageList:[confirmed],isEnd:true}};await h.session.load(false)}
    else{await h.selectConversation(conversation('bob'));if(recovery==='echo')h.session.receive([confirmed]);else h.session.patchMessages(item=>item.clientMsgID==='late-file',{contentType:111})}
    assert.deepEqual(revoked,['blob:late-owned']);h.session.receive([confirmed]);assert.deepEqual(revoked,['blob:late-owned'])
  }
})
await test('emoji editing during mention preparation preserves the new draft notification identity',async()=>{
  const pending=deferred();let options
  const h=componentHarness({createDesktopMentions:()=>({createMessage:p=>{options=p;return pending.promise},dispose(){}})})
  await h.selectConversation(conversation('group',3));h.pickMention({userID:'alice',nickname:'阿里'})
  const task=h.submitMessage();await tick();h.insertEmoji('😀')
  pending.resolve(message('at-emoji',{sendID:'me',contentType:106,atTextElem:{text:options.text,atUserList:['alice']}}));await task
  assert.match(h.state.value.draft,/@阿里 😀/);assert.equal(h.selectedMentions.value[0].userID,'alice')
  h.setComposerDraft('删除提醒');h.setComposerDraft('@阿里 普通文字');assert.equal(h.selectedMentions.value.length,0)
})
await test('same-owner replacement auth session cancels prepared sends and discards old cached history',async()=>{
  let auth='session-one';const pending=deferred(),h=harness({getSessionID:()=>auth,createText:()=>pending.promise})
  await h.session.select(conversation());h.session.setDraft('旧会话草稿');const sending=h.session.sendText();await tick();auth='session-two'
  pending.resolve(message('old-prepared',{sendID:'me'}));assert.equal(await sending,false);assert.equal(h.calls.length,0)
  h.session.syncAccount();assert.equal(h.state.conversation,null);assert.equal(h.state.messages.length,0);assert.equal(h.state.draft,'')
})
await test('clearing inactive conversation invalidates cached history and late submitted ACK without losing its draft',async()=>{
  const pending=deferred(),h=harness({send:()=>pending.promise});await h.session.select(conversation());h.session.receive([message('old')]);h.session.setDraft('提交前')
  const sending=h.session.sendText();await tick();h.session.setDraft('下一条草稿');await h.session.select(conversation('bob'))
  const ids=h.session.clearConversation('conversation-alice');assert.ok(ids.includes('old'));pending.resolve(message('outgoing-1',{sendID:'me'}));assert.equal(await sending,false)
  await h.session.select(conversation());assert.equal(h.state.messages.length,0);assert.equal(h.state.draft,'下一条草稿');h.session.receive([message('old')]);assert.equal(h.state.messages.length,0)
})
await test('actual video composer uses 104 contract and retains both source files/ID across unknown-send retry',async()=>{
  const revoked=[],created=[];let attempts=0,urls=0;const file={name:'clip.mp4',type:'video/mp4',size:800},cover={name:'cover.jpg',type:'image/jpeg',size:32}
  const h=componentHarness({inspectDesktopVideo:async()=>({duration:3,width:640,height:360,snapshotFile:cover}),URL:{createObjectURL:()=>`blob:video-${++urls}`,revokeObjectURL:url=>revoked.push(url)},
    IMSDK:{getAdvancedHistoryMessageList:async()=>({data:{messageList:[],isEnd:true}}),createVideoMessageByFile:async p=>{created.push(p);return message('video-104',{contentType:104,sendID:'me',videoElem:{...p,videoFile:undefined,snapshotFile:undefined,videoUrl:'',snapshotUrl:'',duration:p.duration}})}},
    sendMessage:async p=>{if(++attempts===1)throw Error('network timeout');return {...p.message,status:2,videoElem:{videoUrl:'https://media.example.test/video.mp4',snapshotUrl:'https://media.example.test/cover.jpg',duration:3}}}})
  await h.selectConversation(conversation());await h.stageVideo(file);assert.equal(h.pendingFile.value.kind,'video');assert.equal(created.length,0);await h.submitMessage()
  assert.equal(created.length,1);const p=created[0];assert.equal(p.videoFile,file);assert.equal(p.snapshotFile,cover);assert.equal(p.videoType,'mp4');assert.equal(p.videoSize,800);assert.equal(p.duration,3);assert.equal(p.snapshotWidth,640);assert.equal(p.snapshotHeight,360)
  assert.equal(h.state.value.messages[0].contentType,104);assert.equal(h.state.value.messages[0].deliveryUnknown,true);assert.deepEqual(revoked,[])
  await h.retryMessage(h.state.value.messages[0]);assert.equal(created.length,2);assert.equal(created[1].videoUUID,p.videoUUID);assert.equal(created[1].snapshotUUID,p.snapshotUUID);assert.equal(created[1].videoFile,file);assert.equal(created[1].snapshotFile,cover);assert.equal(attempts,2);assert.deepEqual(revoked,['blob:video-1','blob:video-2']);assert.equal(h.attachmentSources.size,0)
  h.releaseConfirmedAttachment(h.state.value.messages[0]);assert.equal(revoked.length,2)
})
await test('video inspection resolving after conversation switch never stages in the new chat',async()=>{
  const pending=deferred(),h=componentHarness({inspectDesktopVideo:()=>pending.promise});await h.selectConversation(conversation());const staging=h.stageVideo({name:'clip.mp4'})
  await h.selectConversation(conversation('bob'));pending.resolve({duration:3,width:640,height:360,snapshotFile:{size:2}});await staging;assert.equal(h.pendingFile.value,null);assert.equal(h.sends.length,0)
})
await test('actual sticker button creates original custom210 payload and does not consume a text draft',async()=>{
  const calls=[],h=componentHarness({desktopIM:{createCustomMessage:async(...args)=>{calls.push(args);return message('sticker',{contentType:110,sendID:'me',customElem:{data:args[0]}})}}})
  await h.selectConversation(conversation());h.session.setDraft('随后要发的文字');await h.sendSticker(stickerHelpers.stickerList[0]);assert.equal(h.sends.length,1);assert.equal(JSON.parse(calls[0][0]).customType,210);assert.equal(calls[0][1],'linkx.sticker.v1');assert.equal(h.state.value.draft,'随后要发的文字')
})
await test('explicit draft clear clears cached inactive drafts and pending attachments without writing them back',async()=>{
  const h=componentHarness();await h.selectConversation(conversation());h.session.setDraft('甲');h.stageFile({name:'x.txt',size:10,type:'text/plain'},'file');await h.selectConversation(conversation('bob'));h.session.setDraft('乙')
  h.clearOwnedDrafts({owner:'other'});assert.equal(h.state.value.draft,'乙');h.clearOwnedDrafts({owner:'me'});assert.equal(h.state.value.draft,'');assert.deepEqual(h.pendingFiles.value,{})
  await h.selectConversation(conversation());assert.equal(h.state.value.draft,'');assert.equal(h.pendingFile.value,null)
})
await test('actual attachment component restores consumed SDK UUID cache and keeps exactly one original-ID bubble',async()=>{
  for(const kind of ['file','image']){
    const cache=new Map(),ids=[],factories=[],revoked=[];let attempts=0
    const make=(file,url)=>{cache.set('same-uuid',file);return message('same-id',{sendID:'me',contentType:kind==='file'?105:102,...(kind==='file'?{fileElem:{uuid:'same-uuid',fileName:file.name,sourceUrl:'',filePath:url}}:{pictureElem:{sourcePath:url,sourcePicture:{uuid:'same-uuid',url},bigPicture:{uuid:'same-uuid',url},snapshotPicture:{uuid:'same-uuid',url}}})})}
    const sdk={getAdvancedHistoryMessageList:async()=>({data:{messageList:[],isEnd:true}}),createFileMessageByFile:async p=>{factories.push(p);cache.set(p.uuid,p.file);return message('discard-new-id')},createImageMessageByFile:async p=>{factories.push(p);cache.set(p.sourcePicture.uuid,p.file);return message('discard-new-id')}}
    const h=componentHarness({IMSDK:sdk,URL:{createObjectURL:()=> 'blob:same',revokeObjectURL:v=>revoked.push(v)},createFileMessage:make,createImageMessage:async(url,meta)=>make(meta.file,url),sendMessage:async p=>{ids.push(p.message.clientMsgID);assert.ok(cache.has('same-uuid'));cache.delete('same-uuid');if(++attempts===1)throw Error('Upload file failed');return {...p.message,status:2,...(kind==='file'?{fileElem:{...p.message.fileElem,sourceUrl:'https://synthetic.invalid/file'}}:{pictureElem:{sourcePicture:{url:'https://synthetic.invalid/image'},snapshotPicture:{url:'https://synthetic.invalid/preview'}}})}}})
    const file={name:kind==='file'?'offline.txt':'offline.png',size:30,type:kind==='file'?'text/plain':'image/png'};await h.selectConversation(conversation());h.stageFile(file,kind);await h.submitMessage();assert.equal(h.attachmentSources.size,1);assert.equal(h.pendingFile.value,null)
    await h.retryMessage(h.state.value.messages[0]);assert.deepEqual(ids,['same-id','same-id']);assert.equal(h.state.value.messages.length,1);assert.equal(h.state.value.messages[0].status,2);assert.equal(factories[0].file,file);assert.equal(h.attachmentSources.size,0);assert.deepEqual(revoked,['blob:same'])
  }
})
await test('missing original file blocks retry, and session replacement releases retained files without replay',async()=>{
  let auth='one',attempts=0;const h=componentHarness({getAuthSessionID:()=>auth,URL:{createObjectURL:()=> 'blob:file',revokeObjectURL(){}},createFileMessage:async()=>message('missing-file',{sendID:'me',contentType:105,fileElem:{uuid:'u'}}),sendMessage:async()=>{attempts++;throw Error('timeout')}})
  await h.selectConversation(conversation());h.stageFile({name:'file',size:1,type:'text/plain'},'file');await h.submitMessage();const failed=h.state.value.messages[0];assert.equal(h.attachmentSources.size,1);h.attachmentSources.clear();await h.retryMessage(failed);assert.equal(attempts,1)
  h.attachmentSources.set('dummy',{file:{size:1}});auth='two';h.syncVisibility();assert.equal(h.attachmentSources.size,0);assert.equal(attempts,1)
})
await test('hiding during explicit cache restoration cancels the not-yet-submitted retry',async()=>{
  const restored=deferred();let attempts=0;const h=componentHarness({URL:{createObjectURL:()=> 'blob:file',revokeObjectURL(){}},IMSDK:{getAdvancedHistoryMessageList:async()=>({data:{messageList:[],isEnd:true}}),createFileMessageByFile:()=>restored.promise},createFileMessage:async()=>message('file-id',{sendID:'me',contentType:105,fileElem:{uuid:'u'}}),sendMessage:async()=>{attempts++;throw Error('timeout')}})
  await h.selectConversation(conversation());h.stageFile({name:'file',size:1,type:'text/plain'},'file');await h.submitMessage();const retry=h.retryMessage(h.state.value.messages[0]);await tick();h.props.active=false;h.syncVisibility();restored.resolve(message('discard-factory-id'));await retry;assert.equal(attempts,1);assert.equal(h.state.value.messages.length,1);assert.equal(h.state.value.messages[0].status,3)
})
await test('actual component receives 601 messages without passing an evicted undefined record to cleanup', async () => {
  const h = componentHarness()
  await h.selectConversation(conversation())
  assert.doesNotThrow(() => h.session.receive(Array.from({length:601},(_,index)=>message(`burst-${index}`,{sendTime:index+1}))))
  assert.equal(h.state.value.messages.length,600)
  assert.equal(h.state.value.messages.at(-1).clientMsgID,'burst-600')
})
await test('full history plus an older echo and a new message still publishes a bounded current snapshot', async () => {
  const reconciled=[]
  const h=harness({getHistory:async()=>({data:{messageList:Array.from({length:600},(_,index)=>message(`existing-${index}`,{sendTime:index+100})),isEnd:true}}),onReconciled:value=>{assert.ok(value);reconciled.push(value)}})
  await h.session.select(conversation());reconciled.length=0
  h.session.receive([message('old-echo',{sendTime:1}),message('newest',{sendTime:1000})])
  assert.equal(h.state.messages.length,600);assert.equal(h.state.messages.at(-1).clientMsgID,'newest')
  assert.deepEqual(reconciled.map(item=>item.clientMsgID),['old-echo','newest'])
})
await test('evicted attachment confirmation still releases retained original File and blob URL',async()=>{
  const revoked=[]
  const h=componentHarness({URL:{createObjectURL:()=> 'blob:evicted',revokeObjectURL:value=>revoked.push(value)},createFileMessage:async()=>message('evicted-file',{sendID:'me',recvID:'alice',contentType:105,fileElem:{uuid:'evicted-uuid'}}),sendMessage:async()=>{throw Error('synthetic timeout')}})
  await h.selectConversation(conversation());h.stageFile({name:'offline.txt',size:12,type:'text/plain'},'file');await h.submitMessage()
  assert.equal(h.attachmentSources.size,1)
  h.session.receive([message('evicted-file',{sendID:'me',recvID:'alice',sendTime:1,contentType:105,fileElem:{sourceUrl:'https://synthetic.invalid/confirmed'}}),...Array.from({length:600},(_,index)=>message(`new-${index}`,{sendTime:index+2}))])
  assert.equal(h.state.value.messages.length,600);assert.equal(h.attachmentSources.size,0);assert.deepEqual(revoked,['blob:evicted'])
})
await test('confirmed conversation preview preserves a message received before the first history entry existed',async()=>{
  const latest=message('preview-tail',{seq:7,sendTime:200}),h=harness({getHistory:async()=>({data:{messageList:[message('older')],isEnd:true}})})
  h.session.receive([latest])
  await h.session.select({...conversation(),latestMsg:JSON.stringify(latest)})
  assert.deepEqual(h.state.messages.map(item=>item.clientMsgID),['older','preview-tail'])
  assert.equal(h.state.status,'ready')
})
await test('current ready conversation accepts a new confirmed preview but never stale text over an existing message',async()=>{
  const h=harness();await h.session.select(conversation())
  const latest=message('preview',{seq:3,textElem:{content:'confirmed'}})
  assert.equal(h.session.reconcileConversation({...conversation(),latestMsg:latest}),true)
  assert.equal(h.session.reconcileConversation({...conversation(),latestMsg:{...latest,textElem:{content:'stale'}}}),false)
  assert.equal(h.state.messages.length,1);assert.equal(h.state.messages[0].textElem.content,'confirmed')
})
await test('preview reconciliation rejects optimistic, unsequenced, identity-free and foreign messages',async()=>{
  const valid=message('preview',{seq:3})
  for(const patch of [{seq:0},{seq:-1},{seq:1.5},{status:1},{status:3},{status:undefined},{clientMsgID:''},{clientMsgID:{}},{sendID:''},{sendID:{}},{recvID:''},{recvID:'other-owner'},{sendID:'other-peer'},{conversationID:'foreign'},{sessionType:3,groupID:'foreign'},{sendTime:0},{contentType:1403},{contentType:'unknown'}]){
    const h=harness();await h.session.select({...conversation(),latestMsg:{...valid,...patch}})
    assert.deepEqual(h.state.messages,[],JSON.stringify(patch))
  }
  const h=harness();await h.session.select(conversation('group',3))
  assert.equal(h.session.reconcileConversation({...conversation('group',3),latestMsg:{...valid,sessionType:3,groupID:'different'}}),false)
})
await test('a seq-zero outgoing preview cannot turn a failed local message into delivered evidence',async()=>{
  const h=harness({send:async()=>{throw Error('synthetic delivery failure')}});await h.session.select(conversation());h.session.setDraft('local draft');await h.session.sendText()
  const failed=h.state.messages[0],target={...conversation(),latestMsg:{...failed,status:2,seq:0}}
  assert.equal(h.session.reconcileConversation(target),false);assert.equal(h.state.messages[0].status,3)
  target.latestMsg.seq=9
  assert.equal(h.session.reconcileConversation(target),true);assert.equal(h.state.messages[0].status,2);assert.equal(h.state.messages[0].deliveryUnknown,false)
})
await test('preview and delayed history preserve revocation/read evidence monotonically',async()=>{
  const pending=deferred(),h=harness({getHistory:()=>pending.promise}),latest=message('revoked-preview',{seq:5,isRead:true})
  const selected=h.session.select({...conversation(),latestMsg:latest})
  assert.equal(h.session.reconcileConversation({...conversation(),latestMsg:{...latest,contentType:111,revokerNickname:'管理员'}}),true)
  assert.equal(h.session.reconcileConversation({...conversation(),latestMsg:latest}),false)
  pending.resolve({data:{messageList:[latest],isEnd:true}});await selected
  assert.equal(h.state.messages[0].contentType,111);assert.equal(h.state.messages[0].isRead,true)
})
await test('deleted and cleared messages stay removed and list updates never reopen a forgotten conversation',async()=>{
  const latest=message('deleted-preview',{seq:5}),target={...conversation(),latestMsg:latest},h=harness()
  await h.session.select(target);h.session.removeMessage(target.conversationID,latest.clientMsgID)
  assert.equal(h.session.reconcileConversation(target),false);assert.equal(h.state.messages.length,0)
  const second=message('cleared-preview',{seq:6});h.session.reconcileConversation({...target,latestMsg:second});h.session.clearConversation(target.conversationID)
  assert.equal(h.session.reconcileConversation({...target,latestMsg:second}),false);assert.equal(h.state.messages.length,0)
  h.session.forgetConversation(target.conversationID)
  assert.equal(h.session.reconcileConversation(target),false);assert.equal(h.state.conversation,null)
})
await test('preview reconciliation cannot repopulate replaced accounts/auth sessions or use a foreign SDK',async()=>{
  const target={...conversation(),latestMsg:message('preview',{seq:5})}
  const h=harness();await h.session.select(conversation());h.account('another-owner');assert.equal(h.session.reconcileConversation(target),false);assert.equal(h.state.conversation,null)
  let auth='one';const same=harness({getSessionID:()=>auth});await same.session.select(conversation());auth='two';assert.equal(same.session.reconcileConversation(target),false);assert.equal(same.state.messages.length,0)
  for(const overrides of [{getSDKUserID:()=> 'foreign'},{isSessionReady:()=>false}]){const h=harness(overrides);await h.session.select(target);assert.equal(h.state.messages.length,0);assert.equal(h.session.reconcileConversation(target),false)}
})
await test('actual current-list watcher reconciles a late preview without reading while hidden or accepting another conversation',async()=>{
  const watchers=[];let reads=0
  const h=componentHarness({watch:(source,callback)=>watchers.push({source,callback}),markConversationMessageAsRead:async()=>{reads++;return{}}})
  await h.selectConversation(conversation())
  const target={...conversation(),latestMsg:JSON.stringify(message('late-list-tail',{seq:8}))};h.store.conversationList=[target]
  const watcher=watchers.find(item=>typeof item.source==='function'&&item.source()===target.latestMsg);assert.ok(watcher)
  h.props.active=false;const previousReads=reads;watcher.callback()
  assert.equal(h.state.value.messages.at(-1).clientMsgID,'late-list-tail');assert.equal(reads,previousReads)
  h.store.conversationList=[{...conversation('bob'),latestMsg:JSON.stringify(message('foreign-tail',{sendID:'bob',seq:9}))}];watcher.callback()
  assert.equal(h.state.value.messages.length,1)
})
await test('authoritative clear preserves new messages, pending send ACK and inactive drafts; old history cannot return', async () => {
  const pending = deferred(), h = harness({ send: () => pending.promise })
  await h.session.select(conversation()); h.session.receive([message('old', { seq: 4 }), message('new', { seq: 5 })])
  h.session.setDraft('pending'); const sending = h.session.sendText(); await tick()
  h.session.setDraft('next draft'); await h.session.select(conversation('bob'))
  assert.deepEqual(h.session.clearConversation('conversation-alice', 5), ['old'])
  pending.resolve({ data: message('outgoing-1', { seq: 6, sendID: 'me' }) }); assert.equal(await sending, true)
  await h.session.select(conversation())
  assert.deepEqual(h.state.messages.map(message => message.clientMsgID), ['new', 'outgoing-1']); assert.equal(h.state.draft, 'next draft')
  h.session.receive([message('late-old', { seq: 3 })]); assert.equal(h.state.messages.length, 2)
  h.adapter.getHistory = async () => ({ data: { messageList: [message('late-old', { seq: 3 })], isEnd: true } })
  await h.session.load(); assert.equal(h.state.messages.length, 2)
  assert.equal(h.session.reconcileConversation({ ...conversation(), latestMsg: message('late-preview', { seq: 4 }) }), false)
})
await test('clear invalidates in-flight history and reload seeds the session-scoped boundary', async () => {
  const d = deferred(), h = harness({ getHistory: () => d.promise }), selecting = h.session.select(conversation())
  h.session.receive([message('new', { seq: 5 })]); h.session.clearConversation('conversation-alice', 5)
  d.resolve({ data: { messageList: [message('old', { seq: 4 })], isEnd: true } }); await selecting
  assert.deepEqual(h.state.messages.map(message => message.clientMsgID), ['new'])
  const fresh = harness({ getHistoryClearBoundary: () => 5, getHistory: async () => ({ data: { messageList: [message('old', { seq: 4 }), message('new', { seq: 5 })], isEnd: true } }) })
  await fresh.session.select({ ...conversation(), latestMsg: message('preview', { seq: 4 }) })
  assert.deepEqual(fresh.state.messages.map(message => message.clientMsgID), ['new'])
})
await test('clearing confirmed seq-zero snapshots preserves later confirmations and pending sends without resurrecting old IDs', async () => {
  const pending = deferred(), h = harness({ send: () => pending.promise })
  await h.session.select(conversation())
  h.session.receive([message('confirmed-before-clear', { seq: 0 })])
  const ids = h.session.confirmedMessageIDs('conversation-alice')
  assert.deepEqual(ids, ['confirmed-before-clear'])
  h.session.receive([message('confirmed-during-clear', { seq: 0 })])
  h.session.setDraft('in flight'); const sending = h.session.sendText(); await tick()
  assert.deepEqual(h.session.clearConversation('conversation-alice', 5, ids), ['confirmed-before-clear'])
  pending.resolve({ data: message('outgoing-1', { seq: 0, sendID: 'me', recvID: 'alice' }) })
  assert.equal(await sending, true)
  h.session.receive([message('confirmed-before-clear', { seq: 0 })])
  h.adapter.getHistory = async () => ({ data: { messageList: [message('confirmed-before-clear', { seq: 0 })], isEnd: true } })
  await h.session.load()
  assert.deepEqual(h.state.messages.map(item => item.clientMsgID), ['confirmed-during-clear', 'outgoing-1'])
  const fresh = harness({ getHistoryClearBoundary: () => 5, getHistoryClearedIDs: () => ids, getHistory: h.adapter.getHistory })
  await fresh.session.select(conversation()); assert.deepEqual(fresh.state.messages, [])
  h.account('another-owner'); h.session.syncAccount()
  assert.deepEqual(h.session.confirmedMessageIDs('conversation-alice'), [])
})
await test('server clear cutoff wins over snapshot IDs, while explicit single-message deletion remains final', async () => {
  const h = harness(); await h.session.select(conversation())
  h.session.receive([message('at-cutoff', { seq: 5 }), message('unsequenced', { seq: 0 }), message('deleted', { seq: 6 })])
  const ids = h.session.confirmedMessageIDs('conversation-alice')
  h.session.removeMessage('conversation-alice', 'deleted')
  assert.deepEqual(h.session.clearConversation('conversation-alice', 5, ids), ['unsequenced'])
  h.session.receive([message('unsequenced', { seq: 0 }), message('deleted', { seq: 6 })])
  assert.deepEqual(h.state.messages.map(item => item.clientMsgID), ['at-cutoff'])
  h.session.receive([message('unsequenced', { seq: 7 })])
  assert.deepEqual(h.state.messages.map(item => item.clientMsgID), ['at-cutoff', 'unsequenced'])
  const fresh = harness({ getHistoryClearBoundary: () => 5, getHistoryClearedIDs: () => ids,
    getHistory: async () => ({ data: { messageList: [message('unsequenced', { seq: 7 }), message('at-cutoff', { seq: 5 })], isEnd: true } }) })
  await fresh.session.select(conversation()); assert.equal(fresh.state.messages.length, 2)
})
console.log(`Desktop chat: ${pass} behavioral groups passed (mock SDK only, no account login or real sends).`)
