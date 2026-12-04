import assert from 'node:assert/strict'
import path from 'node:path'
import test from 'node:test'
import { accounts, origins, allowedHost, allowedDownload, allowedSocket, allowedClientFrame, allowedHttp, validateManifest } from './mobile-receiver.mjs'

const run = '20261020-1792454400000', text = `LINKX-QA-${run}`
const fixture = bytes => ({ name: `${text}-${bytes}.bin`, bytes, sha256: 'a'.repeat(64), path: path.resolve('offline-never-read.bin') })
const manifest = () => ({ run, text, files: [fixture(1024), fixture(262144)] })
const validate = value => validateManifest(value, { verifyLocalFiles: false })

test('pure guard import neither logs in nor starts a browser; exact manifest accepted', () => {
  assert.deepEqual(validate(manifest()), manifest())
  assert.deepEqual(validate({ run, text, files: [] }), { run, text, files: [] })
})

test('unrelated run names, bodies, sizes, duplicate files and arbitrary paths fail closed', () => {
  for (const value of [
    { ...manifest(), run: '../private' }, { ...manifest(), text: 'customer text' },
    { ...manifest(), files: [fixture(1024)] },
    { ...manifest(), files: [fixture(1024), fixture(1024)] },
    { ...manifest(), files: [fixture(1024), fixture(104857600)] },
    { ...manifest(), files: [{ ...fixture(1024), name: '../../private.bin' }, fixture(262144)] },
    { ...manifest(), files: [{ ...fixture(1024), path: 'relative.bin' }, fixture(262144)] },
    { ...manifest(), files: [{ ...fixture(1024), sha256: 'unknown' }, fixture(262144)] },
  ]) assert.throws(() => validate(value))
})

test('default manifest validation checks real file presence, not just declared SHA', () => {
  assert.throws(() => validateManifest(manifest()))
})

test('bounded large-file fixtures accept only the explicit 1 MiB and 10 MiB sizes', () => {
  const large = { run, text, files: [fixture(1048576), fixture(10485760)] }
  assert.deepEqual(validate(large), large)
  for (const bytes of [0, -1, 1048577, 10485761, 1073741824]) {
    assert.throws(() => validate({ run, text, files: [fixture(1024), fixture(bytes)] }))
  }
})

test('only exact local/test/COS origins are trusted; no wildcard cloud or production', () => {
  for (const value of Object.values(origins)) assert.equal(allowedHost(`${value}/path?temporary=not-logged`), true)
  for (const value of ['https://app.linkx.buzz/', 'https://test.linkx.buzz.attacker.invalid/', 'https://user@test.linkx.buzz/', 'http://test.linkx.buzz/', 'https://test.linkx.buzz:444/', 'https://another.cos.ap-guangzhou.myqcloud.com/']) assert.equal(allowedHost(value), false)
})

test('file redirects must remain COS or existing first-party object resources', () => {
  assert.equal(allowedDownload(`${origins.storage}/synthetic.bin?signature=not-logged`), true)
  assert.equal(allowedDownload(`${origins.staging}/object/file`), true)
  assert.equal(allowedDownload(`${origins.local}/uploads/file`), true)
  assert.equal(allowedDownload(`${origins.staging}/front/api/logout`), false)
  assert.equal(allowedDownload('https://attacker.invalid/object/file'), false)
})

test('only dedicated B can submit a single login; read RPCs retained and writes denied', () => {
  const post = (route, body) => allowedHttp({ url: `${origins.local}${route}`, method: 'POST', body })
  assert.equal(post('/front/api/login', { account: accounts.receiver.account }), true)
  assert.equal(post('/front/api/login', { account: accounts.sender.account }), false)
  for (const route of ['/group/get_groups_info', '/jssdk/get_conversations', '/msg/get_conversations_has_read_and_max_seq', '/conversation/get_incremental_conversations']) assert.equal(post(route, {}), true)
  for (const route of ['/msg/send_msg', '/group/create_group', '/group/quit_group', '/msg/delete_msgs', '/msg/user_clear_all_msg', '/msg/clear_conversation_msg', '/conversation/set_conversations', '/object/initiate_multipart_upload', '/front/api/live/create']) assert.equal(post(route, {}), false)
  assert.equal(allowedHttp({ url: `${origins.storage}/file`, method: 'PUT' }), false)
  assert.equal(allowedHttp({ url: 'blob:http://127.0.0.1:5173/local-worker', method: 'GET' }), true)
  assert.equal(allowedHttp({ url: 'blob:https://foreign.invalid/worker', method: 'GET' }), false)
  assert.equal(allowedHttp({ url: 'data:image/png;base64,AA==', method: 'GET' }), true)
})

test('normal UI read receipt is scoped only to B and the dedicated A conversation', () => {
  const conversationID = `si_${[accounts.sender.userID, accounts.receiver.userID].sort().join('_')}`
  const post = body => allowedHttp({ url: `${origins.local}/msg/mark_conversation_as_read`, method: 'POST', body })
  assert.equal(post({ userID: accounts.receiver.userID, conversationID }), true)
  assert.equal(post({ userID: accounts.sender.userID, conversationID }), false)
  assert.equal(post({ userID: accounts.receiver.userID, conversationID: 'foreign' }), false)
})

test('unknown socket hosts, ports and paths cannot receive token-bearing connections', () => {
  for (const value of ['wss://test.linkx.buzz/ws?token=not-logged', 'ws://127.0.0.1:5173/?token=vite', 'ws://127.0.0.1:5173/realtime/ws']) assert.equal(allowedSocket(value), true)
  for (const value of ['wss://app.linkx.buzz/ws', 'wss://test.linkx.buzz:444/ws', 'wss://test.linkx.buzz/unknown', 'ws://test.linkx.buzz/ws', 'wss://user@test.linkx.buzz/ws']) assert.equal(allowedSocket(value), false)
})

test('real sync frames are forwarded unchanged but all chat and signal sends are blocked', () => {
  const url = 'wss://test.linkx.buzz/ws'
  for (const reqIdentifier of [1001, 1002, 1005, 1006, 2004, 2005]) assert.equal(allowedClientFrame(url, Buffer.from(JSON.stringify({ reqIdentifier, sendID: accounts.receiver.userID }))), true)
  for (const reqIdentifier of [1003, 1004, 9999]) assert.equal(allowedClientFrame(url, JSON.stringify({ reqIdentifier, sendID: accounts.receiver.userID })), false)
  assert.equal(allowedClientFrame(url, JSON.stringify({ reqIdentifier: 1001, sendID: accounts.sender.userID })), false)
  assert.equal(allowedClientFrame(url, JSON.stringify({ type: 'ping' })), true)
  assert.equal(allowedClientFrame(url, 'invalid-private-frame'), false)
})

test('system realtime is read-only auth/subscription/resync, never arbitrary commands', () => {
  const url = 'ws://127.0.0.1:5173/realtime/ws'
  for (const type of ['auth', 'subscribe', 'unsubscribe', 'resync', 'ping']) assert.equal(allowedClientFrame(url, JSON.stringify({ type })), true)
  assert.equal(allowedClientFrame(url, JSON.stringify({ type: 'send', text: 'not permitted' })), false)
})
