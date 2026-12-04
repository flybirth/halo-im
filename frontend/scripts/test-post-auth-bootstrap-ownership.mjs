import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

const source = readFileSync(new URL('../services/post-auth-bootstrap.js', import.meta.url), 'utf8')
  .replace(/^import .*$/gm, '').replace(/export function /g, 'function ')
const deferred = () => { let resolve; const promise = new Promise(yes => { resolve = yes }); return { promise, resolve } }
const flush = async () => { for (let i = 0; i < 8; i++) await Promise.resolve() }
let checks = 0
async function test(name, action) { await action(); checks++; console.log(`PASS ${name}`) }
function harness() {
  let owner = 'a', session = 's1', loggedIn = true
  const calls = [], contacts = [], configs = []
  const mark = name => { calls.push(`${owner}:${session}:${name}`) }
  const deps = {
    loadAppConfig: () => { const task = deferred(); configs.push(task); mark('config'); return task.promise },
    checkClientUpdate: async () => mark('update'),
    useUserStore: () => ({ getSelfInfo: async () => mark('profile') }),
    useConversationStore: () => ({ getConversationList: async () => mark('conversations'), getUnReadCount: async () => mark('unread') }),
    useContactStore: () => ({ groupList: [], initContactData: () => { const task = deferred(); contacts.push(task); mark('contacts'); return task.promise } }),
    useCallStore: () => ({ startStatusPolling: () => mark('poll'), ensureActiveCallPage: () => mark('call-page') }),
    ensureAndroidKeepAlive: async () => mark('keepalive'), syncPushClient: async () => mark('push'),
    detectJoinedGroupInvites: async () => mark('invites'), isLoggedIn: () => loggedIn,
    getIMUserID: () => owner, getAuthSessionID: () => session,
  }
  const start = new Function(...Object.keys(deps), `${source}; return startPostAuthBootstrap`)(...Object.values(deps))
  return { start, calls, contacts, configs, replace: (nextOwner, nextSession) => { owner = nextOwner; session = nextSession }, logout: () => { loggedIn = false } }
}
await test('same-session lifecycle callbacks share one in-flight bootstrap', async () => {
  const h = harness(), first = h.start(); assert.equal(h.start({ force: true }), first)
  await flush(); assert.equal(h.contacts.length, 1); assert.equal(h.configs.length, 1)
  h.contacts[0].resolve(); h.configs[0].resolve(); await first
  assert.equal(h.calls.filter(value => value.endsWith(':invites')).length, 1)
})
await test('logout before bootstrap microtask starts no requests or call polling', async () => {
  const h = harness(), first = h.start(); h.logout(); await first; assert.deepEqual(h.calls, [])
})
await test('new account and same-account replacement session each get an independent run', async () => {
  for (const nextOwner of ['b', 'a']) {
    const h = harness(), first = h.start(); await flush()
    h.replace(nextOwner, 's2'); const second = h.start(); assert.notEqual(first, second); await flush()
    assert.equal(h.contacts.length, 2); assert.equal(h.configs.length, 2)
    h.contacts[0].resolve(); h.configs[0].resolve(); await first
    assert.equal(h.calls.filter(value => value.endsWith(':invites') || value.endsWith(':update')).length, 0)
    assert.equal(h.start(), second, 'old finally must not clear new single-flight lock')
    h.contacts[1].resolve(); h.configs[1].resolve(); await second
    assert.equal(h.calls.filter(value => value.endsWith(':invites')).length, 1)
    assert.equal(h.calls.filter(value => value.endsWith(':update')).length, 1)
  }
})
await test('completion throttle does not suppress a replacement session', async () => {
  const h = harness(), first = h.start(); await flush(); h.contacts[0].resolve(); h.configs[0].resolve(); await first
  await h.start(); assert.equal(h.contacts.length, 1)
  h.replace('a', 's2'); const next = h.start({ refreshConfig: false }); await flush(); assert.equal(h.contacts.length, 2)
  h.contacts[1].resolve(); await next; assert.equal(h.configs.length, 1)
})
await test('logout during config/contact requests suppresses delayed follow-on work', async () => {
  const h = harness(), first = h.start(); await flush(); h.logout(); h.contacts[0].resolve(); h.configs[0].resolve(); await first
  assert.equal(h.calls.some(value => value.endsWith(':invites') || value.endsWith(':update')), false)
})
console.log(`Post-auth bootstrap ownership: ${checks} groups passed (offline runtime source).`)
