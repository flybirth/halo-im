import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

const read = name => readFileSync(new URL(name, import.meta.url), 'utf8')
const source = read('../services/push.js')
const section = (from, to) => source.slice(source.indexOf(from), source.indexOf(to)).replace(/^export /gm, '')
let owner = '', session = ''
const bindings = [], navigation = [], native = [], listeners = new Map()
const shell = { version: 1, ready: () => native.push('ready'), requestPush: () => native.push('ask'), discardNotification: () => native.push('discard') }
const browser = { LinkxIOSShell: shell, addEventListener: (name, fn) => listeners.set(name, fn) }
const deps = {
  globalThis: browser, getIMUserID: () => owner, getAuthSessionID: () => session, isLoggedIn: () => Boolean(owner),
  parsePushPayload: payload => payload.payload || payload, handlePushClick: async payload => { navigation.push(payload) },
  bindPushClient: async args => { bindings.push(['bind', args]) }, unbindPushClient: async args => { bindings.push(['unbind', args]) },
}
const js = new Function(...Object.keys(deps), `
  let iosShellUnbindingSession = null, iosShellState = null, pushSetupDone = false, syncInFlight = null, lastBindKey = ''
  const iosShell = () => globalThis.LinkxIOSShell
  ${section('export function setupPushClient()', 'export function getAndroidPushLaunchType()')}
  ${section('export async function syncPushClient(', 'export async function unbindAndroidPushClient()')}
  ${section('export async function unbindVoIPPushClient()', 'export async function flushPendingPushClick()')}
  return {setupPushClient, syncPushClient, unbindVoIPPushClient}
`)(...Object.values(deps))
const state = detail => listeners.get('linkx:ios-shell-state')({detail})
const tap = detail => listeners.get('linkx:ios-shell-notification')({detail})
js.setupPushClient()
assert.deepEqual(native, ['ready'])
await js.syncPushClient()
assert.equal(bindings.length, 0)
owner = 'account-a'; session = 'session-a'
await js.syncPushClient()
assert.equal(native.at(-1), 'ask')
state({ active:true, authorized:false, permission:'denied' })
assert.equal(native.filter(value => value === 'ask').length, 1)
state({ token:'device-token', active:true, authorized:true, bundleID:'linkx.im.main', environment:'development' })
await js.syncPushClient()
assert.deepEqual(bindings[0], ['bind',{platform:'ios',provider:'apns',device_token:'device-token',bundle_id:'linkx.im.main',environment:'development'}])
tap({recipientUserID:'someone-else',conversationID:'wrong'})
assert.equal(navigation.length, 0)
tap({recipientUserID:'account-a',conversationID:'sg_group',groupID:'group',payload:{groupID:'stale'}})
assert.equal(navigation[0].groupID, 'group')
assert.equal(navigation[0].conversationID, 'sg_group')
await js.unbindVoIPPushClient()
assert.equal(native.at(-1), 'discard')
assert.equal(bindings.at(-1)[0], 'unbind')
await js.syncPushClient({force:true})
assert.equal(bindings.length, 2)
owner = 'account-b'; session = 'session-b'
await js.syncPushClient()
assert.equal(bindings.at(-1)[0], 'bind')

const platform = read('../utils/platform.js').replace(/^export /gm,'')
const platformID = new Function('globalThis','uni',`${platform}\nreturn getOpenIMPlatformID();`)
assert.equal(platformID(browser,{getSystemInfoSync:()=>({uniPlatform:'web'})}),1)
assert.equal(platformID({}, {getSystemInfoSync:()=>({uniPlatform:'web'})}),5)
console.log('PASS shell permission, iOS platform, authenticated bind and unbind, and recipient-scoped notification routing')
