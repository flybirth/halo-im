import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import test from 'node:test'
import { classifyLegacyClientOperations, desktopOnlyPages, h5OnlyHelpers } from './legacy-client-scopes.mjs'

const read = relative => readFile(new URL(relative, import.meta.url), 'utf8')
const snapshot = JSON.parse(await read('../contracts/legacy-contract.json'))
const source = await read('../../composables/useIMSDK.js')
const block = (name, next) => {
  const start = source.search(new RegExp(`export (?:async )?function ${name}\\(`))
  const end = source.search(new RegExp(`export (?:async )?function ${next}\\(`))
  assert.ok(start >= 0 && end > start)
  return source.slice(start, end)
}
const h5Branch = value => value.replace(/\/\/ #ifndef H5[\s\S]*?\/\/ #endif/g, '').replace(/\/\/ #(?:ifn?def H5|endif)/g, '')
const nativeBranch = value => value.replace(/\/\/ #ifdef H5[\s\S]*?\/\/ #endif/g, '').replace(/\/\/ #(?:ifn?def H5|endif)/g, '')

test('desktop entry and H5 cache getters remain visible in complete inventory', () => {
  const scopes = classifyLegacyClientOperations(snapshot)
  assert.equal(snapshot.pages.length, 40)
  assert.equal(scopes.mobilePages.length, 39)
  assert.deepEqual(scopes.desktopPages.map(page => page.path), [...desktopOnlyPages])
  assert.equal(snapshot.endpoints.length, 104)
  assert.equal(scopes.sharedFacade.length, 62)
  assert.ok(scopes.sharedFacade.includes('waitForIMOwnerVerification'),
    'The reviewed authentication-lifecycle helper must remain visible, not be hidden as an H5 cache operation')
  assert.deepEqual(scopes.h5CacheHelpers, [...h5OnlyHelpers])
})

test('missing or duplicate platform entries fail instead of silently reducing parity scope', () => {
  for (const name of h5OnlyHelpers) {
    assert.throws(() => classifyLegacyClientOperations({ ...snapshot, sdkOperations: snapshot.sdkOperations.filter(value => value !== name) }), /missing or duplicated/)
    assert.throws(() => classifyLegacyClientOperations({ ...snapshot, sdkOperations: [...snapshot.sdkOperations, name] }), /missing or duplicated/)
  }
  assert.throws(() => classifyLegacyClientOperations({ ...snapshot, pages: snapshot.pages.filter(page => page.path !== desktopOnlyPages[0]) }), /missing or duplicated/)
})

test('H5 getters only return existing scoped cache data and never dispatch requests', () => {
  const calls = []
  const historyClear = { boundary: id => { calls.push(['boundary', id]); return 7 }, clearedMessageIDs: id => { calls.push(['ids', id]); return ['known-id'] } }
  const getter = (name, next) => new Function('historyClear', h5Branch(block(name, next)).replace('export function', 'function') + `; return ${name}`)(historyClear)
  assert.equal(getter(h5OnlyHelpers[0], h5OnlyHelpers[1])('selected'), 7)
  assert.deepEqual(getter(h5OnlyHelpers[1], 'quitGroup')('selected'), ['known-id'])
  assert.deepEqual(calls, [['boundary', 'selected'], ['ids', 'selected']])
})

test('native getters remain inert and do not need a web SDK cache', () => {
  for (const [name, next, expected] of [[h5OnlyHelpers[0], h5OnlyHelpers[1], 0], [h5OnlyHelpers[1], 'quitGroup', []]]) {
    const getter = new Function(nativeBranch(block(name, next)).replace('export function', 'function') + `; return ${name}`)()
    assert.deepEqual(getter('selected'), expected)
  }
})

test('native facade still calls its existing exact per-conversation SDK API', async () => {
  const calls = []
  // Stop at the H5 adapter declaration: this isolates the actual native facade.
  const native = nativeBranch(block('clearConversationAndDeleteAllMsg', h5OnlyHelpers[0])).replace('export async function', 'async function')
  const clear = new Function('IMSDK', native + '; return clearConversationAndDeleteAllMsg')({ clearConversationAndDeleteAllMsg: async args => { calls.push(args); return { ok: true } } })
  assert.deepEqual(await clear('selected'), { ok: true })
  assert.deepEqual(calls, [{ conversationID: 'selected' }])
})

test('Flutter retains native single-conversation clear instead of copying H5 implementation', async () => {
  const flutter = await read('../lib/ui/conversation_tools.dart')
  assert.match(flutter, /app\.im\.sdk\.conversationManager\s*\.clearConversationAndDeleteAllMsg\(\s*conversationID: current\.conversationID,/)
  for (const helper of h5OnlyHelpers) assert.ok(!flutter.includes(helper))
  assert.ok(!flutter.includes('/msg/clear_conversation_msg'))
  assert.ok(!flutter.includes('deleteAllMsgFromLocalAndSvr'))
})
