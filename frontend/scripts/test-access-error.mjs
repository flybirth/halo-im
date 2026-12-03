import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

const source = readFileSync(new URL('../utils/accessError.js', import.meta.url), 'utf8')
const { accessErrorKey, accessErrorMessage, localCallAccessDenied } = await import(`data:text/javascript;base64,${Buffer.from(source).toString('base64')}`)
let passed = 0
function test(name, run) { run(); passed += 1; console.log(`PASS ${name}`) }

test('maps server msg_key to the desktop Chinese copy', () => {
  assert.equal(accessErrorMessage({ msgKey: 'group.not_member' }), '你已不在这个群聊中')
  assert.equal(accessErrorMessage({ msg_key: 'call.not_friends' }), '只能与好友通话')
  assert.equal(accessErrorMessage({ data: { msg_key: 'call.blocked' } }), '无法与该用户通话')
  assert.equal(accessErrorMessage({ msgKey: 'call.official_service_disabled' }), '官方客服不支持语音或视频通话')
  assert.equal(accessErrorMessage({ msgKey: 'group.not_found' }), '群聊不存在或已解散')
})

test('maps backend Chinese and English envelopes without echoing unknown text', () => {
  assert.equal(accessErrorKey({ message: '你不是该群成员' }), 'group.not_member')
  assert.equal(accessErrorMessage({ message: 'You are not a member of this group' }), '你已不在这个群聊中')
  assert.equal(accessErrorMessage({ errMsg: 'You can only call friends' }), '只能与好友通话')
  assert.equal(accessErrorMessage('Unable to call this user'), '无法与该用户通话')
  assert.equal(accessErrorMessage({ message: 'Official customer service does not support voice or video calls' }), '官方客服不支持语音或视频通话')
  assert.equal(accessErrorMessage({ message: 'network timeout' }), '')
})

test('local call gate denies official, blocked and loaded non-friends', () => {
  const friends = [{ friendUserID: 'alice' }, { userID: 'bob' }]
  const blackList = [{ userID: 'blocked' }]
  assert.equal(localCallAccessDenied('cs', { official: true, friendList: friends }), '官方客服不支持语音或视频通话')
  assert.equal(localCallAccessDenied('blocked', { friendList: friends, blackList }), '无法与该用户通话')
  assert.equal(localCallAccessDenied('stranger', { friendList: friends, blackList }), '只能与好友通话')
  assert.equal(localCallAccessDenied('alice', { friendList: friends, blackList }), '')
})

test('empty friend roster stays unknown so a loading list cannot hide calling', () => {
  assert.equal(localCallAccessDenied('alice', { friendList: [], blackList: [] }), '')
  assert.equal(localCallAccessDenied('alice'), '')
  assert.equal(localCallAccessDenied(''), '只能与好友通话')
})

console.log(`accessError ${passed} tests: PASS`)
