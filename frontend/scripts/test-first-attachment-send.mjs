import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const chat = readFileSync(path.join(root, 'pages/conversation/chat/index.vue'), 'utf8')

assert.match(chat, /async function resolveSendConversation\(/, 'single and group sends must resolve a stable conversation snapshot')
assert.match(chat, /getOneConversation\([\s\S]*?unwrapIMData[\s\S]*?userID/, 'private sends must consume the refreshed conversation returned by OpenIM')
assert.match(chat, /const sendConversation = currentConversation\.value \? \{ \.\.\.currentConversation\.value \} : null[\s\S]*?const sendUserID = getLoginUserIDSync\(\)/, 'capture conversation and account before asynchronous preflight')
assert.match(chat, /const conv = await resolveSendConversation\(sendConversation\)/, 'send parameters must resolve the captured conversation, not a different conversation selected during await')
assert.match(chat, /const conv = await resolveSendConversation\(sendConversation\)[\s\S]*?sendUserID !== getLoginUserIDSync\(\) \|\| sendConversation\?\.conversationID !== currentConversation\.value\?\.conversationID/, 'late preflight must reject account/conversation replacement')
const resolveSource = chat.match(/async function resolveSendConversation\(conversation\) \{[^]*?\n\}/)?.[0]
assert.ok(resolveSource)
const resolve = getOneConversation => new Function('SessionType', 'getOneConversation', 'unwrapIMData', `${resolveSource};return resolveSendConversation`)({ Single: 1 }, getOneConversation, value => value?.data)
const snapshot = { conversationID: 'synthetic-single', conversationType: 1, userID: 'synthetic-receiver' }
const fallback = await resolve(async () => { throw Error('New conversation not yet stored') })(snapshot)
assert.deepEqual(fallback, snapshot, 'optional failed preflight cannot block a valid first-send target')
assert.notEqual(fallback, snapshot, 'fallback is still an isolated snapshot')
await assert.rejects(resolve(async () => ({}))(null), /会话已失效/)
await assert.rejects(resolve(async () => ({}))({ conversationType: 1 }), /私聊接收人无效/)
await assert.rejects(resolve(async () => ({}))({ conversationType: 2 }), /群聊接收群组无效/)
assert.deepEqual(await resolve(async request => {
  assert.deepEqual(request, { sourceID: snapshot.userID, sessionType: 1 })
  return { data: { conversationID: 'refreshed', sessionType: '1', userID: '' } }
})(snapshot), { ...snapshot, conversationID: 'refreshed', sessionType: '1', groupID: '' })
assert.match(chat, /function isRetryableAttachmentSendError\(/, 'attachment retry must explicitly classify safe retry errors')
assert.match(chat, /async function sendAttachmentWithWarmupRetry\(/, 'first attachment send must have a single warm-up retry boundary')
assert.match(chat, /sdkSendMessage\(params\)[\s\S]*?isRetryableAttachmentSendError[\s\S]*?rebuildAttachmentMessage\(source\)[\s\S]*?sdkSendMessage\([^)]*retry/, 'a retryable first upload failure must rebuild and resend the original attachment once')
assert.match(chat, /failure\.attachmentMessage = rebuilt[\s\S]*?throw failure/, 'a failed warm-up retry must retain the rebuilt message identity')
assert.match(chat, /msg = error\?\.attachmentMessage \|\| msg[\s\S]*?updateOneMessage\(msg\.clientMsgID, \{\s*status: 3,\s*failureReason: userMessage,\s*failureDetail: diagnostic\.detail/, 'a failed warm-up retry must keep the rebuilt identity retryable with an understandable reason')
assert.match(chat, /catch \(error\) \{\s*logFirstAttachmentFailure\(error\)/, 'even a successfully retried first failure must retain a safe diagnostic signal')
const diagnosticSource = chat.match(/function logFirstAttachmentFailure\(error\) \{[^]*?\n\}/)?.[0]
assert.ok(diagnosticSource)
const imError = readFileSync(path.join(root, 'utils/imError.js'), 'utf8')
const { describeIMError } = await import(`data:text/javascript;base64,${Buffer.from(imError).toString('base64')}`)
const logs = []
const diagnose = new Function('describeIMError', 'logIMError', `${diagnosticSource};return logFirstAttachmentFailure`)(describeIMError, (...args) => logs.push(args))
for (const code of [1002, 'token=synthetic-secret', '-3001']) diagnose({ code, message: 'network https://synthetic.invalid?txSecret=never-log-this', token: 'never-log-token', file: { content: 'never-log-file' } })
assert.deepEqual(logs.map(row => row[1]), [{ message: 'permission', errCode: '1002' }, { message: 'network', errCode: '' }, { message: 'network', errCode: '-3001' }])
assert.doesNotMatch(JSON.stringify(logs), /txSecret|synthetic-secret|never-log|https:\/\//, 'first-attempt diagnostic must exclude SDK objects, messages, URLs, tokens and file content')
assert.doesNotMatch(chat, /catch\s*\{[\s\S]{0,120}?updateOneMessage\(msg\.clientMsgID, \{ status: 3 \}\)/, 'attachment send errors must not be swallowed without diagnostics')

console.log('First attachment send contract: PASS')
