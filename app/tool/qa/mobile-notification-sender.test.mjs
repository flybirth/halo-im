import assert from 'node:assert/strict'
import test from 'node:test'
import { readFileSync } from 'node:fs'
import { PbCoder } from '@openim/protocol'
import { accounts, allowedHttp, origins } from './mobile-receiver.mjs'
import { validateMarker, decodeExactTextSend, decodeSendAck, createOneShotGuard, validateSentRow, safeLoginResponse, safeLoginUiFeedback, safeIdentityDiagnostic } from './mobile-notification-sender.mjs'

const marker = 'LINKX-QA-NOTIFY-20261020-1792454400000'
const url = 'wss://test.linkx.buzz/ws?token=never-logged'
const base = {
  sendID: accounts.receiver.userID, recvID: accounts.sender.userID, groupID: '',
  clientMsgID: 'synthetic-unit-message', sessionType: 1, contentType: 101, status: 1,
  content: Buffer.from(JSON.stringify({ content: marker })),
}
const frame = (message = {}, envelope = {}) => JSON.stringify({
  reqIdentifier: 1003, sendID: accounts.receiver.userID, msgIncr: 'synthetic-operation',
  data: Buffer.from(PbCoder.MsgData.encode({ ...PbCoder.MsgData.decode(new Uint8Array()), ...base, ...message }).finish()).toString('base64'),
  ...envelope,
})
const decoded = { clientMsgID: base.clientMsgID, msgIncr: 'synthetic-operation' }
const ack = (message = {}, envelope = {}) => Buffer.from(JSON.stringify({ reqIdentifier: 1003, msgIncr: decoded.msgIncr, errCode: 0,
  data: Buffer.from(PbCoder.UserSendMsgResp.encode({ clientMsgID: base.clientMsgID, serverMsgID: 'server-unit-id', sendTime: 1792454400000, ...message }).finish()).toString('base64'), ...envelope,
}))

test('login diagnostics never retain raw messages, response data, credentials or unknown keys', () => {
  const diagnostic = safeLoginResponse(200, { code: 0, msg_key: 'unknown-secret', msg: 'private', data: { token: 'private' } })
  assert.deepEqual(diagnostic, { httpStatus: 200, code: 0, msgKey: 'unrecognized-key' })
  assert.deepEqual(safeLoginResponse(999, { code: 'private' }), { httpStatus: null, code: null, msgKey: null })
  assert.equal(safeLoginUiFeedback('聊天账号校验未完成，请重新登录'), 'sdk-owner-not-confirmed')
  assert.equal(safeLoginUiFeedback('token=private https://private.invalid'), 'unrecognized-ui-feedback')
  assert.equal(JSON.stringify(diagnostic).includes('private'), false)
})

test('identity diagnostics only contain booleans and inspect the mounted SDK dependency', () => {
  const value = safeIdentityDiagnostic({ source: 'mounted-desktop-component', business: accounts.receiver.userID, sdk: accounts.receiver.userID, ready: true, session: 'private-session', api: origins.local, businessOrigin: origins.local, ws: 'wss://test.linkx.buzz/ws' })
  assert.equal(value.source, 'mounted-desktop-component')
  assert.equal(Object.values(value).slice(1).every(item => item === true), true)
  assert.equal(JSON.stringify(value).includes('private'), false)
  assert.equal(safeIdentityDiagnostic({ sdk: 'other', session: '' }).sdkMatchesB, false)
  const source = readFileSync(new URL('./mobile-notification-sender.mjs', import.meta.url), 'utf8')
  assert.ok(source.includes('scope.getLoginUserIDSync()'))
  assert.ok(!source.includes("await import('/composables/useIMSDK.js')"))
})

test('only exact synthetic notification marker accepted, with no browser side effect on import', () => {
  assert.equal(validateMarker(marker), marker)
  for (const value of ['', 'hello', 'LINKX-QA-NOTIFY-20261020-short', `${marker}/../file`, marker.replace('20261020', '20261021'), 123]) assert.throws(() => validateMarker(value))
})

test('real protobuf round trip decodes exact B-to-A text; JSON and binary frames accepted', () => {
  assert.deepEqual(decodeExactTextSend(url, frame(), marker), decoded)
  assert.deepEqual(decodeExactTextSend(url, Buffer.from(frame()), marker), decoded)
})

test('an outer 1003 alone never authorizes different owner, recipient, group or type', () => {
  for (const message of [
    { sendID: accounts.sender.userID }, { recvID: 'foreign-user' }, { recvID: '' }, { groupID: 'foreign-group' },
    { sessionType: 3 }, { contentType: 105 }, { contentType: 113 }, { status: 2 }, { status: 3 },
    { atUserIDList: ['foreign-user'] }, { dstUserIDs: ['foreign-user'] }, { serverMsgID: 'already-sent' }, { keyVersion: 1 },
    { content: Buffer.from(JSON.stringify({ content: 'foreign-text' })) },
    { content: Buffer.from(JSON.stringify({ content: marker, extra: 'not-authorized' })) },
    { content: Buffer.from('not-json') }, { clientMsgID: '../../invalid' },
  ]) assert.equal(decodeExactTextSend(url, frame(message), marker), null)
  for (const envelope of [{ sendID: accounts.sender.userID }, { reqIdentifier: 1004 }, { msgIncr: '' }, { data: '{}' }, { data: '!!' }]) assert.equal(decodeExactTextSend(url, frame({}, envelope), marker), null)
})

