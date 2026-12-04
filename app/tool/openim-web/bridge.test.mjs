import assert from 'node:assert/strict'
import { EventEmitter } from 'node:events'
import test from 'node:test'
import { createBridge } from './bridge.mjs'

const success = data => ({ errCode: 0, data })

function fixture(options = {}) {
  const sdk = new EventEmitter()
  const output = []
  const events = new Proxy({}, { get: (_, name) => name })
  const request = createBridge({
    makeSdk: () => sdk,
    events,
    loggedOut: 1,
    emit: event => output.push(event),
    ...options,
  })
  const call = async (method, args = {}) => JSON.parse(await request(method, JSON.stringify(args)))
  sdk.logout = async () => success(null)
  return { sdk, call, output }
}

test('login waits for the gateway and uses the selected line', async () => {
  const { sdk, call, output } = fixture()
  const line = { apiAddr: 'https://im.example', wsAddr: 'wss://im.example/ws', platformID: 5 }
  await call('initSDK', line)
  let options
  sdk.login = async params => {
    options = params
    return success(null)
  }
  sdk.getSelfUserInfo = async () => success({ userID: 'alice' })
  let done = false
  const login = call('login', { userID: 'alice', token: 'test' }).then(result => {
    done = true
    return result
  })
  await new Promise(resolve => setImmediate(resolve))
  assert.equal(done, false)
  assert.deepEqual(options, { ...line, userID: 'alice', token: 'test', logLevel: 4 })
  sdk.emit('OnConnectSuccess', {})
  assert.equal((await login).ok, true)
  assert.deepEqual(JSON.parse((await call('getSelfUserInfo')).value), { userID: 'alice' })
  assert.equal(output[0].arguments.type, 'onConnectSuccess')
})

test('conversation sync, history, send and batched receive use the Flutter ABI', async () => {
  const { sdk, call, output } = fixture()
  const message = {
    clientMsgID: 'm1', contentType: 101, textElem: { content: 'hello' },
    senderNickname: '', senderFaceUrl: '',
  }
  const conversation = { conversationID: 'si_alice_bob', unreadCount: 1 }
  sdk.login = async () => {
    sdk.emit('OnConnectSuccess', {})
    return success(null)
  }
  await call('login', { userID: 'alice', token: 'test' })
  sdk.getConversationListSplit = async params => {
    assert.deepEqual(params, { offset: 0, count: 40 })
    return success([conversation])
  }
  sdk.getAdvancedHistoryMessageList = async () => success({ isEnd: true, messageList: [message] })
  sdk.createTextMessage = async text => {
    assert.equal(text, 'hello')
    return success(message)
  }
  sdk.sendMessage = async params => {
    assert.equal(params.recvID, 'bob')
    assert.deepEqual(params.message, message)
    return success(message)
  }
  sdk.emit('OnSyncServerFinish', {})
  sdk.emit('OnNewConversation', { data: [conversation] })
  sdk.emit('OnRecvNewMessages', { data: [message] })
  assert.equal(output[1].arguments.type, 'onSyncServerFinish')
  assert.deepEqual(JSON.parse(output[2].arguments.data), [conversation])
  assert.deepEqual(JSON.parse(output[3].arguments.data.message), message)
  assert.deepEqual(JSON.parse((await call('getConversationListSplit', { offset: 0, count: 40 })).value), [conversation])
  assert.deepEqual(JSON.parse((await call('getAdvancedHistoryMessageList')).value).messageList, [message])
  const draft = JSON.parse((await call('createTextMessage', { text: 'hello' })).value)
  assert.deepEqual(JSON.parse((await call('sendMessage', { userID: 'bob', message: draft })).value), message)

  sdk.emit('OnConnecting', {})
  sdk.emit('OnConnectSuccess', {})
  sdk.emit('OnSyncServerFinish', {})
  assert.deepEqual(output.slice(-3).map(event => event.arguments.type), [
    'onConnecting', 'onConnectSuccess', 'onSyncServerFinish',
  ])
  await call('logout')
  const count = output.length
  sdk.emit('OnRecvNewMessages', { data: [message] })
  assert.equal(output.length, count)
})

