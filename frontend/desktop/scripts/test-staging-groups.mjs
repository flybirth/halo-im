import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { createStagingGroupScope, installStagingGroupSubmitGuard, safeStagingGroupFailure, stagingGroupResumeFromEvidence, runStagingGroups, businessData } from './staging-groups.mjs'
import { allowedHistoryClear } from './staging-clear-history.mjs'

// Offline fixtures only: importing and testing the guard never authenticates,
// opens a browser or invokes business/SDK endpoints.
const a = { account: 'flutter-test-0312-a', userID: 'offline-a' }
const b = { account: 'flutter-test-0312-b', userID: 'offline-b' }
const run = '2026-10-19T17-00-00-000Z'
const groupID = 'group_abcdef1234567', marker = `LINKX退群只读验收 ${run}`
const origin = 'https://test.linkx.buzz'
const identity = id => ({ business: id, sdk: id, ready: true })
const make = () => createStagingGroupScope({ a, b, run })
const request = (scope, action, patch = {}) => ({
  label: action === 'quit' ? 'b' : 'a', method: 'POST',
  url: `${origin}${action === 'quit' ? '/group/quit_group' : `/front/api/group/${action}`}`,
  identity: identity(action === 'quit' ? b.userID : a.userID),
  body: action === 'create' ? { name: scope.title, member_ids: [b.userID] } : action === 'quit' ? { groupID, userID: b.userID } : { group_id: groupID }, ...patch,
})
const created = () => {
  const scope = make(); scope.arm('create'); assert.equal(scope.allow(request(scope, 'create')).allowed, true)
  scope.confirmCreate({ id: 123, group_id: groupID }); return scope
}
const detail = scope => ({ id: 123, group_id: groupID, name: scope.title, status: 1, owner_id: 11 })
const roster = () => ({ current_page: 1, last_page: 1, total: 2, data: [
  { im_user_id: a.userID, role: 1, group_id: groupID },
  { im_user_id: b.userID, role: 3, group_id: groupID },
] })
const verified = () => { const scope = created(); scope.verifyGroup(detail(scope), roster()); return scope }
let count = 0
function test(name, callback) { callback(); count++; console.log(`PASS ${name}`) }

