import assert from 'node:assert/strict'
import { runStagingClearHistory } from './staging-clear-history.mjs'

// Importing this module does not open a browser or make a request. Only the
// opted-in staging runner may execute runStagingGroups with its dedicated A/B
// sessions and existing origin/WebSocket allowlists. The sole permitted message
// is one run-marked synthetic text in the new response-confirmed A/B group.
const ORIGINS = new Set(['http://127.0.0.1:5173', 'http://localhost:5173', 'https://test.linkx.buzz'])
const BUSINESS = '/front/api/group/'
const SDK = '/group/'
const ROUTE = /\/(?:front\/api\/)?group\//
const READS = new Set([
  `${BUSINESS}detail`, `${BUSINESS}members`, `${BUSINESS}invite_code`,
  ...['get_joined_group_list', 'get_groups_info', 'get_group_member_list',
    'get_group_members_info', 'get_user_req_group_applicationList',
    'get_recv_group_applicationList', 'get_incremental_join_groups',
    'get_full_join_group_ids', 'get_incremental_group_members_batch',
    'get_specified_user_group_request_info', 'get_full_group_member_user_ids',
  ].map(path => `${SDK}${path}`),
])
const ownKeys = (value, keys) => value && typeof value === 'object' && !Array.isArray(value)
  && Object.keys(value).length === keys.length && keys.every(key => Object.hasOwn(value, key))
const sameIdentity = (identity, id) => identity?.business === id && identity?.sdk === id && identity?.ready === true
const safeID = value => typeof value === 'string' && /^[A-Za-z0-9_-]{1,100}$/.test(value)
const WRITE_KEYS = ['create', 'textIntent', 'quit', 'dissolve']
function assertCreateOnlyWrites(writes) {
  assert.ok(ownKeys(writes, WRITE_KEYS))
  assert.deepEqual(writes, { create: 1, textIntent: 0, quit: 0, dissolve: 0 }, 'Only confirmed-create / zero-later-write evidence may resume; never replay an unknown write')
}

/** Accept only an original local runner ACK, never a caller-supplied group ID. */
export function stagingGroupResumeFromEvidence(evidence, { filename, related = [] } = {}) {
  const match = /^groups-(\d{4}-\d{2}-\d{2}T\d{2}-\d{2}-\d{2}-\d{3}Z)\.json$/.exec(String(filename || ''))
  assert.ok(match, 'Resume source must be a groups evidence basename, not a path or arbitrary ID')
  assert.equal(evidence?.phase, 'groups'); assert.equal(evidence?.run, match[1])
  assert.equal(evidence?.environment, 'https://test.linkx.buzz'); assert.equal(evidence?.syntheticTransport, false)
  const saved = evidence.groups
  assert.ok(saved && ['failed', 'pending'].includes(saved.status) && !saved.cleanup?.acknowledged)
  assert.match(String(saved.groupID || ''), /^group_[a-f0-9]{13}$/i)
  assert.ok(Number.isSafeInteger(saved.localID) && saved.localID > 0)
  assert.equal(saved.title, `退群验收 ${match[1]}`)
  assertCreateOnlyWrites(saved.writes)
  const ack = evidence.checks?.filter(row => row.name === 'new group creation acknowledged') || []
  assert.equal(ack.length, 1, 'An original successful create ACK is required')
  for (const row of ack) {
    assert.equal(row.groupID, saved.groupID); assert.equal(row.localID, saved.localID); assert.equal(row.title, saved.title)
    assertCreateOnlyWrites(row.writes)
  }
  assert.ok(evidence.businessResponses?.some(row => row.path === '/front/api/group/create' && row.status === 200 && Number(row.code) === 0), 'Original business create success must be recorded')
  // Include the source and ALL later local group evidence. A previous snapshot
  // cannot reset a consumed attempt, including a process stopped before final.
  for (const item of [evidence, ...related]) {
    const rows = [...(Array.isArray(item?.checks) ? item.checks : []), item?.groups].filter(row => row?.groupID === saved.groupID && row?.writes)
    for (const row of rows) {
      assert.equal(item.phase, 'groups'); assert.equal(item.environment, 'https://test.linkx.buzz'); assert.equal(item.syntheticTransport, false)
      assert.equal(row.localID, saved.localID); assert.equal(row.title, saved.title)
      assertCreateOnlyWrites(row.writes)
      assert.ok(!row.cleanup?.acknowledged, 'An acknowledged cleanup cannot be repeated')
    }
  }
  return Object.freeze({ sourceEvidence: filename, run: match[1], title: saved.title, groupID: saved.groupID, localID: saved.localID, writes: Object.freeze({ ...saved.writes }) })
}