test('logout cancels a pending login and filters out old socket callbacks', async () => {
  const { sdk, call, output } = fixture()
  sdk.login = async () => success(null)
  const login = call('login', { userID: 'alice', token: 'test' })
  await call('logout')
  assert.deepEqual(await login, { ok: false, code: 'session_closed' })
  sdk.emit('OnConnectSuccess', {})
  assert.deepEqual(output, [])
  assert.deepEqual(await call('getLoginStatus'), { ok: true, value: 1 })
})

test('chat settings load the requested conversation and update only selected flags', async () => {
  const { sdk, call } = fixture()
  sdk.login = async () => {
    sdk.emit('OnConnectSuccess', {})
    return success(null)
  }
  await call('login', { userID: 'alice', token: 'test' })
  const chat = { conversationID: 'si_alice_bob', isPinned: true, recvMsgOpt: 2 }
  const other = { conversationID: 'sg_team' }
  const offsets = []
  sdk.getConversationListSplit = async ({ offset, count }) => {
    offsets.push(offset)
    return success(offset === 0
      ? [other, ...Array.from({ length: count - 1 }, (_, i) => ({ conversationID: `other-${i}` }))]
      : [chat])
  }
  const loaded = await call('getMultipleConversation', {
    conversationIDList: [chat.conversationID, other.conversationID],
  })
  assert.deepEqual(offsets, [0, 100])
  assert.deepEqual(JSON.parse(loaded.value), [chat, other])
  sdk.setConversation = async args => {
    assert.deepEqual(args, { conversationID: chat.conversationID, isPinned: false })
    return success(null)
  }
  assert.equal((await call('setConversation', {
    conversationID: chat.conversationID, req: { isPinned: false, recvMsgOpt: null },
  })).ok, true)
})

test('image send uses an uploaded URL and retries without uploading again', async () => {
  const preview = 'blob:https://im.example/fixture'
  const file = { name: 'fixture.png' }
  const picture = { url: preview, uuid: 'image', width: 16, height: 16 }
  const released = []
  const { sdk, call } = fixture({
    preparePicture: async path => {
      assert.equal(path, preview)
      return { file, picture, preview }
    },
    releasePreview: path => released.push(path),
  })
  sdk.login = async () => {
    sdk.emit('OnConnectSuccess', {})
    return success(null)
  }
  await call('login', { userID: 'alice', token: 'test' })
  sdk.createImageMessageByURL = async pictureElem =>
    success({ clientMsgID: 'img1', contentType: 102, pictureElem })
  let uploads = 0
  sdk.uploadFile = async request => {
    assert.equal(request.file, file)
    uploads++
    return success({ url: 'https://im.example/object/image.png' })
  }
  let sends = 0
  sdk.sendMessageNotOss = async params => {
    assert.equal(params.recvID, 'bob')
    assert.equal(params.message.clientMsgID, 'img1')
    assert.equal(params.message.pictureElem.sourcePath, '')
    assert.equal(params.message.pictureElem.snapshotPicture.url, 'https://im.example/object/image.png')
    if (++sends === 1) return { errCode: 10000 }
    return success({ ...params.message, status: 2 })
  }
  const created = await call('createImageMessageFromFullPath', { imagePath: preview })
  const message = JSON.parse(created.value)
  assert.equal(message.pictureElem.sourcePicture.url, preview)
  const args = { message, userID: 'bob' }
  assert.equal((await call('sendMessage', args)).ok, false)
  assert.deepEqual(released, [])
  const ack = await call('sendMessage', args)
  assert.equal(JSON.parse(ack.value).status, 2)
  assert.equal(uploads, 1)
  assert.deepEqual(released, [preview])
})
