import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { parse } from '@babel/parser'

const source = readFileSync(new URL('../pages/conversation/chat/index.vue', import.meta.url), 'utf8')
const script = source.match(/<script setup>([\s\S]*?)<\/script>/)?.[1]
const ast = parse(script, { sourceType: 'module' })
const slice = (node) => { assert.ok(node); return script.slice(node.start, node.end) }
const functions = ['openVideo', 'clearVideoPreviewLoading', 'resetVideoPreviewNavigation'].map((name) => slice(ast.program.body.find((node) => node.type === 'FunctionDeclaration' && node.id.name === name))).join('\n')
const state = ast.program.body.filter((node) => node.type === 'VariableDeclaration' && node.declarations.length === 1 && /^videoPreview/.test(node.declarations[0].id.name)).map(slice).join('\n')
function hook(name) { return slice(ast.program.body.find((node) => node.type === 'ExpressionStatement' && node.expression.type === 'CallExpression' && node.expression.callee.name === name)?.expression.arguments[0]) }

function harness({ ios = true, readable = true, delayed = false, cacheError = false } = {}) {
  let owner = 'fixture-owner', session = 'fixture-session', resolveCache, navigation
  const logs = [], toasts = [], downloads = [], actions = []
  const currentConversation = { value: { conversationID: 'fixture-chat' } }
  const deps = {
    currentConversation, getIMUserID: () => owner, getAuthSessionID: () => session,
    videoRemoteURL: (msg) => msg.videoElem?.videoUrl || '', resolveMediaURL: (url) => url,
    isIOSVideoRuntime: () => ios, isRemoteAttachmentURL: (url) => /^https?:/.test(url),
    videoFileName: () => 'fixture.mp4', isLocalFileURL: (url) => /^_doc\//.test(url),
    isExistingLocalFile: async () => readable,
    ensurePersistentAttachment: (kind, url, name) => {
      downloads.push({ kind, url, name })
      if (delayed) return new Promise((resolve) => { resolveCache = resolve })
      return cacheError ? Promise.reject(new Error('cache fixture')) : Promise.resolve('_doc/current-cache.mp4')
    },
    isResourceSending: (msg) => msg.status === 1, videoLocalPath: (msg) => msg.videoElem?.videoPath,
    videoPosterURL: () => 'https://media.example.test/海报.png',
    beginQuote: (msg) => actions.push(['quote', msg.clientMsgID]), forwardMessage: (msg) => actions.push(['forward', msg.clientMsgID]),
    favoriteMessage: (msg) => actions.push(['favorite', msg.clientMsgID]), saveVideoToAlbum: (msg, url) => actions.push(['save', msg.clientMsgID, url]),
    uni: { showLoading: () => logs.push('loading'), hideLoading: () => logs.push('hide-loading'), showToast: (value) => toasts.push(value), navigateTo: (options) => { logs.push('navigate'); navigation = options } },
    console: { warn() {} }, conversationStore: { setChatViewActive() {} }, loadCurrentGroupContext() {},
    logChatMediaFailure() {},
    resetVoiceRecorder() {}, cleanupVoicePlayback() {}, cachedAttachmentPaths: { value: {} }, resetMessageGesture() {}, markConversationMessageAsRead() {}, messageStore: { resetMessageState() {} },
  }
  const api = new Function('env', `const {${Object.keys(deps).join(',')}} = env;\n${state}\n${functions}\nreturn {openVideo, show:${hook('onShow')}, hide:${hook('onHide')}, unload:${hook('onUnload')}};`)(deps)
  return { api, logs, toasts, downloads, actions, currentConversation, setOwner: (value) => { owner = value }, setSession: (value) => { session = value }, resolveCache: (value = '_doc/current-cache.mp4') => resolveCache(value), get pendingCacheResolve() { return resolveCache }, get navigation() { return navigation } }
}
const message = { clientMsgID: 'fixture-video', status: 2, videoElem: { videoUrl: 'https://media.example.test/video.mp4', videoPath: '_doc/sender-old-install.mp4' } }
const settle = async () => { for (let index = 0; index < 6; index++) await Promise.resolve() }
let cases = 0
async function test(name, run) { await run(); cases++; console.log(`  PASS chat video: ${name}`) }
await test('duplicate taps single-flight the download and navigate exactly once', async () => {
  const h = harness({ delayed: true }); const first = h.api.openVideo(message); await h.api.openVideo(message)
  assert.equal(h.downloads.length, 1); h.resolveCache(); await settle()
  assert.equal(h.logs.filter((value) => value === 'navigate').length, 1)
  await h.api.openVideo(message); h.navigation.success({}); await first
  await h.api.openVideo(message); assert.equal(h.downloads.length, 1)
})
await test('navigation stays awaited and returning to chat permits another video', async () => {
  const h = harness(); let done = false; const first = h.api.openVideo(message).then(() => { done = true }); await settle()
  assert.equal(done, false); h.api.hide(); h.navigation.success({}); await first
  h.api.show(); const second = h.api.openVideo(message); await settle(); h.navigation.success({}); await second
  assert.equal(h.downloads.length, 2)
})
await test('failed navigation releases the lock and gives Chinese feedback', async () => {
  const h = harness(); const first = h.api.openVideo(message); await settle(); h.navigation.fail(new Error('fixture navigation')); await first
  assert.equal(h.toasts.at(-1).title, '无法打开视频')
  const second = h.api.openVideo(message); await settle(); h.navigation.success({}); await second; assert.equal(h.downloads.length, 2)
})
await test('hide or unload during a download cannot open a late preview', async () => {
  for (const lifecycle of ['hide', 'unload']) {
    const h = harness({ delayed: true }); const pending = h.api.openVideo(message); h.api[lifecycle](); h.resolveCache(); await pending
    assert.equal(h.navigation, undefined); assert.equal(h.toasts.length, 0); assert.equal(h.logs.filter((value) => value === 'hide-loading').length, 1)
  }
})
await test('owner/session/conversation changes invalidate downloaded results', async () => {
  for (const change of [(h) => h.setOwner('other-owner'), (h) => h.setSession('new-session'), (h) => { h.currentConversation.value = { conversationID: 'other-chat' } }]) {
    const h = harness({ delayed: true }); const pending = h.api.openVideo(message); change(h); h.resolveCache(); await pending
    assert.equal(h.navigation, undefined); assert.equal(h.toasts.length, 0)
  }
})
await test('playback uses verified current cache, never historical sender sandbox', async () => {
  const h = harness(); const pending = h.api.openVideo(message); await settle()
  const params = new URLSearchParams(h.navigation.url.split('?')[1]); assert.equal(params.get('url'), '_doc/current-cache.mp4')
  assert.equal(params.get('poster'), 'https://media.example.test/海报.png'); assert.equal(params.has('fullscreen'), false)
  assert.equal(h.downloads[0].url, message.videoElem.videoUrl); h.navigation.success({}); await pending
})
await test('unreadable iOS cache fails clearly and does not reuse a sender path', async () => {
  const h = harness({ readable: false }); await h.api.openVideo(message)
  assert.equal(h.navigation, undefined); assert.equal(h.toasts.at(-1).title, '历史视频缓存失败，请重试')
})
await test('historical local-only message is rejected, verified pending local message is allowed', async () => {
  const old = { ...message, videoElem: { videoPath: '_doc/sender-old.mp4' } }
  const h = harness(); await h.api.openVideo(old); assert.equal(h.navigation, undefined)
  const pending = h.api.openVideo({ ...old, status: 1, localMediaPath: '_doc/current-outgoing.mp4' }); await settle()
  assert.equal(new URLSearchParams(h.navigation.url.split('?')[1]).get('url'), '_doc/current-outgoing.mp4')
  h.navigation.success({}); await pending
})
await test('Android/H5 download errors are visible and permit explicit retry', async () => {
  const h = harness({ ios: false, cacheError: true }); await h.api.openVideo(message); await h.api.openVideo(message)
  assert.equal(h.downloads.length, 2); assert.equal(h.navigation, undefined); assert.ok(h.toasts.every((value) => value.title === '视频下载失败'))
})
await test('preview actions and event payloads are isolated from a changed account', async () => {
  const h = harness(); const pending = h.api.openVideo(message); await settle(); const sent = []
  h.navigation.success({ eventChannel: { emit: (...args) => sent.push(args) } }); await pending
  assert.equal(sent[0][0], 'videoPreviewMessage'); assert.deepEqual(sent[0][1].message, message)
  h.navigation.events.videoAction({ action: 'quote' }); assert.deepEqual(h.actions, [['quote', 'fixture-video']])
  h.setOwner('other-owner'); h.navigation.events.videoAction({ action: 'forward' }); assert.equal(h.actions.length, 1)
})
await test('a detached event channel cannot throw out of native navigation completion', async () => {
  const h = harness(); const pending = h.api.openVideo(message); await settle()
  assert.doesNotThrow(() => h.navigation.success({ eventChannel: { emit() { throw new Error('detached fixture') } } }))
  await pending; h.api.show()
  const next = h.api.openVideo(message); await settle(); h.navigation.success({}); await next
  assert.equal(h.downloads.length, 2)
})
await test('an old download completion cannot hide a newer operation loading state', async () => {
  const h = harness({ delayed: true }); const first = h.api.openVideo(message); const oldResolve = h.pendingCacheResolve
  h.api.hide(); h.api.show()
  const second = h.api.openVideo(message); assert.equal(h.logs.filter((value) => value === 'hide-loading').length, 1)
  oldResolve('_doc/old-operation.mp4'); await first
  assert.equal(h.logs.filter((value) => value === 'hide-loading').length, 1); assert.equal(h.navigation, undefined)
  h.resolveCache(); await settle(); h.navigation.success({}); await second
  assert.equal(h.logs.filter((value) => value === 'hide-loading').length, 2)
})
await test('media diagnostics discard raw URLs, sandbox paths and native error objects', () => {
  const body = slice(ast.program.body.find((node) => node.type === 'FunctionDeclaration' && node.id.name === 'logChatMediaFailure'))
  const diagnostics = []
  const log = new Function('logIMError', `${body}; return logChatMediaFailure`)((...args) => diagnostics.push(args))
  log('fixture', { code: 401, message: 'https://media.example.test/a?secret=SYNTHETIC', path: '_doc/private.mp4' })
  log('fixture', { code: 'SYNTHETIC_PRIVATE_VALUE', errMsg: 'signed-url' })
  assert.deepEqual(diagnostics, [['fixture', { errCode: 401, message: '媒体操作失败' }], ['fixture', { errCode: -1, message: '媒体操作失败' }]])
  assert.doesNotMatch(source, /console\.(?:log|warn|error)\s*\(/)
})
console.log(`Chat real-source video navigation: ${cases} groups PASS (offline; device playback not accepted)`)
