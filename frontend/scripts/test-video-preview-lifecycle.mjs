import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { parse } from '@babel/parser'

const source = readFileSync(new URL('../pages/conversation/videoPreview/index.vue', import.meta.url), 'utf8')
const script = source.match(/<script setup>([\s\S]*?)<\/script>/)?.[1]
assert.ok(script, 'Real video preview setup script must be present')
const ast = parse(script, { sourceType: 'module' })
const executable = ast.program.body.filter((node) => node.type !== 'ImportDeclaration')
  .map((node) => script.slice(node.start, node.end)).join('\n')

// Execute the product setup and lifecycle callbacks. Native navigation/media are
// spies only: this does not open a player, acquire a device or access a server.
function mount({ pageCount = 2, info = { platform: 'ios', statusBarHeight: 20, screenHeight: 844, safeArea: { top: 47, bottom: 810 }, safeAreaInsets: { bottom: 34 } }, stopThrows = false, hasChannel = true } = {}) {
  const events = [], warnings = [], toasts = [], style = [], handlers = {}
  let load, unload, navigation, switchTab
  const channel = { on: (name, fn) => { handlers[name] = fn }, emit: (name, value) => events.push({ name, value }) }
  const pages = Array.from({ length: pageCount }, () => ({ getOpenerEventChannel: () => hasChannel ? channel : null }))
  const uni = {
    getSystemInfoSync: () => info,
    createVideoContext: (id) => { assert.equal(id, 'chat-video-preview-player'); return { stop: () => { events.push('stop'); if (stopThrows) throw new Error('detached native layer') } } },
    navigateBack: (options) => { events.push('back'); navigation = options },
    switchTab: (options) => { events.push('switch'); switchTab = options },
    reLaunch: (options) => events.push({ relaunch: options.url }),
    showToast: (options) => toasts.push(options),
  }
  const api = new Function('ref', 'computed', 'onLoad', 'onUnload', 'uni', 'getCurrentPages', 'plus', 'console', `${executable}\nreturn { goBack, handleVideoError, decodeQueryValue, emitVideoAction, showMoreActions, selectMoreAction, videoURL, posterURL, headerHeight, actionBarHeight, showMoreSheet };`)(
    (value) => ({ value }), (read) => ({ get value() { return read() } }),
    (fn) => { load = fn }, (fn) => { unload = fn }, uni, () => pages,
    { webview: { currentWebview: () => ({ setStyle: (value) => style.push(value) }) } },
    { warn: (...args) => warnings.push(args) },
  )
  return { api, events, warnings, toasts, style, handlers, load, unload, get navigation() { return navigation }, get switchTab() { return switchTab } }
}

let cases = 0
function test(name, run) { run(); cases++; console.log(`  PASS video preview: ${name}`) }
test('decoded URL, poster and iOS safe-area header/bottom remain outside playback', () => {
  const h = mount(); h.load({ url: encodeURIComponent('https://media.example.test/a b.mp4?x=1'), poster: encodeURIComponent('https://media.example.test/poster.png') })
  assert.equal(h.api.videoURL.value, 'https://media.example.test/a b.mp4?x=1')
  assert.equal(h.api.posterURL.value, 'https://media.example.test/poster.png')
  assert.equal(h.api.headerHeight.value, 103); assert.equal(h.api.actionBarHeight.value, 88)
  assert.deepEqual(h.style, [{ background: '#000000' }]); assert.deepEqual(h.events, [])
})
test('empty/malformed encoded input does not crash loading', () => {
  const h = mount(); h.load({ url: '%E0%A4%A' })
  assert.equal(h.api.videoURL.value, '%E0%A4%A'); assert.equal(h.api.posterURL.value, '')
  assert.equal(h.api.decodeQueryValue(null), '')
})
test('return stops media before navigating and debounces until navigation completes', () => {
  const h = mount(); h.api.goBack(); h.api.goBack()
  assert.deepEqual(h.events, ['stop', 'back']); assert.equal(h.navigation.delta, 1)
  h.navigation.success(); h.api.goBack(); assert.deepEqual(h.events, ['stop', 'back', 'stop', 'back'])
})
test('native layer stop failure cannot trap the user', () => {
  const h = mount({ stopThrows: true }); assert.doesNotThrow(() => h.api.goBack())
  assert.deepEqual(h.events, ['stop', 'back'])
})
test('direct preview entry returns to conversations without popping a nonexistent page', () => {
  const h = mount({ pageCount: 1 }); h.api.goBack()
  assert.deepEqual(h.events, ['stop', 'switch']); assert.equal(h.switchTab.url, '/pages/conversation/list/index')
})
test('failed pop uses the conversation tab and failed tab switch has a relaunch fallback', () => {
  const h = mount(); h.api.goBack(); h.navigation.fail(new Error('route gone'))
  assert.deepEqual(h.events, ['stop', 'back', 'switch']); h.switchTab.fail()
  assert.deepEqual(h.events.at(-1), { relaunch: '/pages/conversation/list/index' })
})
test('native hardware page pop/unload stops media without navigating a second time', () => {
  const h = mount(); h.unload(); assert.deepEqual(h.events, ['stop'])
  assert.doesNotThrow(() => mount({ stopThrows: true }).unload())
})
test('playback errors retain diagnostics and show a Chinese user-facing failure', () => {
  const h = mount(); h.load({ url: 'https://media.example.test/video.mp4' })
  const error = { detail: { errMsg: 'fixture decoder failure' } }; h.api.handleVideoError(error)
  assert.deepEqual(h.toasts, [{ title: '视频播放失败', icon: 'none' }])
  assert.equal(h.warnings[0][1], error); assert.equal(h.warnings[0][2].url, h.api.videoURL.value)
})
test('missing message context cannot issue an action', () => {
  const h = mount({ hasChannel: false }); h.load(); h.api.showMoreActions(); h.api.emitVideoAction('forward')
  assert.equal(h.api.showMoreSheet.value, false); assert.deepEqual(h.events, [])
  assert.equal(h.toasts.length, 2); assert.ok(h.toasts.every((toast) => toast.title === '消息信息不可用'))
})
test('valid context forwards actions, closes the sheet and returns only for quote', () => {
  const h = mount(); h.load(); h.handlers.videoPreviewMessage({ message: { clientMsgID: 'synthetic-video' } })
  h.api.showMoreActions(); assert.equal(h.api.showMoreSheet.value, true)
  h.api.selectMoreAction('forward'); assert.equal(h.api.showMoreSheet.value, false)
  assert.deepEqual(h.events, [{ name: 'videoAction', value: { action: 'forward', url: '' } }])
  h.api.emitVideoAction('quote'); assert.deepEqual(h.events.slice(-2), ['stop', 'back'])
})
console.log(`Video preview real-source lifecycle: ${cases} groups PASS (offline; native rendering not accepted)`)