test('same payload cannot be sent to unrelated or realtime endpoints', () => {
  for (const endpoint of ['wss://app.linkx.buzz/ws', 'wss://test.linkx.buzz:444/ws', 'ws://test.linkx.buzz/ws', 'wss://test.linkx.buzz/realtime/ws', 'wss://user@test.linkx.buzz/ws', 'ws://127.0.0.1:5173/realtime/ws']) assert.equal(decodeExactTextSend(endpoint, frame(), marker), null)
})

test('unarmed gate rejects sends, retains read-only requests and consumes no send', () => {
  const guard = createOneShotGuard(marker)
  assert.equal(guard.accept(url, frame()).allowed, false)
  assert.equal(guard.accept(url, JSON.stringify({ reqIdentifier: 1001, sendID: accounts.receiver.userID })).kind, 'read')
  assert.equal(guard.count, 0)
  assert.equal(guard.accept(url, frame({}, { type: 'ping' })).allowed, false)
  assert.equal(guard.accept(url, frame({}, { type: 'ping', reqIdentifier: 1004 })).allowed, false)
})

test('one actual text frame allowed exactly once; duplicate, different ID, typing and rearm rejected', () => {
  const guard = createOneShotGuard(marker); guard.arm()
  assert.equal(guard.accept(url, frame({ contentType: 113 })).allowed, false)
  assert.equal(guard.accept(url, frame()).kind, 'single-text')
  assert.deepEqual(guard.sent, decoded)
  assert.equal(guard.count, 1)
  assert.equal(guard.accept(url, frame()).allowed, false)
  assert.equal(guard.accept(url, frame({ clientMsgID: 'new-id' })).allowed, false)
  assert.throws(() => guard.arm())
})

test('malformed and oversized frames fail closed', () => {
  for (const input of ['not-json', 'null', '[]', '{}', 'a'.repeat(32769), frame({}, { data: 'A'.repeat(16388) })]) assert.equal(decodeExactTextSend(url, input, marker), null)
})

test('server ACK must match live request and client message identity, not a UI optimistic row', () => {
  const result = decodeSendAck(ack(), decoded)
  assert.equal(result.rejected, false)
  assert.match(result.serverMessageIDHash, /^[0-9a-f]{64}$/)
  assert.equal(result.sentAt, 1792454400000)
  assert.equal(decodeSendAck(ack(), null), null)
  assert.equal(decodeSendAck(ack({}, { msgIncr: 'other-request' }), decoded), null)
  assert.equal(decodeSendAck(ack({}, { reqIdentifier: 2001 }), decoded), null)
  assert.equal(decodeSendAck(ack({ clientMsgID: 'foreign-client' }), decoded).rejected, true)
  assert.equal(decodeSendAck(ack({ serverMsgID: '' }), decoded).rejected, true)
  assert.equal(decodeSendAck(ack({ sendTime: 0 }), decoded).rejected, true)
  assert.deepEqual(decodeSendAck(ack({}, { errCode: 1002 }), decoded), { rejected: true, code: 1002 })
})

test('optimistic row may temporarily lack receiver or sender, but never counts as delivered', () => {
  for (const row of [
    { status: 1 }, { status: 1, sendID: accounts.receiver.userID },
    { status: 1, recvID: accounts.sender.userID },
    { status: 1, sendID: accounts.receiver.userID, recvID: accounts.sender.userID },
  ]) assert.equal(validateSentRow(row), false)
})

test('nonempty wrong identity fails even while pending; success requires full exact identities', () => {
  for (const status of [1, 2]) for (const identity of [{ sendID: 'foreign' }, { recvID: 'foreign' }, { groupID: 'foreign' }]) {
    assert.throws(() => validateSentRow({ status, ...identity }), /SENT_ROW_OWNER_MISMATCH/)
  }
  for (const row of [{ status: 2 }, { status: 2, sendID: accounts.receiver.userID }, { status: 2, recvID: accounts.sender.userID }]) assert.throws(() => validateSentRow(row), /SUCCESS_ROW_OWNER_INCOMPLETE/)
  assert.equal(validateSentRow({ status: 2, sendID: accounts.receiver.userID, recvID: accounts.sender.userID }), true)
  assert.throws(() => validateSentRow({ status: 3 }), /FIRST_SEND_FAILED_NO_RETRY/)
})

test('HTTP writes stay denied including message alternate API, uploads, group edits and logout', () => {
  for (const route of ['/msg/send_msg', '/group/create_group', '/group/quit_group', '/conversation/set_conversations', '/object/initiate_multipart_upload', '/front/api/logout']) assert.equal(allowedHttp({ url: `http://127.0.0.1:5173${route}`, method: 'POST', body: {} }), false)
})

test('runner requires both explicit opt-ins and performs a single UI click, never direct SDK send', () => {
  const code = readFileSync(new URL('./mobile-notification-sender.mjs', import.meta.url), 'utf8')
  assert.match(code, /LINKX_REAL_STAGING_TEST === '1' && process\.env\.LINKX_QA_NOTIFICATION_SEND === '1'/)
  assert.match(code, /flag: 'wx'/)
  assert.equal((code.match(/page\.locator\('\.composer \.send-button'\)\.click\(\)/g) || []).length, 1)
  assert.doesNotMatch(code, /\.sendMessage\(|\.sendText\(|name: '重试'/)
  assert.match(code, /notificationDeliveryVerified: false/)
})