test('only the exact dedicated A/B accounts, distinct safe IDs and complete run stamp are allowed', () => {
  for (const options of [{ a: { ...a, account: 'customer' }, b, run }, { a, b: { ...b, userID: a.userID }, run }, { a, b, run: 'reuse' }, { a: { ...a, userID: '../customer' }, b, run }]) assert.throws(() => createStagingGroupScope(options))
  assert.ok([...make().title].length <= 30); assert.ok(make().title.includes(run))
})
test('unarmed create and all existing group writes are rejected', () => {
  const scope = make()
  for (const action of ['create', 'quit', 'dissolve']) assert.equal(scope.allow(request(scope, action)).allowed, false)
  assert.deepEqual(scope.snapshot().writes, { create: 0, textIntent: 0, quit: 0, dissolve: 0 })
})
test('create permits exactly B as initial invited member and consumes its one attempt', () => {
  const scope = make(); scope.arm('create')
  assert.equal(scope.allow(request(scope, 'create')).kind, 'create')
  assert.equal(scope.allow(request(scope, 'create')).allowed, false)
  assert.throws(() => scope.arm('create')); assert.equal(scope.snapshot().writes.create, 1)
})
test('third members, duplicate B, self-only, altered titles and extra write fields fail closed', () => {
  const scope = make(); scope.arm('create')
  for (const member_ids of [[], [a.userID], [b.userID, 'customer'], [b.userID, b.userID]]) assert.equal(scope.allow(request(scope, 'create', { body: { name: scope.title, member_ids } })).allowed, false)
  for (const body of [{ name: 'existing group', member_ids: [b.userID] }, { name: scope.title, member_ids: [b.userID], avatar: 'unexpected' }, { name: scope.title, member_ids: b.userID }]) assert.equal(scope.allow(request(scope, 'create', { body })).allowed, false)
  assert.equal(scope.snapshot().writes.create, 0)
})
test('wrong account, stale SDK owner and unready session cannot mutate', () => {
  const scope = make(); scope.arm('create')
  for (const patch of [{ label: 'b' }, { identity: identity('customer') }, { identity: { ...identity(a.userID), sdk: b.userID } }, { identity: { ...identity(a.userID), ready: false } }, { identity: null }]) assert.equal(scope.allow(request(scope, 'create', patch)).allowed, false)
})
test('production hosts, alternate ports, credentials, query-bearing writes and wrong methods are denied', () => {
  const scope = make(); scope.arm('create')
  for (const url of ['https://app.linkx.buzz/front/api/group/create', 'https://test.linkx.buzz:8443/front/api/group/create', 'https://user:secret@test.linkx.buzz/front/api/group/create', `${origin}/front/api/group/create?extra=1`, 'invalid']) assert.equal(scope.allow(request(scope, 'create', { url })).allowed, false)
  for (const method of ['GET', 'DELETE', 'PUT']) assert.equal(scope.allow(request(scope, 'create', { method })).allowed, false)
})
test('only known read endpoints may pass without consuming write permission', () => {
  const scope = make()
  assert.equal(scope.allow({ url: `${origin}/front/api/group/members?group_id=read-only`, method: 'GET' }).kind, 'read')
  assert.equal(scope.allow({ url: `${origin}/group/get_groups_info`, method: 'POST' }).kind, 'read')
  for (const url of [`${origin}/group/dismiss_group`, `${origin}/group/invite_user_to_group`, `${origin}/front/api/group/remove_member`, `${origin}/group/unknown_write`]) assert.equal(scope.allow({ url, method: 'POST' }).allowed, false)
  assert.equal(scope.allow({ url: `${origin}/front/api/group/dissolve`, method: 'GET' }).allowed, false)
})
test('creation identity requires a successful attempted create and exact server response schema', () => {
  assert.throws(() => make().confirmCreate({ id: 123, group_id: groupID }))
  const scope = make(); scope.arm('create'); scope.allow(request(scope, 'create'))
  for (const data of [null, {}, { id: 0, group_id: groupID }, { id: 123, group_id: 'existing-group' }, { id: 123, group_id: groupID, extra: true }]) assert.throws(() => scope.confirmCreate(data))
  assert.equal(scope.snapshot().groupID, '')
  scope.confirmCreate({ id: 123, group_id: groupID })
  assert.throws(() => scope.confirmCreate({ id: 124, group_id: 'group_abcdef1234568' }))
  assert.equal(scope.snapshot().groupID, groupID)
})
test('confirmed ID alone cannot authorize quit, sending or cleanup without a fresh roster', () => {
  const scope = created()
  assert.throws(() => scope.arm('quit')); assert.throws(() => scope.arm('dissolve'))
  assert.throws(() => scope.reserveText({ identity: identity(a.userID), groupID, text: marker }))
})
test('fresh detail must match ID, server local ID, exact run title, active status and owner', () => {
  for (const patch of [{ group_id: 'group_abcdef1234568' }, { id: 124 }, { name: 'existing group' }, { status: 0 }, { owner_id: 0 }]) {
    const scope = created(); assert.throws(() => scope.verifyGroup({ ...detail(scope), ...patch }, roster())); assert.equal(scope.snapshot().verified, false)
  }
})
test('initial full roster must contain exactly A owner and B regular member with no duplicates or others', () => {
  const changes = [value => value.data[1].im_user_id = 'customer', value => value.data[1].im_user_id = a.userID,
    value => value.data[0].role = 3, value => value.data[1].role = 1, value => value.data[0].group_id = 'other',
    value => { value.data.pop(); value.total = 1 }, value => value.total = 3, value => value.last_page = 2, value => value.current_page = 2]
  for (const change of changes) { const scope = created(), data = roster(); change(data); assert.throws(() => scope.verifyGroup(detail(scope), data)) }
  const scope = verified(); assert.equal(scope.snapshot().verified, true)
})
test('fresh cleanup permits only A alone or A plus B, never a third member or stale owner', () => {
  for (const both of [true, false]) {
    const scope = verified(), data = roster(); if (!both) { data.data.pop(); data.total = 1 }
    scope.verifyGroup(detail(scope), data, { cleanup: true }); scope.arm('dissolve')
    assert.equal(scope.allow(request(scope, 'dissolve')).allowed, true)
  }
  const scope = verified(); assert.throws(() => scope.arm('dissolve'))
  scope.verifyGroup(detail(scope), roster(), { cleanup: true })
  const bad = roster(); bad.data[1].im_user_id = 'customer'
  assert.throws(() => scope.verifyGroup(detail(scope), bad, { cleanup: true }))
  assert.equal(scope.snapshot().cleanupVerified, false); assert.throws(() => scope.arm('dissolve'))
})
test('quit uses only B and a string groupID matching the newly confirmed group', () => {
  const scope = verified(); scope.arm('quit')
  for (const body of [{ groupID: { groupID }, userID: b.userID }, { groupID: 'group_abcdef1234568', userID: b.userID }, { groupID, userID: a.userID }, { groupID, userID: b.userID, extra: true }]) assert.equal(scope.allow(request(scope, 'quit', { body })).allowed, false)
  assert.equal(scope.allow(request(scope, 'quit', { label: 'a', identity: identity(a.userID) })).allowed, false)
  assert.equal(scope.allow(request(scope, 'quit')).kind, 'quit')
  assert.throws(() => scope.arm('quit')); assert.equal(scope.allow(request(scope, 'quit')).allowed, false)
})
test('cleanup consumes exactly one attempt; no ambiguous dissolve is repeated', () => {
  const scope = verified(); scope.verifyGroup(detail(scope), roster(), { cleanup: true }); scope.arm('dissolve')
  assert.equal(scope.allow(request(scope, 'dissolve', { body: { group_id: 'group_abcdef1234568' } })).allowed, false)
  assert.equal(scope.allow(request(scope, 'dissolve', { label: 'b', identity: identity(b.userID) })).allowed, false)
  assert.equal(scope.allow(request(scope, 'dissolve')).kind, 'dissolve')
  assert.throws(() => scope.arm('dissolve')); assert.equal(scope.snapshot().writes.dissolve, 1)
})
test('one synthetic text intent is pinned to A, the exact new group and exact run marker', () => {
  const scope = verified(), valid = { identity: identity(a.userID), groupID, text: marker }
  for (const patch of [{ identity: identity(b.userID) }, { groupID: 'existing' }, { text: 'other' }]) assert.throws(() => scope.reserveText({ ...valid, ...patch }))
  scope.reserveText(valid); assert.throws(() => scope.reserveText(valid))
  assert.equal(scope.snapshot().writes.textIntent, 1)
})
test('sending cannot be newly armed after quitting or entering cleanup', () => {
  const quit = verified(); quit.arm('quit'); quit.allow(request(quit, 'quit'))
  const cleanup = verified(); cleanup.verifyGroup(detail(cleanup), roster(), { cleanup: true })
  for (const scope of [quit, cleanup]) assert.throws(() => scope.reserveText({ identity: identity(a.userID), groupID, text: marker }))
})

