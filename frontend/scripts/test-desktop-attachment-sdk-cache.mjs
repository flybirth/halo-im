import assert from 'node:assert/strict'

// Exercise the installed SDK's actual ByFile cache/queue without SDK login,
// sockets, HTTP, real files, users or uploads. All transport exits are blocked.
globalThis.fetch = async () => { throw new Error('Offline fixture forbids network') }
globalThis.WebSocket = class { constructor() { throw new Error('Offline fixture forbids sockets') } }
globalThis.window = {}
let exitCode = 0
try {
  const { getSDK, LoginStatus } = await import('@openim/client-sdk')
  const sdk = getSDK()
  sdk.loginStatus = LoginStatus.Logged
  sdk.userID = 'synthetic-owner'
  sdk.platform = 5
  sdk.userTrigger.cache.getSelfUserInfo = () => ({ userID: 'synthetic-owner', nickname: '离线合成' })
  sdk.messageTrigger.getOneConversationAndTryChange = async () => ({ conversationID: 'synthetic-conversation' })
  sdk.messageTrigger.setTriggeredConversationEvent = () => {}
  sdk.messageTrigger.cache.updateCachedMaxReadSeq = () => {}
  let uploads = 0, wires = 0
  sdk.internalUploadFile = async () => { uploads++; return { error: new Error('synthetic interrupted upload') } }
  sdk.sendReqWaitResp = async () => { wires++; return { serverMsgID: 'synthetic-server', sendTime: 100 } }
  const file = new File(['synthetic bytes'], 'offline.txt', { type: 'text/plain' })
  const params = () => ({ uuid: 'synthetic-file-uuid', filePath: 'blob:synthetic', fileName: file.name, fileSize: file.size, sourceUrl: '', fileType: file.type, file })
  const original = (await sdk.createFileMessageByFile(params())).data
  const send = () => sdk.sendMessage({ recvID: 'synthetic-peer', groupID: '', message: original }).catch(error => error)
  const first = await send()
  assert.notEqual(first.errCode, 0); assert.match(first.errMsg, /Upload file failed/)
  const second = await send()
  assert.notEqual(second.errCode, 0); assert.match(second.errMsg, /Can not find target file/)
  assert.equal(uploads, 1); assert.equal(wires, 0)
  const recreated = await sdk.createFileMessageByFile(params())
  assert.equal(recreated.errCode, 0)
  sdk.internalUploadFile = async received => { uploads++; assert.equal(received, file); return { url: 'https://synthetic.invalid/file' } }
  const success = await send()
  assert.equal(success.errCode, 0); assert.equal(success.data.clientMsgID, original.clientMsgID)
  assert.equal(success.data.fileElem.sourceUrl, 'https://synthetic.invalid/file')
  assert.equal(uploads, 2); assert.equal(wires, 1)
  console.log('PASS installed SDK cache: failed upload consumes File; ByFile restores same UUID; explicit original-ID retry sends once (offline).')
  const forwarded = (await sdk.createForwardMessage(success.data)).data
  const uploadAgain = await sdk.sendMessage({recvID:'synthetic-other',groupID:'',message:forwarded}).catch(error=>error)
  assert.match(uploadAgain.errMsg,/Can not find target file/)
  const forwardResult=await sdk.sendMessageNotOss({recvID:'synthetic-other',groupID:'',message:forwarded})
  assert.equal(forwardResult.errCode,0);assert.equal(forwardResult.data.clientMsgID,forwarded.clientMsgID)
  assert.equal(uploads,2);assert.equal(wires,2)
  console.log('PASS installed SDK remote attachment forwarding: sendMessage needs a local cache; sendMessageNotOss delivers existing remote URL with no upload (offline).')
} catch (error) { console.error(error); exitCode = 1 }
// The SDK owns maintenance intervals even without login; no process survives.
process.exit(exitCode)
