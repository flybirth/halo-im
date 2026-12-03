import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import { parse, compileScript, compileTemplate } from '@vue/compiler-sfc'

const source = await readFile(new URL('../services/desktopMeetings.js', import.meta.url), 'utf8')
const { MeetingActionError, createDesktopMeetings, copyMeetingInvitation, createMeetingInvitationSender, loadMeetingRecipients, invitationRecipients, meetingInvitation, meetingList, meetingPermissions, meetingRoomUrl, parseMeetingCode, parseMeetingPassword, scheduleTimestamp, sortMeetingAgenda, meetingError, trapMeetingDialogFocus, localScheduleInput, ownsScheduledMeeting } = await import(`data:text/javascript;base64,${Buffer.from(source).toString('base64')}`)
const room = { id: 5, meeting_code: '123456789', status: 'scheduled', title: '设计讨论', scheduled_start_at: '2030-02-01 09:30:00' }
const config = { data: { permissions: { can_start: true, can_join: 1, can_schedule: '1', can_invite: true } } }
const deferred = () => { let resolve, reject; const promise = new Promise((a, b) => { resolve = a; reject = b }); return { promise, resolve, reject } }
let passed = 0
async function test(name, run) { await run(); passed++; process.stdout.write(`PASS ${name}\n`) }

