import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const load = async (name) => import(`data:text/javascript;base64,${Buffer.from(readFileSync(path.join(root, name), 'utf8')).toString('base64')}`)
const shell = await load('services/halo-shell.js')
const navigation = readFileSync(path.join(root, 'desktop/navigation.js'), 'utf8')
const app = readFileSync(path.join(root, 'App.vue'), 'utf8')
const runtime = readFileSync(path.join(root, 'services/halo-shell-runtime.js'), 'utf8')
const callStore = readFileSync(path.join(root, 'store/call.js'), 'utf8')
const conversationStore = readFileSync(path.join(root, 'store/conversation.js'), 'utf8')
const settings = readFileSync(path.join(root, 'pages/profile/settings/index.vue'), 'utf8')
const exit = readFileSync(path.join(root, 'utils/sessionExit.js'), 'utf8')

assert.equal(shell.isHaloShell({ href: 'https://app.haloim.top/?halo_shell=1#/pages/contact/index/index' }), true)
assert.equal(shell.isHaloShell({ href: 'https://app.haloim.top/#/pages/contact/index/index' }), false)
const memory = new Map()
const storage = { getItem: (key) => memory.get(key), setItem: (key, value) => memory.set(key, value) }
assert.equal(shell.rememberHaloShell({ href: 'https://app.haloim.top/?halo_shell=1' }, storage), true)
assert.equal(memory.get('HaloNativeShell'), '1')
assert.equal(shell.isHaloShell({ href: 'https://app.haloim.top/' }, storage), true)
assert.equal(shell.haloShellTabPath('discover'), '/pages/discover/index/index')
assert.equal(shell.haloShellTabPath('messages'), '/pages/conversation/list/index')
assert.equal(shell.classifyHaloShellUrl('/pages/conversation/chat/index'), 'openChat')
assert.equal(shell.classifyHaloShellUrl('/pages/call/index'), 'startCall')
assert.equal(shell.classifyHaloShellUrl('/pages/conversation/list/index'), 'messages')
assert.equal(shell.classifyHaloShellUrl('/pages/contact/index/index'), 'contact')
assert.equal(shell.classifyHaloShellUrl('/pages/login/index'), 'logout')
assert.equal(shell.classifyHaloShellUrl('/pages/contact/addContact/index'), '')
assert.equal(shell.haloShellShowsTabBar('messages'), true)
assert.equal(shell.haloShellShowsTabBar('openChat'), false)

const saved = []
const uni = {
  setStorageSync: (key, value) => saved.push([key, value]),
  $emit: (name) => saved.push(['emit', name]),
}
assert.equal(shell.applyHaloNativeSession({
  token: 'biz',
  im_token: 'im',
  user_id: 'user-a',
  refresh_token: 'refresh',
  session_id: 'sid',
  user_info: { nickname: '卡卡' },
}, uni), true)
assert.deepEqual(saved.slice(0, 6), [
  ['BusinessToken', 'biz'],
  ['IMToken', 'im'],
  ['IMUserID', 'user-a'],
  ['UserId', 'user-a'],
  ['RefreshToken', 'refresh'],
  ['AuthSessionId', 'sid'],
])

const posts = []
const fakeUni = {
  navigateTo(options) { this.opened = options.url },
  redirectTo(options) { this.opened = options.url },
  reLaunch(options) { this.opened = options.url },
  switchTab(options) { this.opened = options.url },
}
shell.rememberHaloConversation({ conversationID: 'si_user-b', userID: 'user-b', conversationType: 1, showName: '小小' })
shell.installHaloShellNavigation({ uni: fakeUni, post: (message) => posts.push(message) })
fakeUni.navigateTo({ url: '/pages/conversation/chat/index' })
assert.equal(fakeUni.opened, '/pages/conversation/chat/index')
assert.equal(posts[0].type, 'chrome')
assert.equal(posts[0].tabBar, false)
fakeUni.switchTab({ url: '/pages/conversation/list/index' })
assert.equal(fakeUni.opened, '/pages/conversation/list/index')
assert.equal(posts[1].type, 'nativeTab')
assert.equal(posts[1].tab, 'messages')
fakeUni.reLaunch({ url: '/pages/login/index' })
assert.equal(posts.find((message) => message.type === 'logout')?.type, 'logout')
fakeUni.navigateTo({ url: '/pages/profile/wallet/index' })
assert.equal(fakeUni.opened, '/pages/profile/wallet/index')

const contactIndex = readFileSync(path.join(root, 'pages/contact/index/index.vue'), 'utf8')
const phoneContacts = readFileSync(path.join(root, 'pages/contact/phoneContacts/index.vue'), 'utf8')
const pages = readFileSync(path.join(root, 'pages.json'), 'utf8')
assert.match(contactIndex, /goPhoneContacts\(\)/)
assert.match(contactIndex, /\/pages\/contact\/phoneContacts\/index/)
assert.match(pages, /pages\/contact\/phoneContacts\/index/)
assert.match(phoneContacts, /requestHaloPhoneContacts/)
assert.match(phoneContacts, /halo:phone-contacts/)
assert.match(phoneContacts, /requestHaloOpenSettings/)
assert.match(phoneContacts, /搜账号 \$\{account\} 加我/)

const previousHaloShell = globalThis.HaloShell
const previousSessionStorage = globalThis.sessionStorage
globalThis.sessionStorage = storage
const shellPosts = []
globalThis.HaloShell = { postMessage: (raw) => shellPosts.push(JSON.parse(raw)) }
assert.equal(shell.requestHaloPhoneContacts(), true)
assert.equal(shellPosts[0].type, 'phoneContacts')
assert.equal(shell.requestHaloOpenSettings(), true)
assert.equal(shellPosts[1].type, 'openSettings')
globalThis.HaloShell = previousHaloShell
globalThis.sessionStorage = previousSessionStorage

assert.match(navigation, /haloShellActive[\s\S]*halo_shell/, 'mobile layout must treat the native business shell as a phone WebView')
assert.match(app, /setupHaloShell\(\)/, 'H5 launch must install the native business shell')
assert.match(app, /ensureHaloNativeSession\(\)/, 'H5 launch must wait for injected native credentials')
assert.match(app, /if \(isHaloShell\(\)\) \{[\s\S]*?initContactData\(\)/, 'native shell must keep the current business tab instead of opening the leftover inbox')
assert.match(app, /nativeBusinessShell = isHaloShell\(\)[\s\S]*?setupPushClient/, 'native shell must not bind leftover H5 push')
assert.match(app, /bindHaloShellRuntime\(\)/, 'native shell must bind notice chat/call recovery into leftover H5')
assert.match(runtime, /halo:open-call/, 'incoming call notices must open leftover H5 call UI')
assert.match(runtime, /halo:open-chat/, 'message notices must open leftover H5 chat')
assert.doesNotMatch(callStore, /haloHandoffOutgoingCall/, 'outgoing calls in the shell stay in leftover H5')
assert.match(conversationStore, /halo:conversation/, 'opening a chat from contacts must expose the current conversation to the shell')
assert.match(settings, /handoffHaloShellLogout\(\)/, 'profile logout must ask the native shell to sign out')
assert.match(exit, /handoffHaloShellLogout\(\)/, 'expired leftover sessions must ask the native shell to sign out')

console.log('PASS halo native business shell detection, session inject, H5 chat/call, logout intercept')