export function safeStagingGroupFailure(error) {
  const messageFirstLine = String(error?.message || 'Unknown failure').split(/\r?\n/, 1)[0]
    .replace(/\u001b\[[0-9;]*m/g, '')
    .replace(/\b(?:https?|wss?|webrtc):\/\/[^\s"'<>]+/gi, '[URL]')
    .replace(/\bBearer\s+\S+/gi, 'Bearer [REDACTED]')
    .replace(/\b(password|pwd|token|txSecret|userSig|secret|authorization|licenseKey)["']?\s*[:=]\s*["']?[^\s"'&},;]+/gi, '$1=[REDACTED]')
    .replace(/[A-Za-z0-9_-]{32,}/g, '[OPAQUE]').replace(/[\u0000-\u001f\u007f]/g, ' ').slice(0, 300)
  return { errorName: String(error?.name || 'Error').replace(/[^A-Za-z]/g, ''), messageFirstLine,
    helperLocation: String(error?.stack || '').match(/staging-groups\.mjs:\d+:\d+/)?.[0] || null }
}

/** Fail-closed, single-use write gate. Pure/exported for offline regression. */
export function createStagingGroupScope({ a, b, run, resume = null }) {
  assert.equal(a?.account, 'flutter-test-0312-a')
  assert.equal(b?.account, 'flutter-test-0312-b')
  assert.ok(safeID(a?.userID) && safeID(b?.userID) && a.userID !== b.userID)
  assert.match(String(run), /^\d{4}-\d{2}-\d{2}T\d{2}-\d{2}-\d{2}-\d{3}Z$/)
  const title = `退群验收 ${run}`
  assert.ok([...title].length <= 30)
  const ids = { a: a.userID, b: b.userID }
  const writes = { create: 0, textIntent: 0, quit: 0, dissolve: 0 }
  let armed = '', groupID = '', localID = 0, verified = false, cleanupVerified = false
  if (resume) {
    assert.equal(resume.run, run); assert.equal(resume.title, title)
    assert.equal(resume.sourceEvidence, `groups-${run}.json`)
    assert.match(resume.groupID, /^group_[a-f0-9]{13}$/i)
    assert.ok(Number.isSafeInteger(resume.localID) && resume.localID > 0)
    assertCreateOnlyWrites(resume.writes)
    groupID = resume.groupID; localID = resume.localID; writes.create = 1
  }
  return {
    title,
    snapshot: () => ({ title, groupID, localID, originRun: run, sourceEvidence: resume?.sourceEvidence || null, resumed: Boolean(resume), verified, cleanupVerified, armed, writes: { ...writes }, currentRunWrites: { ...writes, create: writes.create - (resume ? 1 : 0) } }),
    arm(action) {
      assert.ok(['create', 'quit', 'dissolve'].includes(action))
      assert.equal(armed, '', 'Only one intended write may be armed')
      assert.equal(writes[action], 0, 'Unknown outcomes must never be retried')
      if (action === 'create') assert.equal(groupID, '')
      else assert.ok(groupID && verified, 'A confirmed new-group identity and exact roster are required')
      if (action === 'dissolve') assert.ok(cleanupVerified, 'Fresh exact group ownership must precede cleanup')
      armed = action
    },
    disarm() { armed = '' },
    reserveText({ identity, groupID: selected, text }) {
      assert.ok(groupID && verified && !cleanupVerified && !writes.quit && !writes.dissolve)
      assert.equal(writes.textIntent, 0, 'Synthetic text must not be resent after an uncertain result')
      assert.ok(sameIdentity(identity, ids.a) && selected === groupID && text === `LINKX退群只读验收 ${run}`)
      writes.textIntent++
    },
    confirmCreate(data) {
      assert.equal(writes.create, 1)
      assert.equal(groupID, '', 'A second create response cannot replace the target')
      assert.ok(ownKeys(data, ['id', 'group_id']) && /^group_[a-f0-9]{13}$/i.test(data.group_id))
      assert.ok(Number.isSafeInteger(Number(data.id)) && Number(data.id) > 0)
      groupID = data.group_id; localID = Number(data.id)
    },
    verifyGroup(detail, roster, { cleanup = false } = {}) {
      if (cleanup) cleanupVerified = false
      assert.ok(groupID && writes.create === 1)
      assert.equal(String(detail?.group_id), groupID)
      assert.equal(Number(detail?.id), localID)
      assert.equal(detail?.name, title)
      assert.equal(Number(detail?.status), 1)
      assert.ok(Array.isArray(roster?.data))
      assert.equal(Number(roster.current_page), 1)
      assert.equal(Number(roster.last_page), 1)
      assert.equal(Number(roster.total), roster.data.length)
      const members = roster.data.map(row => ({ id: String(row.im_user_id || ''), role: Number(row.role), group: String(row.group_id || '') }))
      assert.ok(members.length >= 1 && members.length <= 2)
      assert.equal(new Set(members.map(row => row.id)).size, members.length)
      assert.ok(members.every(row => [ids.a, ids.b].includes(row.id) && row.group === groupID))
      const owner = members.find(row => row.id === ids.a)
      // getMembers deliberately removes local_user_id before returning rows.
      // Ownership is the authoritative complete roster's unique role=1 A,
      // additionally matched to the actual manager role=100 before any write.
      assert.ok(owner && owner.role === 1 && members.filter(row => row.role === 1).length === 1)
      assert.ok(Number.isSafeInteger(Number(detail.owner_id)) && Number(detail.owner_id) > 0)
      assert.ok(members.filter(row => row.id === ids.b).every(row => row.role === 3))
      if (!cleanup) assert.equal(members.length, 2, 'Initial roster must contain exactly A and B')
      verified = true
      if (cleanup) cleanupVerified = true
      return { members: members.map(row => row.id), ownerVerified: true }
    },
    allow({ label, url: rawURL, method, body, identity }) {
      let url
      try { url = new URL(rawURL) } catch { return { allowed: false, kind: 'invalid-url' } }
      if (!ORIGINS.has(url.origin) || url.username || url.password) return { allowed: false, kind: 'unapproved-origin' }
      const path = url.pathname
      if (READS.has(path) && (path.startsWith(BUSINESS) ? method === 'GET' : method === 'POST')) return { allowed: true, kind: 'read' }
      if (!ids[label] || !sameIdentity(identity, ids[label]) || method !== 'POST' || url.search) return { allowed: false, kind: 'identity-or-method' }
      let action = ''
      if (armed === 'create' && label === 'a' && !groupID && !writes.create && path === `${BUSINESS}create`
        && ownKeys(body, ['name', 'member_ids']) && body.name === title && Array.isArray(body.member_ids)
        && body.member_ids.length === 1 && body.member_ids[0] === ids.b) action = 'create'
      if (armed === 'quit' && label === 'b' && groupID && verified && !writes.quit && path === `${SDK}quit_group`
        && ownKeys(body, ['groupID', 'userID']) && body.groupID === groupID && body.userID === ids.b) action = 'quit'
      if (armed === 'dissolve' && label === 'a' && groupID && verified && cleanupVerified && !writes.dissolve && path === `${BUSINESS}dissolve`
        && ownKeys(body, ['group_id']) && body.group_id === groupID) action = 'dissolve'
      if (!action) return { allowed: false, kind: 'outside-new-group-scope' }
      armed = ''; writes[action]++ // Consume before releasing the request, even if it times out.
      return { allowed: true, kind: action }
    },
  }
}

// A capture-phase DOM submission guard, not a replacement SDK/transport. It
// checks the actual mounted composer and account in the SAME browser event as
// submission. Valid UI submissions continue untouched; all other forms/sends
// are blocked until cleanup removes this guard. Exported for offline tests.
export function installStagingGroupSubmitGuard({ groupID, userID, text }) {
  if (window.__linkxStagingGroupSubmit) throw new Error('Staging submit guard already exists')
  const record = { allowed: 0, blocked: 0 }
  const handler = event => {
    let mounted, owner
    for (let vm = document.querySelector('.desktop-messages')?.__vueParentComponent; vm; vm = vm.parent) if (vm.setupState?.state?.conversation) { mounted = vm.setupState; break }
    for (let vm = document.querySelector('.pc-workspace')?.__vueParentComponent; vm; vm = vm.parent) if (typeof vm.setupState?.getLoginUserIDSync === 'function') { owner = vm.setupState; break }
    const state = mounted?.state, conversation = state?.conversation
    const valid = event.target === document.querySelector('.composer') && !document.hidden && record.allowed === 0
      && owner && String(owner.getIMUserID()) === userID && String(owner.getLoginUserIDSync()) === userID && owner.isIMSessionReady() === true
      && state?.account === userID && conversation?.groupID === groupID && Number(conversation.conversationType) === 3
      && state.draft === text && !state.sending && !state.quote && !mounted.pendingFile && !mounted.readOnlyReason
      && !mounted.selectedMentions?.length && !mounted.showVoice && !mounted.showCamera && !mounted.videoPreparing
    if (valid) { record.allowed++; return }
    record.blocked++; event.preventDefault(); event.stopImmediatePropagation()
  }
  document.addEventListener('submit', handler, true)
  window.__linkxStagingGroupSubmit = { record, dispose() { document.removeEventListener('submit', handler, true); delete window.__linkxStagingGroupSubmit } }
  return true
}

async function identity(client) {
  return client.page.evaluate(() => {
    for (let vm = document.querySelector('.pc-workspace')?.__vueParentComponent; vm; vm = vm.parent) {
      const state = vm.setupState
      if (typeof state?.getLoginUserIDSync === 'function') return { business: String(state.getIMUserID()), sdk: String(state.getLoginUserIDSync()), ready: state.isIMSessionReady() }
    }
    return null
  })
}
async function assertOwner(client) {
  assert.ok(sameIdentity(await identity(client), String(client.record.userID)), 'Dedicated account must still own business and SDK sessions')
}
export async function businessData(response, { voidSuccess = false } = {}) {
  assert.equal(response.status(), 200)
  const value = await response.json()
  assert.ok(value && [0, 200].includes(Number(value.code)) && (Object.hasOwn(value, 'data') || (voidSuccess && value.msg_key === 'group.dissolved')))
  return value.data
}
function waiting(page, path, { method = 'GET', groupID = '' } = {}) {
  return page.waitForResponse(response => {
    const url = new URL(response.url())
    return ORIGINS.has(url.origin) && url.pathname === path && response.request().method() === method
      && (!groupID || url.searchParams.get('group_id') === groupID)
  }, { timeout: 45000 })
}
async function contacts(client) {
  await client.page.bringToFront(); await assertOwner(client)
  await client.page.locator('.pc-nav-item').filter({ hasText: /^通讯录$/ }).click()
  // The shell's pc-main region also inherits the same aria-label. Scope to
  // the actual component root instead of an ambiguous whole-page role query.
  const view = client.page.locator('.pc-contacts[aria-label="通讯录"]')
  await view.waitFor({ state: 'visible', timeout: 45000 })
  return view
}
async function selectGroup(client, scope) {
  const view = await contacts(client), { groupID, title } = scope.snapshot()
  assert.ok(groupID)
  await view.getByRole('navigation', { name: '联系人分类' }).getByRole('button', { name: '群聊', exact: true }).click()
  await view.getByRole('button', { name: '刷新', exact: true }).click()
  await view.getByRole('textbox', { name: '搜索通讯录', exact: true }).fill(title)
  const row = view.locator('.contact-row').filter({ has: client.page.getByText(title, { exact: true }) })
  await row.waitFor({ state: 'visible', timeout: 45000 })
  assert.equal(await row.count(), 1)
  // Editable titles are not identities; validate the mounted list entry before click.
  const matches = await client.page.evaluate(({ title, groupID }) => {
    for (let vm = document.querySelector('.pc-contacts')?.__vueParentComponent; vm; vm = vm.parent) {
      if (Array.isArray(vm.setupState?.entries)) return vm.setupState.entries.filter(row => row.name === title).map(row => ({ id: row.id, group: row.kind === 'group', matches: row.id === groupID }))
    }
    return []
  }, { title, groupID })
  assert.deepEqual(matches, [{ id: groupID, group: true, matches: true }])
  await row.click()
  await view.locator('.profile-hero h2').filter({ hasText: title }).waitFor({ state: 'visible', timeout: 45000 })
  return view
}
async function openNewGroupChat(client, scope) {
  const view = await selectGroup(client, scope)
  await view.getByRole('button', { name: '进入群聊', exact: true }).click()
  await client.page.locator('.thread').waitFor({ state: 'visible', timeout: 45000 })
  await assertSelected(client, scope)
  await client.page.getByRole('textbox', { name: '消息内容', exact: true }).waitFor({ state: 'visible', timeout: 45000 })
}
async function assertSelected(client, scope) {
  const selected = await client.page.evaluate(() => {
    for (let vm = document.querySelector('.desktop-messages')?.__vueParentComponent; vm; vm = vm.parent) {
      const row = vm.setupState?.state?.conversation
      if (row) return { groupID: row.groupID, type: Number(row.conversationType), title: row.showName }
    }
    return null
  })
  assert.deepEqual(selected, { groupID: scope.snapshot().groupID, type: 3, title: scope.title })
  await assertOwner(client)
}
async function manager(client, scope, cleanup = false) {
  const view = await selectGroup(client, scope), groupID = scope.snapshot().groupID
  const [detailResponse, rosterResponse] = await Promise.all([
    waiting(client.page, `${BUSINESS}detail`, { groupID }), waiting(client.page, `${BUSINESS}members`, { groupID }),
    view.getByRole('button', { name: '群聊设置', exact: true }).click(),
  ])
  const detail = await businessData(detailResponse), roster = await businessData(rosterResponse)
  scope.verifyGroup(detail, roster, { cleanup })
  const panel = client.page.locator('.pc-relations')
  await panel.waitFor({ state: 'visible', timeout: 45000 })
  await client.page.waitForFunction(() => document.querySelector('.pc-relations-body')?.getAttribute('aria-busy') === 'false', null, { timeout: 45000 })
  const mounted = await client.page.evaluate(() => {
    for (let vm = document.querySelector('.pc-relations')?.__vueParentComponent; vm; vm = vm.parent) {
      const state = vm.setupState
      if (state?.groupID && state?.state) return { groupID: state.groupID, title: state.state.name, owner: state.owner, role: state.state.role }
    }
    return null
  })
  assert.deepEqual(mounted, { groupID, title: scope.title, owner: client.record.userID, role: client.record.account.endsWith('-a') ? 100 : 20 })
  await panel.getByRole('navigation', { name: '群聊管理分类' }).getByRole('button', { name: '设置', exact: true }).click()
  await assertOwner(client)
  return panel
}

export async function runStagingGroups({ a, b, report, shot, run, resume = null }) {
  assert.equal(process.env.LINKX_REAL_STAGING_TEST, '1', 'Explicit real staging opt-in required')
  assert.ok(a?.page && b?.page && a.context && b.context && a.context !== b.context)
  assert.equal(typeof report, 'function'); assert.equal(typeof shot, 'function')
  for (const client of [a, b]) assert.ok(ORIGINS.has(new URL(client.page.url()).origin))
  const scope = createStagingGroupScope({ a: a.record, b: b.record, run, resume })
  const blocked = [], cleanup = { attempted: false, acknowledged: false, status: 'not-needed' }
  let stage = 'preflight', failure = null, bodyIDs = [], readonly = false, responseCapture, textID = '', textDelivered = false, creatorAttribution = null
  const guards = [[a, 'a'], [b, 'b']].map(([client, label]) => [client, async route => {
    const request = route.request(); let body = null
    try { body = request.postDataJSON() } catch {}
    let current = null
    try { current = await identity(client) } catch {}
    const result = scope.allow({ label, url: request.url(), method: request.method(), body, identity: current })
    if (result.allowed) {
      // The main runner persists group checkpoints synchronously before the
      // real mutation is released. Crashes cannot make a prior attempt vanish.
      if (result.kind !== 'read') checkpoint(`group ${result.kind} request reserved before transport`)
      return route.fallback() // Preserve runner host allowlists; never fulfill mocked success.
    }
    blocked.push({ client: label, path: new URL(request.url()).pathname, method: request.method(), reason: result.kind })
    return route.abort('blockedbyclient')
  }])
  const marker = `LINKX退群只读验收 ${run}`
  const snapshot = () => ({ ...scope.snapshot(), blocked: [...blocked], cleanup: { ...cleanup }, stage, readonly, textID, textDelivered, creatorAttribution })
  const checkpoint = label => report(label, snapshot())
  try {
    await assertOwner(a); await assertOwner(b)
    for (const [client, handler] of guards) await client.context.route(ROUTE, handler)
    if (!resume) {
    stage = 'preflight-contacts'; const view = await contacts(a)
    stage = 'preflight-create-dialog'
    await view.getByRole('button', { name: '创建群聊', exact: true }).click()
    const dialog = a.page.getByRole('dialog', { name: '创建群聊', exact: true })
    await dialog.getByRole('textbox', { name: '群聊名称', exact: true }).fill(scope.title)
    const checkboxes = dialog.locator('.member-picker input[type=checkbox]')
    await a.page.waitForFunction(() => !document.querySelector('.contacts-dialog input[placeholder="为群聊起个名字"]')?.disabled, null, { timeout: 45000 })
    stage = 'preflight-eligible-b'; const values = await checkboxes.evaluateAll(nodes => nodes.map(node => node.value))
    if (values.filter(id => id === b.record.userID).length !== 1) {
      await dialog.getByRole('button', { name: '关闭', exact: true }).click()
      checkpoint('group lifecycle pending: B is not an available existing friend; no account or friendship changes made')
      return { status: 'pending', reason: 'Dedicated B must already be an eligible friend of A', ...snapshot() }
    }
    await checkboxes.nth(values.indexOf(b.record.userID)).check()
    assert.deepEqual(await checkboxes.evaluateAll(nodes => nodes.filter(node => node.checked).map(node => node.value)), [b.record.userID])
    stage = 'create-once'; await assertOwner(a); await assertOwner(b); scope.arm('create')
    // Start response capture before clicking. If UI fails after a confirmed ACK,
    // retain the exact server ID for cleanup; never infer identity from a title.
    responseCapture = waiting(a.page, `${BUSINESS}create`, { method: 'POST' }).then(async response => {
      scope.confirmCreate(await businessData(response)); cleanup.status = 'pending'; checkpoint('new group creation acknowledged')
    })
    await Promise.all([responseCapture, dialog.locator('.create-button').click()])
    await dialog.getByRole('status').filter({ hasText: '群聊已创建' }).waitFor({ timeout: 45000 })
    await dialog.getByRole('button', { name: '关闭', exact: true }).click()
    } else {
      stage = 'resume-original-create-only-group'
      checkpoint('resuming only the original response-confirmed group; creation prohibited')
    }
    const first = await manager(a, scope)
    await first.getByRole('button', { name: '关闭管理面板', exact: true }).click()
    checkpoint('new group identity, owner and exact A/B initial roster verified')
    stage = 'new-group-synthetic-text-once'
    await openNewGroupChat(b, scope); await openNewGroupChat(a, scope)
    stage = 'verify-real-creator-attribution'
    const readCreator = () => {
      for (let vm = document.querySelector('.desktop-messages')?.__vueParentComponent; vm; vm = vm.parent) {
        const notice = vm.setupState?.state?.messages?.find(message => Number(message.contentType) === 1501)
        if (notice) {
          const detail = typeof notice.notificationElem?.detail === 'string' ? JSON.parse(notice.notificationElem.detail) : notice.notificationElem?.detail
          return { operator: String(detail?.opUser?.userID || ''), groupID: String(notice.groupID || '') }
        }
      }
      return null
    }
    await b.page.waitForFunction(readCreator, null, { timeout: 30000 })
    const creator = await b.page.evaluate(readCreator)
    assert.deepEqual(creator, { operator: a.record.userID, groupID: scope.snapshot().groupID }, 'Group creation must remain attributed to its real owner, not a server administrator')
    creatorAttribution = { matchesOwner: true, observedFrom: 'B actual type-1501 group notification' }
    checkpoint('real group creation attributed to A; no administrator substitution')
    stage = 'new-group-synthetic-text-once'
    await a.page.getByRole('textbox', { name: '消息内容', exact: true }).fill(marker)
    await assertSelected(a, scope); await assertOwner(b)
    scope.reserveText({ identity: await identity(a), groupID: scope.snapshot().groupID, text: marker })
    checkpoint('group text intent reserved before native composer submission')
    await a.page.evaluate(installStagingGroupSubmitGuard, { groupID: scope.snapshot().groupID, userID: a.record.userID, text: marker })
    await a.page.locator('.composer .send-button').click()
    const sent = a.page.locator('.message-row.self').filter({ hasText: marker })
    await sent.locator('.message-delivery').filter({ hasText: /已发送|已读/ }).waitFor({ timeout: 60000 })
    assert.equal(await sent.count(), 1); textID = await sent.getAttribute('data-message-id'); assert.ok(textID)
    assert.deepEqual(await a.page.evaluate(() => window.__linkxStagingGroupSubmit.record), { allowed: 1, blocked: 0 })
    await b.page.bringToFront(); await assertSelected(b, scope)
    const received = b.page.locator('.message-row:not(.self)').filter({ hasText: marker })
    await received.waitFor({ state: 'visible', timeout: 60000 }); assert.equal(await received.count(), 1)
    assert.equal(await received.getAttribute('data-message-id'), textID)
    textDelivered = true; checkpoint('one scoped synthetic group text delivered once to independent B')
    stage = 'a-clears-only-new-group-history'
    await runStagingClearHistory({ a, b, scope, textID, marker, report, shot, manager, openNewGroupChat, assertOwner })
    bodyIDs = await b.page.locator('.message-row').evaluateAll(nodes => nodes.map(node => node.dataset.messageId).filter(Boolean))
    await shot(b.page, 'group-before-quit')
    stage = 'b-quits-once'
    const panel = await manager(b, scope)
    await panel.getByRole('button', { name: '退出群聊', exact: true }).click()
    const confirmation = b.page.getByRole('alertdialog', { name: '退出群聊', exact: true })
    await confirmation.getByRole('checkbox', { name: '我已了解此操作的影响', exact: true }).check()
    await assertOwner(a); await assertOwner(b); scope.arm('quit')
    const [response] = await Promise.all([waiting(b.page, `${SDK}quit_group`, { method: 'POST' }), confirmation.getByRole('button', { name: '确认', exact: true }).click()])
    assert.equal(response.status(), 200)
    const quit = await response.json(); assert.ok(quit && Number(quit.errCode) === 0, 'SDK must acknowledge the exact single quit request')
    await panel.waitFor({ state: 'hidden', timeout: 45000 })
    checkpoint('dedicated B quit acknowledged by the real SDK endpoint')
    stage = 'b-history-readonly'
    await b.page.locator('.pc-nav-item[title^="消息 ·"]').click()
    await b.page.getByRole('textbox', { name: '搜索会话', exact: true }).fill(scope.snapshot().groupID)
    const row = b.page.locator('.conversation-item')
    await row.waitFor({ state: 'visible', timeout: 45000 }); assert.equal(await row.count(), 1); await row.click()
    await assertSelected(b, scope)
    await b.page.locator('.readonly-panel').getByText('无法在已退出群聊中发送消息', { exact: true }).waitFor({ state: 'visible', timeout: 45000 })
    assert.equal(await b.page.locator('.composer').count(), 0)
    assert.equal(await b.page.getByRole('textbox', { name: '消息内容', exact: true }).count(), 0)
    assert.equal(await b.page.locator('.thread input[type=file]').count(), 0)
    const retained = await b.page.locator('.message-row').evaluateAll(nodes => nodes.map(node => node.dataset.messageId).filter(Boolean))
    assert.ok(bodyIDs.every(id => retained.includes(id)), 'Already-rendered history must remain after leaving')
    assert.ok(textDelivered && retained.includes(textID), 'The actual delivered text, not just an empty conversation, must survive')
    assert.equal(await b.page.locator('.message-row:not(.self)').filter({ hasText: marker }).count(), 1)
    readonly = true; await shot(b.page, 'group-left-readonly')
    report('B retained the exact exited group conversation with no composer or attachment input', { status: 'passed', preservedRenderedMessages: bodyIDs.length, historyContentExercised: bodyIDs.length > 0, ...snapshot() })
  } catch (error) {
    failure = error
    // Only the redacted FIRST line and this script's line/column are retained,
    // never Playwright's multi-line DOM listing, request data or full stack.
    report('group staging stopped without replaying writes', { status: 'failed', ...safeStagingGroupFailure(error), ...snapshot() })
    await Promise.allSettled([shot(a.page, 'groups-failure-a-before-cleanup'), shot(b.page, 'groups-failure-b-before-cleanup')])
  } finally {
    // Wait for the original one-shot response capture, not another create.
    if (responseCapture) await responseCapture.catch(() => {})
    scope.disarm()
    const current = scope.snapshot()
    if (current.groupID) {
      stage = 'a-cleanup-exact-new-group'; cleanup.status = 'pending'
      try {
        await assertOwner(a); await assertOwner(b)
        const open = a.page.locator('.pc-relations')
        if (await open.isVisible()) await open.getByRole('button', { name: '关闭管理面板', exact: true }).click()
        const createDialog = a.page.getByRole('dialog', { name: '创建群聊', exact: true })
        if (await createDialog.isVisible()) await createDialog.getByRole('button', { name: '关闭', exact: true }).click()
        const panel = await manager(a, scope, true)
        await panel.getByRole('button', { name: '解散群聊', exact: true }).click()
        const confirmation = a.page.getByRole('alertdialog', { name: '解散群聊', exact: true })
        await confirmation.getByRole('textbox', { name: '请输入群名称确认', exact: true }).fill(scope.title)
        await assertOwner(a); await assertOwner(b); scope.arm('dissolve'); cleanup.attempted = true
        const [response] = await Promise.all([waiting(a.page, `${BUSINESS}dissolve`, { method: 'POST' }), confirmation.getByRole('button', { name: '确认', exact: true }).click()])
        await businessData(response, { voidSuccess: true }); cleanup.acknowledged = true; cleanup.status = 'acknowledged'
        await panel.waitFor({ state: 'hidden', timeout: 45000 })
        await shot(a.page, 'group-cleanup-acknowledged')
      } catch (error) {
        cleanup.status = cleanup.acknowledged ? 'acknowledged-ui-pending' : 'pending-manual-readback'
        Object.assign(cleanup, safeStagingGroupFailure(error))
      }
    } else if (current.writes.create) cleanup.status = 'unknown-create-outcome-no-id-do-not-recreate'
    checkpoint('group cleanup evidence: only the response-confirmed new group is eligible')
    await a.page.evaluate(() => window.__linkxStagingGroupSubmit?.dispose()).catch(() => {})
    for (const [client, handler] of guards) await client.context.unroute(ROUTE, handler)
  }
  const status = !failure && readonly && textDelivered && creatorAttribution?.matchesOwner && cleanup.status === 'acknowledged' && blocked.length === 0 ? 'passed' : 'failed'
  const result = { status, ...snapshot(), scope: 'Create with existing B initially invited; one synthetic A-to-group text arrives once at B; preserve B history read-only after leaving; A dissolves that exact new group', notExercised: ['Separate add_member invitation', 'Customer groups', 'Other message types', 'Mobile interoperability', 'Server restart persistence'], cleanupReadback: 'business success ACK; no independent post-dissolve database inspection' }
  report('group staging final result', result)
  return result
}