// Execute the actual browser-installed capture guard against only in-memory
// DOM/component objects. No imitation of business/SDK success responses.
function domFixture() {
  const composer = {}, owner = { getIMUserID: () => a.userID, getLoginUserIDSync: () => a.userID, isIMSessionReady: () => true }
  const mounted = { state: { account: a.userID, conversation: { groupID, conversationType: 3 }, draft: marker, sending: false, quote: null }, pendingFile: null, readOnlyReason: '', selectedMentions: [], showVoice: false, showCamera: false, videoPreparing: false }
  let listener
  const document = { hidden: false, querySelector(selector) { return selector === '.composer' ? composer : selector === '.desktop-messages' ? { __vueParentComponent: { setupState: mounted } } : selector === '.pc-workspace' ? { __vueParentComponent: { setupState: owner } } : null }, addEventListener(name, callback, capture) { assert.equal(name, 'submit'); assert.equal(capture, true); listener = callback }, removeEventListener(name, callback, capture) { assert.equal(name, 'submit'); assert.equal(capture, true); assert.equal(callback, listener); listener = null } }
  const previous = { window: globalThis.window, document: globalThis.document }
  globalThis.window = {}; globalThis.document = document
  installStagingGroupSubmitGuard({ groupID, userID: a.userID, text: marker })
  return { mounted, owner, document, record: window.__linkxStagingGroupSubmit.record,
    submit(target = composer) { const event = { target, prevented: false, stopped: false, preventDefault() { this.prevented = true }, stopImmediatePropagation() { this.stopped = true } }; listener(event); return event },
    dispose() { window.__linkxStagingGroupSubmit.dispose(); assert.equal(listener, null); assert.equal(window.__linkxStagingGroupSubmit, undefined); globalThis.window = previous.window; globalThis.document = previous.document },
  }
}
test('actual DOM guard lets exactly one valid native submit continue unchanged', () => {
  const fixture = domFixture()
  try { assert.equal(fixture.submit().prevented, false); const again = fixture.submit(); assert.ok(again.prevented && again.stopped); assert.deepEqual(fixture.record, { allowed: 1, blocked: 1 }) } finally { fixture.dispose() }
})
test('same-event composer identity, group and run-marker changes prevent sending', () => {
  const changes = [f => f.owner.getIMUserID = () => 'customer', f => f.owner.getLoginUserIDSync = () => b.userID,
    f => f.owner.isIMSessionReady = () => false, f => f.mounted.state.account = b.userID,
    f => f.mounted.state.conversation.groupID = 'oldgroup', f => f.mounted.state.conversation.conversationType = 1,
    f => f.mounted.state.draft = 'unexpected text', f => f.document.hidden = true]
  for (const change of changes) { const fixture = domFixture(); try { change(fixture); assert.equal(fixture.submit().prevented, true); assert.equal(fixture.record.allowed, 0) } finally { fixture.dispose() } }
})
test('attachments, quotes, mentions, capture, readonly and in-flight messages cannot piggyback on the marker', () => {
  const changes = [f => f.mounted.pendingFile = {}, f => f.mounted.state.quote = {}, f => f.mounted.selectedMentions = [{}],
    f => f.mounted.showVoice = true, f => f.mounted.showCamera = true, f => f.mounted.videoPreparing = true,
    f => f.mounted.readOnlyReason = '无法在已退出群聊中发送消息', f => f.mounted.state.sending = true]
  for (const change of changes) { const fixture = domFixture(); try { change(fixture); assert.equal(fixture.submit().prevented, true) } finally { fixture.dispose() } }
})
test('unrelated native forms are blocked and a second guard cannot overwrite the active gate', () => {
  const fixture = domFixture()
  try { assert.equal(fixture.submit({}).prevented, true); assert.throws(() => installStagingGroupSubmitGuard({ groupID, userID: a.userID, text: marker })); assert.equal(fixture.record.allowed, 0) } finally { fixture.dispose() }
})
test('diagnostics keep the useful first line and helper location but omit DOM dumps and credentials', () => {
  const result = safeStagingGroupFailure({ name: 'Error', message: 'locator.waitFor: strict mode violation: resolved to 2 elements\r\n1) PRIVATE CUSTOMER DOM\nAuthorization: secret', stack: 'Error\n at contacts (C:/private/workspace/staging-groups.mjs:200:15)' })
  assert.equal(result.messageFirstLine, 'locator.waitFor: strict mode violation: resolved to 2 elements')
  assert.equal(result.helperLocation, 'staging-groups.mjs:200:15')
  assert.equal(JSON.stringify(result).includes('PRIVATE'), false); assert.equal(JSON.stringify(result).includes('C:/'), false)
  const secret = safeStagingGroupFailure({ message: 'failure https://test.linkx.buzz/path?token=secret password=hunter2 Bearer abcdef userSig=verysecret txSecret=signature' })
  for (const token of ['hunter2', 'abcdef', 'verysecret', 'signature', 'https://']) assert.equal(secret.messageFirstLine.includes(token), false)
})
test('contacts selector is rooted in the real component despite the shell duplicating its region label', () => {
  const helper = readFileSync(new URL('./staging-groups.mjs', import.meta.url), 'utf8')
  const root = readFileSync(new URL('../../pages/desktop/index.vue', import.meta.url), 'utf8')
  const contacts = readFileSync(new URL('../components/DesktopContacts.vue', import.meta.url), 'utf8')
  assert.match(root, /class="pc-main" :aria-label="selectedLabel"/)
  assert.match(contacts, /class="pc-contacts" aria-label="通讯录"/)
  assert.ok(helper.includes("locator('.pc-contacts[aria-label=\"通讯录\"]')"))
  assert.equal(helper.includes("getByRole('region', { name: '通讯录'"), false)
})
const resumeEvidence = () => {
  const snapshot = created().snapshot()
  return { phase: 'groups', run, environment: origin, syntheticTransport: false,
    groups: { ...snapshot, status: 'failed', cleanup: { attempted: false, acknowledged: false } },
    checks: [{ ...snapshot, name: 'new group creation acknowledged' }],
    businessResponses: [{ path: '/front/api/group/create', status: 200, code: 0 }],
  }
}
const resumeOptions = { filename: `groups-${run}.json` }
test('resume reads the original exact ACK identity and preserves consumed create count', () => {
  const resume = stagingGroupResumeFromEvidence(resumeEvidence(), resumeOptions)
  const scope = createStagingGroupScope({ a, b, run, resume })
  assert.equal(scope.snapshot().groupID, groupID); assert.equal(scope.snapshot().localID, 123)
  assert.equal(scope.snapshot().resumed, true); assert.equal(scope.snapshot().writes.create, 1)
  assert.equal(scope.snapshot().currentRunWrites.create, 0)
  assert.equal(scope.snapshot().verified, false)
  assert.throws(() => scope.arm('create')); assert.throws(() => scope.arm('quit'))
  assert.equal(scope.allow(request(scope, 'create')).allowed, false)
  scope.verifyGroup(detail(scope), roster())
  scope.reserveText({ identity: identity(a.userID), groupID, text: marker })
  assert.equal(scope.snapshot().currentRunWrites.textIntent, 1)
})
test('resume rejects paths, manual group IDs, mismatched runs, production and synthetic evidence', () => {
  for (const filename of [`../groups-${run}.json`, `C:/groups-${run}.json`, groupID, 'groups-current.json']) assert.throws(() => stagingGroupResumeFromEvidence(resumeEvidence(), { filename }))
  for (const patch of [{ phase: 'call' }, { run: 'other' }, { environment: 'https://app.linkx.buzz' }, { syntheticTransport: true }]) assert.throws(() => stagingGroupResumeFromEvidence({ ...resumeEvidence(), ...patch }, resumeOptions))
})
test('resume requires exactly one original create ACK and recorded successful business response', () => {
  for (const change of [e => e.checks = [], e => e.checks.push({ ...e.checks[0] }), e => e.checks[0].groupID = 'group_abcdef1234568',
    e => e.businessResponses = [], e => e.businessResponses[0].status = 500, e => e.businessResponses[0].code = 1002,
    e => e.groups.groupID = 'manual-group', e => e.groups.localID = 0, e => e.groups.title = 'different group']) {
    const evidence = resumeEvidence(); change(evidence); assert.throws(() => stagingGroupResumeFromEvidence(evidence, resumeOptions))
  }
})
test('any nonzero or unknown later text/quit/dissolve attempt makes create-only resume unavailable', () => {
  for (const key of ['textIntent', 'quit', 'dissolve']) {
    for (const value of [1, -1, undefined, '0']) {
      const evidence = resumeEvidence(); evidence.groups.writes[key] = value
      assert.throws(() => stagingGroupResumeFromEvidence(evidence, resumeOptions))
    }
  }
  const evidence = resumeEvidence(); evidence.groups.cleanup.acknowledged = true
  assert.throws(() => stagingGroupResumeFromEvidence(evidence, resumeOptions))
})
test('stale original evidence cannot overwrite a later persisted attempt even without a final groups object', () => {
  for (const action of ['textIntent', 'quit', 'dissolve']) {
    const later = resumeEvidence(); later.run = '2026-10-19T18-00-00-000Z'; delete later.groups
    later.checks[0].name = 'request reserved before transport'; later.checks[0].writes[action] = 1
    assert.throws(() => stagingGroupResumeFromEvidence(resumeEvidence(), { ...resumeOptions, related: [later] }))
  }
})
test('related evidence must preserve the exact group metadata and cannot hide cleanup ACK', () => {
  for (const change of [e => e.groups.localID = 999, e => e.groups.title = 'changed', e => e.groups.cleanup.acknowledged = true]) {
    const later = resumeEvidence(); change(later)
    assert.throws(() => stagingGroupResumeFromEvidence(resumeEvidence(), { ...resumeOptions, related: [later] }))
  }
  const unrelated = resumeEvidence(); unrelated.groups.groupID = 'group_abcdef1234568'; unrelated.checks = []; unrelated.groups.writes.quit = 1
  assert.equal(stagingGroupResumeFromEvidence(resumeEvidence(), { ...resumeOptions, related: [unrelated] }).groupID, groupID)
})
test('scope cannot reset a resumed identity or revive write counts through caller overrides', () => {
  const resume = stagingGroupResumeFromEvidence(resumeEvidence(), resumeOptions)
  for (const patch of [{ run: 'other' }, { title: 'another' }, { sourceEvidence: '../evidence.json' }, { groupID: 'other' }, { writes: { create: 0, textIntent: 0, quit: 0, dissolve: 0 } }]) assert.throws(() => createStagingGroupScope({ a, b, run, resume: { ...resume, ...patch } }))
})
test('runner persists group checkpoints and locks original evidence before opening authenticated browser contexts', () => {
  const source = readFileSync(new URL('./verify-staging-browser.mjs', import.meta.url), 'utf8')
  assert.ok(source.includes("if (phase === 'groups') save()"))
  assert.ok(source.indexOf("openSync(groupResumeLockPath, 'wx')") < source.indexOf('browser = await chromium.launch'))
  assert.ok(source.includes('stagingGroupResumeFromEvidence(original, { filename: groupEvidenceFile, related })'))
  assert.ok(source.includes('run: groupResume?.run || run, resume: groupResume'))
  const helper = readFileSync(new URL('./staging-groups.mjs', import.meta.url), 'utf8')
  assert.ok(helper.indexOf('checkpoint(`group ${result.kind} request reserved before transport`)') < helper.indexOf('return route.fallback()'))
  assert.ok(helper.indexOf("checkpoint('group text intent reserved before native composer submission')") < helper.indexOf('await a.page.evaluate(installStagingGroupSubmitGuard'))
})
const previousOptIn = process.env.LINKX_REAL_STAGING_TEST
const voidAck = { status: () => 200, json: async () => ({ code: 0, msg_key: 'group.dissolved' }) }
await assert.rejects(businessData(voidAck))
assert.equal(await businessData(voidAck, { voidSuccess: true }), undefined)
await assert.rejects(businessData({ status: () => 200, json: async () => ({ code: 0, msg_key: 'group.created' }) }, { voidSuccess: true }))
await assert.rejects(businessData({ status: () => 200, json: async () => ({ code: 1, msg_key: 'group.dissolved' }) }, { voidSuccess: true }))
count++; console.log('PASS void ACK allowed only for confirmed dissolve, not data-bearing reads/create or failed operations')
const exactClear = { url: `${origin}/msg/clear_conversation_msg`, body: { userID: a.userID, conversationIDs: ['fixture-current'] }, label: 'a', owner: a.userID, conversationID: 'fixture-current', armed: true, attempts: 0 }
assert.equal(allowedHistoryClear(exactClear), true)
for (const patch of [{ armed: false }, { attempts: 1 }, { label: 'b' }, { url: `${origin}/msg/user_clear_all_msg` }, { url: 'https://unapproved.invalid/msg/clear_conversation_msg' }, { body: { userID: a.userID, conversationIDs: ['fixture-current', 'another'] } }, { body: { userID: b.userID, conversationIDs: ['fixture-current'] } }, { body: { ...exactClear.body, deleteSyncOpt: { isSyncOther: true } } }]) assert.equal(allowedHistoryClear({ ...exactClear, ...patch }), false)
count++; console.log('PASS history clear gate allows one exact owner/cid and denies global, peers, multiple targets and sync-other')
test('unread count cannot hide the main messages navigation from the real selector', () => {
  const helper = readFileSync(new URL('./staging-groups.mjs', import.meta.url), 'utf8')
  assert.ok(helper.includes('.pc-nav-item[title^="消息 ·"]'))
  assert.ok(!helper.includes('hasText: /^消息$/'))
})
delete process.env.LINKX_REAL_STAGING_TEST
try { await assert.rejects(runStagingGroups({}), /Explicit real staging opt-in/); count++; console.log('PASS real helper cannot run without explicit staging opt-in') }
finally { if (previousOptIn !== undefined) process.env.LINKX_REAL_STAGING_TEST = previousOptIn }
console.log(`Passed ${count} offline staging group scope/DOM-guard groups; no browser, account or network used`)