await test('permissions fail closed and normalize only explicit enabled flags', () => {
  assert.deepEqual(meetingPermissions({}), { start: false, join: false, schedule: false, invite: false })
  assert.equal(meetingPermissions({ permissions: { can_join: 'false', can_start: 'true' } }).join, false)
  assert.equal(meetingPermissions(config.data).schedule, true)
})
await test('invitation parsing accepts explicit paste without stripping unrelated text into a code', () => {
  assert.equal(parseMeetingCode('123 456 789'), '123456789')
  assert.equal(parseMeetingCode(meetingInvitation(room)), '123456789')
  assert.throws(() => parseMeetingCode('account123456789wrong'))
  assert.throws(() => parseMeetingCode('1234567890'))
  assert.match(meetingInvitation(room), /北京时间 UTC\+8/)
})
await test('pagination validates payloads and sorting preserves original list', () => {
  assert.throws(() => meetingList({ data: {} }))
  const rows = Array.from({ length: 20 }, (_, i) => ({ ...room, id: i + 1 }))
  assert.equal(meetingList({ data: { data: rows, total: 21, last_page: 2 } }, 1).hasMore, true)
  assert.equal(meetingList({ data: { data: [room], total: 21, last_page: 2 } }, 2).hasMore, false)
  const values = [{ ...room, status: 'ended' }, room, { ...room, status: 'active' }]
  assert.deepEqual(sortMeetingAgenda(values).map(row => row.status), ['active', 'scheduled', 'ended'])
  assert.equal(values[0].status, 'ended')
})
await test('copy success waits for clipboard; failure and late owner changes do not report success', async () => {
  const gate = deferred(); let completed = false
  const copying = copyMeetingInvitation(room, () => gate.promise).then(() => { completed = true })
  await Promise.resolve(); assert.equal(completed, false); gate.resolve(); await copying; assert.equal(completed, true)
  await assert.rejects(copyMeetingInvitation(room, async () => { throw Error('denied') }))
  let current = true
  assert.equal(await copyMeetingInvitation(room, async () => { current = false }, () => current), false)
})
await test('quick create uses unchanged contract and never automatically replays a write', async () => {
  const calls = []; const api = createDesktopMeetings({ get: async () => config, post: async (...args) => { calls.push(args); throw Error('uncertain') } })
  await assert.rejects(api.create({ title: '测试', password: '' }))
  assert.equal(calls.length, 1)
  assert.equal(calls[0][0], '/front/api/meeting/create')
  assert.deepEqual(calls[0][2], { silent: true, ignoreAuthExpired: true })
})
await test('fresh permission and duplicate guards precede mutation', async () => {
  let posts = 0
  const forbidden = createDesktopMeetings({ get: async () => ({ data: { permissions: {} } }), post: async () => { posts++ } })
  await assert.rejects(forbidden.create({ title: '测试' })); assert.equal(posts, 0)
  const gate = deferred()
  const api = createDesktopMeetings({ get: async () => config, post: async () => { posts++; return gate.promise } })
  const first = api.create({ title: '测试' }); await Promise.resolve(); await Promise.resolve()
  await assert.rejects(api.create({ title: '再次点击' })); gate.resolve({ data: room }); await first; assert.equal(posts, 1)
})
await test('deactivate/reactivate and owner switch abort late work before a POST', async () => {
  const gate = deferred(); let epoch = 1, posts = 0
  const api = createDesktopMeetings({ get: () => gate.promise, post: async () => { posts++ }, scope: () => epoch })
  const creating = api.create({ title: '测试' }); epoch = 3; gate.resolve(config)
  await assert.rejects(creating); assert.equal(posts, 0)
  let owner = true
  const changed = createDesktopMeetings({ get: async () => { owner = false; return config }, post: async () => { posts++ }, current: () => owner })
  await assert.rejects(changed.create({ title: '测试' })); assert.equal(posts, 0)
})
await test('joining verifies existing room without posting a premature duplicate join', async () => {
  const calls = []; let posts = 0
  const api = createDesktopMeetings({ get: async (route) => { calls.push(route); return route.endsWith('/config') ? config : { data: room } }, post: async () => { posts++ } })
  assert.equal((await api.prepareJoin('123456789')).id, 5)
  assert.deepEqual(calls, ['/front/api/meeting/config', '/front/api/meeting/status'])
  assert.equal(posts, 0)
  assert.match(meetingRoomUrl(room), /^\/pages\/meeting\/room\?meeting_code=123456789/)
})
await test('creator may re-enter their own room but other users cannot bypass join permission', async () => {
  let owner = 'creator'
  const api = createDesktopMeetings({ get: async route => route.endsWith('/config') ? { data: { permissions: { can_join: false } } } : { data: { ...room, creator_id: 'creator' } }, post: async () => { throw Error('must not write') }, getOwner: () => owner })
  assert.equal((await api.prepareJoin('123456789')).creator_id, 'creator')
  owner = 'other'
  await assert.rejects(api.prepareJoin('123456789'))
})
await test('password-protected join stays on the form until a password is supplied', async () => {
  const locked = { ...room, has_password: true, creator_id: 'host' }
  const guest = createDesktopMeetings({ get: async route => route.endsWith('/config') ? config : { data: locked }, post: async () => { throw Error('must not write') }, getOwner: () => 'guest' })
  await assert.rejects(guest.prepareJoin('123456789'), /请输入会议密码/)
  assert.equal((await guest.prepareJoin('123456789', 'secret')).id, 5)
  const host = createDesktopMeetings({ get: async route => route.endsWith('/config') ? config : { data: locked }, post: async () => { throw Error('must not write') }, getOwner: () => 'host' })
  await assert.rejects(host.prepareJoin('123456789'), /请输入会议密码/)
  assert.equal((await host.prepareJoin('123456789', 'secret')).creator_id, 'host')
})
await test('invitation paste extracts a single labelled password', () => {
  assert.equal(parseMeetingPassword('会议号：123456789\n入会密码：ab12'), 'ab12')
  assert.equal(parseMeetingPassword('会议密码: secret-key'), 'secret-key')
  assert.equal(parseMeetingPassword('如有会议密码，请向邀请人获取。'), '')
  assert.equal(parseMeetingPassword('入会密码：one\n入会密码：two'), '')
  assert.equal(parseMeetingPassword('123456789'), '')
})
await test('meetingError keeps password failures distinct from permission changes', () => {
  const denied = new Error('会议密码错误'); denied.statusCode = 403
  assert.equal(meetingError(denied), '会议密码错误')
  assert.equal(meetingError(new MeetingActionError('请输入会议密码')), '请输入会议密码')
  const forbidden = new Error('forbidden'); forbidden.statusCode = 403
  assert.equal(meetingError(forbidden), '会议权限已改变，请刷新后重试')
})
await test('schedule validates impossible/past dates and converts local time to server timezone', async () => {
  assert.throws(() => scheduleTimestamp('2030-02-31T12:00', 0))
  assert.throws(() => scheduleTimestamp('2000-01-01T12:00'))
  const stamp = scheduleTimestamp('2030-02-01T12:00', 0)
  assert.equal(new Date(stamp.replace(' ', 'T') + '+08:00').getTime(), new Date('2030-02-01T12:00').getTime())
  let sent
  const api = createDesktopMeetings({ get: async () => config, post: async (...args) => { sent = args; return { data: room } } })
  await api.schedule({ title: '预约', start: '2030-02-01T12:00' })
  assert.equal(sent[0], '/front/api/meeting/schedule'); assert.equal(sent[1].scheduled_start_at, stamp)
})
await test('invitation refresh never enters media and rejects ended rooms', async () => {
  let status = 'scheduled', writes = 0
  const api = createDesktopMeetings({ get: async route => route.endsWith('/config') ? config : { data: { ...room, status } }, post: async () => { writes++ } })
  assert.equal((await api.invitation(room)).meeting_code, room.meeting_code)
  status = 'ended'; await assert.rejects(api.invitation(room)); assert.equal(writes, 0)
})
const scheduled = { ...room, creator_id: 'owner', created_mode: 'scheduled', max_participants: 40, scheduled_duration_minutes: 90 }
await test('scheduled edit/cancel eligibility requires a real own pending appointment', () => {
  assert.equal(ownsScheduledMeeting(scheduled, 'owner'), true)
  for (const row of [{ ...scheduled, status: 'active' }, { ...scheduled, created_mode: 'quick' }, { ...scheduled, creator_id: 'other' }, { ...scheduled, id: 0 }]) assert.equal(ownsScheduledMeeting(row, 'owner'), false)
  assert.equal(ownsScheduledMeeting(scheduled, ''), false)
  assert.equal(scheduleTimestamp(localScheduleInput(scheduled.scheduled_start_at), 0), '2030-02-01 09:30:00')
})
await test('editing preparation is read-only and checks fresh owner, status and permission', async () => {
  const reads = []; let writes = 0, snapshot = scheduled
  const api = createDesktopMeetings({ getOwner: () => 'owner', get: async route => { reads.push(route); return route.endsWith('/config') ? config : { data: snapshot } }, post: async () => { writes++ } })
  assert.equal((await api.prepareEdit(scheduled)).id, scheduled.id)
  assert.deepEqual(reads, ['/front/api/meeting/config', '/front/api/meeting/status'])
  snapshot = { ...scheduled, status: 'active' }; await assert.rejects(api.prepareEdit(scheduled))
  snapshot = { ...scheduled, creator_id: 'other' }; await assert.rejects(api.prepareEdit(scheduled))
  snapshot = { ...scheduled, id: 77 }; await assert.rejects(api.prepareEdit(scheduled))
  const forbidden = createDesktopMeetings({ getOwner: () => 'owner', get: async () => ({ data: { permissions: { can_schedule: false } } }), post: async () => { writes++ } })
  await assert.rejects(forbidden.prepareEdit(scheduled)); assert.equal(writes, 0)
})
await test('schedule update retains ID, room limits and password through unchanged request fields', async () => {
  const writes = []
  const api = createDesktopMeetings({ getOwner: () => 'owner', get: async route => route.endsWith('/config') ? config : { data: scheduled }, post: async (...args) => { writes.push(args); return { data: { ...scheduled, title: '更新的主题' } } } })
  const result = await api.updateSchedule(scheduled, { title: ' 更新的主题 ', start: '2030-02-02T15:30', password: 'must-not-change' })
  assert.equal(result.id, scheduled.id); assert.equal(writes.length, 1)
  assert.equal(writes[0][0], '/front/api/meeting/schedule/update')
  assert.deepEqual(writes[0][1], { meeting_id: '5', title: '更新的主题', scheduled_start_at: scheduleTimestamp('2030-02-02T15:30', 0), max_participants: 40, duration_minutes: 90 })
  assert.deepEqual(writes[0][2], { silent: true, ignoreAuthExpired: true })
  assert.equal(scheduled.title, '设计讨论')
})
await test('cancel is allowed to the owner after schedule permission revocation and preserves history identity', async () => {
  const reads = [], writes = []
  const api = createDesktopMeetings({ getOwner: () => 'owner', get: async route => { reads.push(route); return { data: scheduled } }, post: async (...args) => { writes.push(args); return { data: { ...scheduled, status: 'cancelled' } } } })
  const result = await api.cancelSchedule(scheduled)
  assert.equal(result.status, 'cancelled'); assert.equal(result.id, 5)
  assert.deepEqual(reads, ['/front/api/meeting/status'])
  assert.equal(writes[0][0], '/front/api/meeting/schedule/cancel')
  assert.deepEqual(writes[0][1], { meeting_id: '5', id: '5' })
  assert.deepEqual(writes[0][2], { silent: true, ignoreAuthExpired: true })
})
await test('update rejects revoked grant, invalid time or missing limits without a write', async () => {
  let writes = 0, allowed = false, snapshot = scheduled
  const api = createDesktopMeetings({ getOwner: () => 'owner', get: async route => route.endsWith('/config') ? { data: { permissions: { can_schedule: allowed } } } : { data: snapshot }, post: async () => { writes++ } })
  const fields = { title: '更新', start: '2030-02-02T15:30' }
  await assert.rejects(api.updateSchedule(scheduled, fields))
  allowed = true; await assert.rejects(api.updateSchedule(scheduled, { ...fields, start: '2000-01-01T10:00' }))
  snapshot = { ...scheduled, max_participants: 0 }; await assert.rejects(api.updateSchedule(scheduled, fields))
  assert.equal(writes, 0)
})
await test('cancel rejects changed status/ownership and stale scope before writing', async () => {
  let writes = 0, snapshot = { ...scheduled, status: 'active' }
  const api = createDesktopMeetings({ getOwner: () => 'owner', get: async () => ({ data: snapshot }), post: async () => { writes++ } })
  await assert.rejects(api.cancelSchedule(scheduled))
  snapshot = { ...scheduled, creator_id: 'other' }; await assert.rejects(api.cancelSchedule(scheduled))
  const gate = deferred(); let epoch = 1
  const stale = createDesktopMeetings({ getOwner: () => 'owner', scope: () => epoch, get: () => gate.promise, post: async () => { writes++ } })
  const cancel = stale.cancelSchedule(scheduled); epoch++; gate.resolve({ data: scheduled }); await assert.rejects(cancel)
  assert.equal(writes, 0)
})
await test('update and cancel share a duplicate-action lock; write failures are not replayed', async () => {
  const gate = deferred(); let writes = 0
  const api = createDesktopMeetings({ getOwner: () => 'owner', get: async route => route.endsWith('/config') ? config : { data: scheduled }, post: async () => { writes++; return gate.promise } })
  const cancel = api.cancelSchedule(scheduled)
  await Promise.resolve(); await Promise.resolve()
  await assert.rejects(api.cancelSchedule(scheduled))
  await assert.rejects(api.updateSchedule(scheduled, { title: '更新', start: '2030-02-02T15:30' }))
  gate.reject({ statusCode: 401 }); await assert.rejects(cancel)
  assert.equal(writes, 1); assert.equal(scheduled.status, 'scheduled')
})
await test('unknown update/cancel responses and late successful writes are not shown as success', async () => {
  let reply = { ...scheduled, id: 99 }, valid = true
  const api = createDesktopMeetings({ getOwner: () => 'owner', current: () => valid, get: async () => ({ data: scheduled }), post: async () => ({ data: reply }) })
  await assert.rejects(api.cancelSchedule(scheduled))
  reply = scheduled; await assert.rejects(api.cancelSchedule(scheduled))
  const late = createDesktopMeetings({ getOwner: () => 'owner', current: () => valid, get: async () => ({ data: scheduled }), post: async () => { valid = false; return { data: { ...scheduled, status: 'cancelled' } } } })
  await assert.rejects(late.cancelSchedule(scheduled))
})
await test('recipient invite uses real compatible card, validates membership, retries original message only', async () => {
  const target = { type: 'friend', id: 'friend', name: '好友' }; let creates = 0, sent = 0
  const original = { clientMsgID: 'original' }, attempts = []
  const sdk = {
    getLoginUserIDSync: () => 'owner', isIMSessionReady: () => true,
    getFriendList: async () => ({ data: [{ friendUserID: 'friend', nickname: '好友' }] }), getJoinedGroupList: async () => ({ data: [{ groupID: 'group', groupName: '群' }] }),
    getOneConversation: async () => ({}), createCustomMessage: async data => { creates++; assert.equal(JSON.parse(data).customType, 220); return original },
    sendMessage: async fields => { sent++; attempts.push(fields.message); if (sent === 1) throw Error('failed'); return { ...original, status: 2 } },
  }
  const send = createMeetingInvitationSender({ sdk, getOwner: () => 'owner', current: () => true, refreshInvitation: async () => room })
  await assert.rejects(send(target), error => error.deliveryUnknown === true && /尚未确认/.test(meetingError(error))); await send(target)
  assert.equal(creates, 1); assert.equal(attempts[0], attempts[1]); await assert.rejects(send(target))
  await assert.rejects(send({ id: 'removed', type: 'friend' })); assert.equal(sent, 2)
  assert.equal(invitationRecipients(await sdk.getFriendList(), await sdk.getJoinedGroupList()).length, 2)
})
await test('invitation ignores late SDK results after account switch', async () => {
  let valid = true, sends = 0
  const sdk = { getLoginUserIDSync: () => 'owner', isIMSessionReady: () => true, getFriendList: async () => ({ data: [{ friendUserID: 'friend' }] }), getJoinedGroupList: async () => [], getOneConversation: async () => { valid = false }, createCustomMessage: async () => ({ clientMsgID: 'id' }), sendMessage: async () => { sends++ } }
  const send = createMeetingInvitationSender({ sdk, getOwner: () => 'owner', current: () => valid, refreshInvitation: async () => room })
  await assert.rejects(send({ type: 'friend', id: 'friend' })); assert.equal(sends, 0)
  assert.equal(meetingError(new Error('token=secret url raw')), '操作未完成，请稍后重试')
})
await test('meeting recipient list accepts friendInfo-wrapped SDK rows without losing existing flat rows', () => {
  assert.deepEqual(invitationRecipients({ data: [{ friendInfo: { friendUserID: 'wrapped', remark: '备注' } }, { userID: 'flat', nickname: '昵称' }] }, []), [
    { id: 'wrapped', type: 'friend', name: '备注' }, { id: 'flat', type: 'friend', name: '昵称' },
  ])
})
const inviteTarget = { type: 'friend', id: 'friend' }
function invitationSDK(overrides = {}) {
  return {
    getLoginUserIDSync: () => 'owner', isIMSessionReady: () => true,
    getFriendList: async () => ({ data: [{ friendUserID: 'friend' }] }), getJoinedGroupList: async () => ({ data: [] }),
    getOneConversation: async () => ({}), createCustomMessage: async () => ({ clientMsgID: 'stable', sendID: 'owner' }),
    sendMessage: async () => ({ clientMsgID: 'stable', sendID: 'owner', status: 2 }), ...overrides,
  }
}
const invitationSender = (sdk, extra = {}) => createMeetingInvitationSender({ sdk, getOwner: () => 'owner', current: () => true, refreshInvitation: async () => room, ...extra })
await test('SDK owner and ready gate block every recipient/send entry before SDK calls without blocking HTTP meeting reads', async () => {
  for (const overrides of [{ getLoginUserIDSync: () => 'other' }, { isIMSessionReady: () => false }, { isIMSessionReady: undefined }, { getLoginUserIDSync: undefined }]) {
    let calls = 0
    const sdk = invitationSDK({ ...overrides, getFriendList: async () => { calls++; return [] }, getJoinedGroupList: async () => { calls++; return [] } })
    await assert.rejects(loadMeetingRecipients({ sdk, getOwner: () => 'owner', current: () => true }), /消息服务正在连接/)
    await assert.rejects(invitationSender(sdk)(inviteTarget), /消息服务正在连接/)
    assert.equal(calls, 0)
  }
  let reads = 0
  const api = createDesktopMeetings({ current: () => true, getOwner: () => 'owner', get: async () => { reads++; return { data: [room] } } })
  assert.equal((await api.list('mine', 1)).items.length, 1); assert.equal(reads, 1)
})
await test('every async SDK stage rechecks business owner, SDK owner and ready before a later stage', async () => {
  for (const stage of ['getFriendList', 'getJoinedGroupList', 'getOneConversation', 'createCustomMessage', 'sendMessage']) {
    for (const change of ['business', 'sdk', 'ready']) {
      let owner = 'owner', sdkOwner = 'owner', ready = true, sends = 0
      const sdk = invitationSDK({ getLoginUserIDSync: () => sdkOwner, isIMSessionReady: () => ready, sendMessage: async () => { sends++; return { clientMsgID: 'stable', status: 2 } } })
      const original = sdk[stage]
      sdk[stage] = async (...args) => { const result = await original(...args); if (change === 'business') owner = 'other'; else if (change === 'sdk') sdkOwner = 'other'; else ready = false; return result }
      const send = invitationSender(sdk, { getOwner: () => owner })
      await assert.rejects(send(inviteTarget))
      assert.equal(sends, stage === 'sendMessage' ? 1 : 0, `${stage}/${change}`)
    }
  }
})
await test('invalid roster/conversation/create envelopes never reach send and do not leak server text', async () => {
  for (const stage of ['getFriendList', 'getJoinedGroupList', 'getOneConversation', 'createCustomMessage']) {
    let sends = 0
    const sdk = invitationSDK({ [stage]: async () => ({ errCode: 1002, errMsg: 'secret token', data: { clientMsgID: 'stable' } }), sendMessage: async () => { sends++ } })
    await assert.rejects(invitationSender(sdk)(inviteTarget), error => !meetingError(error).includes('secret'))
    assert.equal(sends, 0)
  }
  assert.throws(() => invitationRecipients({ errCode: 1002, data: [] }, []))
  assert.throws(() => invitationRecipients(null, []))
  assert.deepEqual(invitationRecipients({ errCode: 0, data: '[]' }, []), [])
  let sends = 0
  await assert.rejects(invitationSender(invitationSDK({ createCustomMessage: async () => ({ clientMsgID: 'stable', sendID: 'other' }), sendMessage: async () => { sends++ } }))(inviteTarget))
  assert.equal(sends, 0)
})
await test('empty, mismatched, failed or error ACK never succeeds; explicit retry keeps the same original ID', async () => {
  for (const invalid of [undefined, null, {}, { errCode: 1002, data: { clientMsgID: 'stable', status: 2 } }, { data: { errCode: 1002, clientMsgID: 'stable' } }, { clientMsgID: 'different', status: 2 }, { clientMsgID: 'stable', sendID: 'other' }, { clientMsgID: 'stable', status: 1 }, { clientMsgID: 'stable', status: 3 }]) {
    let creates = 0, sends = 0; const attempts = []
    const sdk = invitationSDK({ createCustomMessage: async () => { creates++; return { data: { clientMsgID: 'stable' } } }, sendMessage: async fields => { sends++; attempts.push(fields.message); return sends === 1 ? invalid : { errCode: 0, data: JSON.stringify({ clientMsgID: 'stable', sendID: 'owner', status: 2 }) } } })
    const send = invitationSender(sdk)
    await assert.rejects(send(inviteTarget), error => error.deliveryUnknown === true && /先查看聊天记录/.test(meetingError(error)))
    assert.equal(sends, 1, 'no automatic retry')
    assert.equal(await send(inviteTarget), true); assert.equal(creates, 1); assert.equal(attempts[0], attempts[1]); assert.equal(attempts[1].clientMsgID, 'stable')
    await assert.rejects(send(inviteTarget), /已向此联系人发送邀请/); assert.equal(sends, 2)
  }
})
await test('in-flight invitation remains single-flight and does not accept a late ACK from a changed invitation', async () => {
  let sends = 0, valid = true; const ack = deferred()
  const send = invitationSender(invitationSDK({ sendMessage: async () => { sends++; return ack.promise } }), { current: () => valid })
  const first = send(inviteTarget)
  await assert.rejects(send(inviteTarget), /正在发送/)
  for (let tick = 0; tick < 20 && !sends; tick++) await Promise.resolve()
  assert.equal(sends, 1); valid = false; ack.resolve({ clientMsgID: 'stable', status: 2 })
  await assert.rejects(first); assert.equal(sends, 1)
})
await test('dialog keyboard focus wraps in both directions and ignores non-tab keys', () => {
  let focused = '', prevented = 0
  const element = name => ({ hidden: false, getAttribute: () => null, getClientRects: () => [{}], focus: () => { focused = name } })
  const first = element('first'), last = element('last')
  const dialog = { querySelectorAll: () => [first, last], ownerDocument: { activeElement: last }, focus: () => { focused = 'dialog' } }
  const event = { key: 'Tab', shiftKey: false, currentTarget: dialog, preventDefault: () => { prevented++ } }
  trapMeetingDialogFocus(event); assert.equal(focused, 'first')
  dialog.ownerDocument.activeElement = first; event.shiftKey = true
  trapMeetingDialogFocus(event); assert.equal(focused, 'last')
  event.key = 'Enter'; trapMeetingDialogFocus(event); assert.equal(prevented, 2)
  event.key = 'Tab'; dialog.querySelectorAll = () => []
  trapMeetingDialogFocus(event); assert.equal(focused, 'dialog')
})
await test('shared room forwards a trimmed and bounded display name through the unchanged join field', async () => {
  const roomSource = await readFile(new URL('../../pages/meeting/room.vue', import.meta.url), 'utf8')
  const declaration = roomSource.match(/const requestedDisplayName = ([^\n]+)/)?.[1]
  assert.ok(declaration)
  const normalize = new Function('options', `return ${declaration}`)
  assert.equal(normalize({ display_name: '  名称  ' }), '名称')
  assert.equal(normalize({}), '')
  assert.equal([...normalize({ display_name: '😀'.repeat(100) })].length, 80)
  assert.match(roomSource, /joinMeeting\(\{ meeting_code: code\.value, password: meetingPassword\.value, display_name: requestedDisplayName \}/)
  assert.match(roomSource, /joinMeetingWithPassword\(requestedDisplayName\)/)
  assert.match(roomSource, /meetingJoinNeedsPassword\(preview, uid\)/)
  const init = roomSource.match(/async function initializeMeeting[\s\S]*?\n  \} catch \(error\) \{/)
  assert.ok(init)
  assert.ok(init[0].indexOf('joinMeetingWithPassword') < init[0].indexOf('connectTencentWeb'))
  assert.ok(init[0].indexOf('joinMeetingWithPassword') < init[0].indexOf('connectNative'))
})
await test('Vue script/template compile and invitation-to-form integration are valid', async () => {
  const code = await readFile(new URL('../components/DesktopMeetings.vue', import.meta.url), 'utf8')
  const { descriptor, errors } = parse(code)
  assert.deepEqual(errors, [])
  const script = compileScript(descriptor, { id: 'desktop-meetings' })
  const compiled = compileTemplate({ source: descriptor.template.content, filename: 'DesktopMeetings.vue', id: 'desktop-meetings', compilerOptions: { bindingMetadata: script.bindings } })
  assert.deepEqual(compiled.errors, [])
  assert.match(code, /await api\.prepareJoin\(input.code, input.password\)/)
  assert.match(code, /parseMeetingPassword/)
  assert.match(code, /emit\('navigate', \{ url: meetingRoomUrl/)
  assert.match(code, /defineExpose\(\{ openInvitation, openRoute, openInvite \}\)/)
  const openInvitationBody = code.match(/function openInvitation\(code\) \{([\s\S]*?)\n\}/)[1]
  assert.match(openInvitationBody, /openForm\('join'/)
  assert.doesNotMatch(openInvitationBody, /api\.|emit\(|joinMeeting|post\(/)
  const openCancelBody = code.match(/function openCancel\(row, event\) \{([\s\S]*?)\n\}/)[1]
  assert.doesNotMatch(openCancelBody, /api\.|post\(/)
  assert.match(code, /@click="confirmCancel"/)
  assert.match(code, /await api\.cancelSchedule\(target\)/)
  assert.match(code, /await api\.updateSchedule\(\{ \.\.\.editTarget\.value \}, input\)/)
  assert.match(code, /await loadMeetingRecipients\(\{ sdk, getOwner: getIMUserID/)
  assert.doesNotMatch(code, /sdk\.(getFriendList|getJoinedGroupList|sendMessage|createCustomMessage)\(/)
  assert.doesNotMatch(code, /<iframe|mock|fixture|TODO/)
})
process.stdout.write(`Desktop meetings: ${passed} behavioral groups passed (offline only).\n`)
