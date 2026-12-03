// Browser desktop meeting workflows. All business routes remain the existing
// contract; dependencies are injected so regressions do not contact a server.
const root = '/front/api/meeting'
const terminal = new Set(['ended', 'cancelled', 'expired'])
const enabled = value => value === true || value === 1 || value === '1'

export class MeetingActionError extends Error {
  constructor(message) { super(message); this.userMessage = message }
}

export function meetingError(error, fallback = '操作未完成，请稍后重试') {
  if (error instanceof MeetingActionError) return error.userMessage
  if (Number(error?.statusCode || error?.code) === 401) return '登录状态已失效，请重新登录'
  const message = String(error?.message || error?.userMessage || '')
  if (/会议密码|meeting password/i.test(message)) return /required|请输入/.test(message) ? '请输入会议密码' : '会议密码错误'
  if (Number(error?.statusCode || error?.code) === 403) return '会议权限已改变，请刷新后重试'
  return fallback
}

export function meetingDialogTargets(dialog) {
  return [...(dialog?.querySelectorAll('button:not([disabled]), input:not([disabled]), textarea:not([disabled]), select:not([disabled]), a[href], [tabindex="0"]') || [])]
    .filter(element => !element.hidden && element.getAttribute?.('aria-hidden') !== 'true' && element.getClientRects().length > 0)
}

export function trapMeetingDialogFocus(event) {
  if (event.key !== 'Tab') return
  const dialog = event.currentTarget, targets = meetingDialogTargets(dialog)
  const active = dialog?.ownerDocument?.activeElement
  const first = targets[0], last = targets.at(-1)
  if (!first) { event.preventDefault(); dialog?.focus(); return }
  if (!targets.includes(active) || (event.shiftKey && active === first) || (!event.shiftKey && active === last)) {
    event.preventDefault()
    ;(event.shiftKey ? last : first).focus()
  }
}

export function unwrapMeeting(response) {
  const value = response?.data ?? response
  if (!value || typeof value !== 'object' || Array.isArray(value)) {
    throw new MeetingActionError('会议信息暂不可用，请刷新后重试')
  }
  return value
}

export function meetingPermissions(config) {
  const source = config?.permissions || {}
  return Object.fromEntries(['start', 'join', 'schedule', 'invite'].map(key => [key, enabled(source[`can_${key}`])]))
}

export function meetingList(response, page = 1) {
  const value = response?.data ?? response
  const rows = Array.isArray(value) ? value : value?.data ?? value?.items
  if (!Array.isArray(rows)) throw new MeetingActionError('会议列表暂不可用，请重试')
  const items = rows.filter(row => row && typeof row === 'object' && /^\d{6,9}$/.test(String(row.meeting_code || '')))
  const last = Number(value?.last_page || value?.lastPage || 0)
  const total = Number(value?.total)
  return { items, hasMore: rows.length >= 20 && (!last || page < last) && (!Number.isFinite(total) || page * 20 < total) }
}

export function meetingKey(row) { return String(row.meeting_id || row.id || row.meeting_code || '') }
export function meetingStatus(row) {
  return ({ scheduled: '待开始', created: '未开始', active: '进行中', ended: '已结束', cancelled: '已取消', expired: '已过期' })[row?.status] || '状态待确认'
}
export function isMeetingOpen(row) { return ['scheduled', 'created', 'active'].includes(row?.status) }
export function ownsScheduledMeeting(row, owner) {
  return Boolean(owner) && String(row?.creator_id || '') === String(owner)
    && row?.status === 'scheduled' && row?.created_mode === 'scheduled'
    && /^[1-9]\d{0,18}$/.test(String(row?.meeting_id || row?.id || ''))
}
export function sortMeetingAgenda(rows) {
  const rank = row => row.status === 'active' ? 0 : row.status === 'scheduled' ? 1 : row.status === 'created' ? 2 : 3
  return [...rows].sort((a, b) => rank(a) - rank(b) || (a.status === 'scheduled' ? String(a.scheduled_start_at || '').localeCompare(String(b.scheduled_start_at || '')) : 0))
}

// Backend timestamps without an offset are Asia/Shanghai, not browser-local.
export function meetingTime(raw) {
  if (!raw) return ''
  const normalized = String(raw).replace(' ', 'T')
  const date = new Date(/(?:Z|[+-]\d{2}:?\d{2})$/.test(normalized) ? normalized : `${normalized}+08:00`)
  if (!Number.isFinite(date.getTime())) return ''
  return new Intl.DateTimeFormat('zh-CN', { timeZone: 'Asia/Shanghai', year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hour12: false }).format(date)
}

export function parseMeetingCode(input) {
  const text = String(input || '').trim()
  const labelled = text.match(/会议号\s*[:：]?\s*([\d\s-]{6,15})/)
  const digits = (labelled ? labelled[1] : text).replace(/[\s-]/g, '')
  if (!/^\d{6,9}$/.test(digits)) throw new MeetingActionError('请输入 6–9 位会议号，或粘贴完整邀请')
  return digits
}

export function parseMeetingPassword(input) {
  const text = String(input || '')
  if (text.length > 4096) return ''
  const matches = [...text.matchAll(/^\s*(?:入会密码|会议密码)[：:][ \t]*(\S.*?)\s*$/gm)]
  if (matches.length !== 1) return ''
  const password = String(matches[0][1] || '').trim()
  if (!password || password.length > 64 || password.includes('邀请人')) return ''
  return password
}

export function meetingInvitation(row) {
  const code = parseMeetingCode(row?.meeting_code)
  const time = meetingTime(row.scheduled_start_at || row.started_at)
  const password = String(row.meeting_password || row.password || '')
  return [
    '邀请你加入 LINKX 会议', `会议主题：${String(row.title || 'LINKX 会议')}`,
    ...(time ? [`会议时间：${time}（北京时间 UTC+8）`] : []),
    `会议号：${code}`, ...(password ? [`入会密码：${password}`] : []),
    '打开 linkx → 会议 → 加入会议，粘贴会议号或完整邀请。',
  ].join('\n')
}

export async function copyMeetingInvitation(row, writeText, current = () => true) {
  if (!current()) throw new MeetingActionError('账号已改变，请重新打开邀请')
  const text = meetingInvitation(row)
  await writeText(text)
  if (!current()) return false
  return true
}

function meetingSDKData(response) {
  let value = response
  for (let depth = 0; depth < 6; depth++) {
    if (typeof value === 'string') {
      try { value = JSON.parse(value) } catch { throw new MeetingActionError('消息服务返回异常，请稍后重试') }
    }
    if (value && typeof value === 'object' && !Array.isArray(value)) {
      if ((value.errCode != null && Number(value.errCode) !== 0)
        || (value.code != null && ![0, 200].includes(Number(value.code)))) {
        throw new MeetingActionError('消息服务未完成操作，请稍后重试')
      }
      if (Object.prototype.hasOwnProperty.call(value, 'data')) { value = value.data; continue }
    }
    return value
  }
  throw new MeetingActionError('消息服务返回异常，请稍后重试')
}

// HTTP meeting reads do not depend on OpenIM. Gate only calls entering the SDK,
// checking both the business session and the SDK's in-memory login after awaits.
function meetingSDKGuard({ sdk, current, getOwner }) {
  const owner = String(getOwner?.() || '')
  const check = () => {
    if (!current() || !owner || String(getOwner?.() || '') !== owner) throw new MeetingActionError('账号或邀请已改变，请重新打开')
    if (String(sdk.getLoginUserIDSync?.() || '') !== owner || sdk.isIMSessionReady?.() !== true) {
      throw new MeetingActionError('消息服务正在连接，请稍后重试')
    }
  }
  const call = async operation => { check(); const value = await operation(); check(); return meetingSDKData(value) }
  return { owner, check, call }
}

export function invitationRecipients(friendsResponse, groupsResponse) {
  const rows = response => {
    const value = meetingSDKData(response)
    if (!Array.isArray(value)) throw new MeetingActionError('联系人加载失败，请重试')
    return value.filter(row => row && typeof row === 'object')
  }
  const friends = rows(friendsResponse).map(item => item.friendInfo || item).filter(row => row && typeof row === 'object')
    .map(row => ({ id: String(row.friendUserID || row.userID || ''), type: 'friend', name: String(row.remark || row.nickname || '好友') }))
  const groups = rows(groupsResponse).map(row => ({ id: String(row.groupID || ''), type: 'group', name: String(row.groupName || '群聊') }))
  const unique = new Map()
  for (const row of [...friends, ...groups]) if (row.id) unique.set(`${row.type}:${row.id}`, row)
  return [...unique.values()]
}

export async function loadMeetingRecipients({ sdk, current, getOwner }) {
  const gate = meetingSDKGuard({ sdk, current, getOwner })
  const [friends, groups] = await Promise.all([
    gate.call(() => sdk.getFriendList()), gate.call(() => sdk.getJoinedGroupList()),
  ])
  gate.check()
  return invitationRecipients(friends, groups)
}

export function createMeetingInvitationSender({ sdk, current, getOwner, refreshInvitation, groupSessionType = 3, customType = 220 }) {
  let pending = false
  const messages = new Map(), sent = new Set()
  const gate = meetingSDKGuard({ sdk, current, getOwner }), check = gate.check
  return async target => {
    check()
    const key = `${target.type}:${target.id}`
    if (pending) throw new MeetingActionError('邀请正在发送，请稍候')
    if (sent.has(key)) throw new MeetingActionError('已向此联系人发送邀请')
    pending = true
    try {
      const [recipients, row] = await Promise.all([loadMeetingRecipients({ sdk, current, getOwner }), refreshInvitation()])
      check()
      if (!recipients.some(item => `${item.type}:${item.id}` === key)) throw new MeetingActionError('好友或群聊状态已改变，请重新选择')
      const group = target.type === 'group', sessionType = group ? groupSessionType : 1
      await gate.call(() => sdk.getOneConversation({ sourceID: target.id, sessionType }))
      let original = messages.get(key)
      if (!original) {
        const payload = { protocol: 'linkx.meeting.invite.v1', customType, meeting_id: meetingKey(row), meeting_code: parseMeetingCode(row.meeting_code), title: row.title || 'LINKX 会议', meeting_type: 'video', started_at: row.started_at || row.scheduled_start_at || '', expires_at: row.expires_at || '' }
        const message = await gate.call(() => sdk.createCustomMessage(JSON.stringify(payload), payload.protocol, meetingInvitation(row)))
        check()
        if (!message?.clientMsgID || (message.sendID && String(message.sendID) !== gate.owner)) throw new MeetingActionError('未能准备会议邀请，请重试')
        original = { message, id: String(message.clientMsgID) }
        messages.set(key, original)
      }
      check()
      if (String(original.message.clientMsgID) !== original.id) throw new MeetingActionError('原邀请状态已改变，请先核对聊天记录')
      let submitted = false
      try {
        const ack = await gate.call(() => {
          submitted = true
          return sdk.sendMessage({ recvID: group ? '' : target.id, groupID: group ? target.id : '', message: original.message, offlinePushInfo: { title: '会议邀请', desc: `${row.title || 'LINKX 会议'} · 会议号 ${row.meeting_code}`, iOSPushSound: 'linkx-message.wav' } })
        })
        check()
        if (!ack?.clientMsgID || String(ack.clientMsgID) !== original.id
          || (ack.sendID && String(ack.sendID) !== gate.owner)
          || (ack.status != null && Number(ack.status) !== 2)) throw new Error('Unconfirmed invitation acknowledgement')
      } catch (error) {
        if (!submitted) throw error
        // SDK invocation is not proof of delivery. Never silently generate or
        // resend another message; explicit retries retain the same clientMsgID.
        const failure = new MeetingActionError('邀请已提交，但送达结果尚未确认。请先查看聊天记录；再次发送将重试原邀请。')
        failure.deliveryUnknown = true
        throw failure
      }
      sent.add(key)
      return true
    } finally { pending = false }
  }
}

export function meetingRoomUrl(row, { displayName = '', password = '' } = {}) {
  const params = new URLSearchParams({
    meeting_code: parseMeetingCode(row?.meeting_code), meeting_id: meetingKey(row),
    title: String(row.title || ''), display_name: displayName, meeting_password: password,
  })
  return `/pages/meeting/room?${params}`
}

export function scheduleTimestamp(localValue, now = Date.now()) {
  if (!/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$/.test(String(localValue))) throw new MeetingActionError('请选择有效的预约时间')
  const date = new Date(localValue)
  const [year, month, day, hour, minute] = localValue.split(/[-T:]/).map(Number)
  if (!Number.isFinite(date.getTime()) || date.getFullYear() !== year || date.getMonth() + 1 !== month || date.getDate() !== day || date.getHours() !== hour || date.getMinutes() !== minute || date.getTime() <= now) {
    throw new MeetingActionError('请选择未来的有效时间')
  }
  const parts = new Intl.DateTimeFormat('en-CA', { timeZone: 'Asia/Shanghai', year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hourCycle: 'h23' }).formatToParts(date)
  const values = Object.fromEntries(parts.map(part => [part.type, part.value]))
  return `${values.year}-${values.month}-${values.day} ${values.hour}:${values.minute}:00`
}

export function localScheduleInput(raw) {
  if (!raw) return ''
  const normalized = String(raw).replace(' ', 'T')
  const date = new Date(/(?:Z|[+-]\d{2}:?\d{2})$/.test(normalized) ? normalized : `${normalized}+08:00`)
  if (!Number.isFinite(date.getTime())) return ''
  const local = new Date(date.getTime() - date.getTimezoneOffset() * 60000)
  return local.toISOString().slice(0, 16)
}

export function createDesktopMeetings({ get, post, current = () => true, scope = () => 0, getOwner = () => '' }) {
  let writing = false
  const assertCurrent = (expected = scope()) => { if (!current() || scope() !== expected) throw new MeetingActionError('账号或页面已改变，请重新操作') }
  const read = async (path, data = {}) => { const expected = scope(); assertCurrent(expected); const result = await get(`${root}${path}`, data, { silent: true }); assertCurrent(expected); return result }
  const config = async () => unwrapMeeting(await read('/config'))
  async function check(capability) {
    const value = await config()
    if (!meetingPermissions(value)[capability]) throw new MeetingActionError('此会议功能尚未开通，请查看会议权限')
    return value
  }
  async function mutate(capability, route, fields) {
    if (writing) throw new MeetingActionError('上一项操作还在处理中，请稍候')
    writing = true
    const expected = scope()
    try {
      await check(capability)
      assertCurrent(expected)
      // Do not refresh-and-replay a write whose result might be unknown.
      const response = await post(`${root}${route}`, fields, { silent: true, ignoreAuthExpired: true })
      assertCurrent(expected)
      return unwrapMeeting(response)
    } finally { writing = false }
  }
  async function ownedScheduled(row) {
    if (!ownsScheduledMeeting(row, getOwner())) throw new MeetingActionError('只能管理本人尚未开始的预约会议')
    const fresh = unwrapMeeting(await read('/status', { meeting_code: parseMeetingCode(row.meeting_code) }))
    if (!ownsScheduledMeeting(fresh, getOwner()) || meetingKey(fresh) !== meetingKey(row) || String(fresh.meeting_code) !== String(row.meeting_code)) {
      throw new MeetingActionError('预约状态已改变，请刷新会议列表')
    }
    return fresh
  }
  async function updateScheduled(row, fields, cancel = false) {
    if (writing) throw new MeetingActionError('上一项操作还在处理中，请稍候')
    writing = true
    const expected = scope()
    try {
      // Cancelling remains available to the creator after their scheduling
      // grant is revoked, exactly as the existing backend contract specifies.
      if (!cancel) await check('schedule')
      assertCurrent(expected)
      const fresh = await ownedScheduled(row)
      assertCurrent(expected)
      const id = meetingKey(fresh)
      const payload = cancel ? { meeting_id: id, id } : {
        meeting_id: id, title: titleFields({ title: fields.title }).title,
        scheduled_start_at: scheduleTimestamp(fields.start),
      }
      if (!cancel) {
        // Do not silently replace an existing room's capacity/duration with
        // today's defaults. Password is intentionally not an update field.
        const limit = Number(fresh.max_participants ?? row.effective_max_participants ?? row.max_participants)
        const duration = Number(fresh.scheduled_duration_minutes ?? row.effective_duration_minutes ?? row.scheduled_duration_minutes)
        if (!Number.isInteger(limit) || limit < 2 || limit > 500 || !Number.isInteger(duration) || duration < 5 || duration > 1440) {
          throw new MeetingActionError('预约人数或时长信息不完整，请刷新后重试')
        }
        payload.max_participants = limit
        payload.duration_minutes = duration
      }
      const result = unwrapMeeting(await post(`${root}/schedule/${cancel ? 'cancel' : 'update'}`, payload, { silent: true, ignoreAuthExpired: true }))
      assertCurrent(expected)
      if (meetingKey(result) !== id || String(result.meeting_code) !== String(fresh.meeting_code) || result.status !== (cancel ? 'cancelled' : 'scheduled')) {
        throw new MeetingActionError('暂未确认操作结果，请刷新会议列表后再操作')
      }
      return result
    } finally { writing = false }
  }
  function titleFields(fields) {
    const title = String(fields.title || '').trim(), password = String(fields.password || '')
    if (!title || title.length > 120) throw new MeetingActionError('请填写 1–120 字的会议主题')
    if (password.length > 64) throw new MeetingActionError('会议密码不能超过 64 位')
    return { title, password }
  }
  return {
    config,
    async applications(page = 1) {
      const response = await read('/permission/applications', { page, page_size: 20 })
      const value = response?.data ?? response
      const items = Array.isArray(value) ? value : value?.data ?? value?.items
      if (!Array.isArray(items)) throw new MeetingActionError('申请记录未能加载，请重试')
      return { items, hasMore: items.length >= 20 && (!Number(value?.last_page) || page < Number(value.last_page)) }
    },
    async applyPermission(fields) {
      if (writing) throw new MeetingActionError('上一项操作还在处理中，请稍候')
      writing = true
      const expected = scope()
      try {
        const permissions = meetingPermissions(await config()); assertCurrent(expected)
        const description = String(fields.description || '').trim()
        const payload = { description }
        for (const key of ['start', 'join', 'schedule']) payload[`want_${key}`] = !permissions[key] && Boolean(fields[`want_${key}`]) ? 1 : 0
        if (!description || description.length > 500) throw new MeetingActionError('请填写 1–500 字申请说明')
        if (!payload.want_start && !payload.want_join && !payload.want_schedule) throw new MeetingActionError('请至少选择一项未开通的权限')
        const existing = await read('/permission/applications', { page: 1, page_size: 50 }); assertCurrent(expected)
        const data = existing?.data ?? existing
        const rows = Array.isArray(data) ? data : data?.data ?? data?.items
        if (!Array.isArray(rows)) throw new MeetingActionError('暂时无法核对申请记录，请重试')
        if (rows.some(row => row?.status === 'pending')) throw new MeetingActionError('已有待审核的申请，请勿重复提交')
        const result = await post(`${root}/permission/apply`, payload, { silent: true, ignoreAuthExpired: true }); assertCurrent(expected)
        const created = result?.data ?? result
        if (!created?.id || created.status !== 'pending') throw new MeetingActionError('提交结果尚未确认，请刷新申请记录')
        return result
      } finally { writing = false }
    },
    async startScheduled(row) {
      if (writing) throw new MeetingActionError('上一项操作还在处理中，请稍候')
      writing = true
      const expected = scope()
      try {
        await check('start'); assertCurrent(expected)
        const fresh = await ownedScheduled(row); assertCurrent(expected)
        const result = unwrapMeeting(await post(`${root}/start`, { meeting_id: meetingKey(fresh) }, { silent: true, ignoreAuthExpired: true })); assertCurrent(expected)
        if (meetingKey(result) !== meetingKey(fresh) || String(result.meeting_code) !== String(fresh.meeting_code) || !['scheduled', 'active'].includes(result.status)) throw new MeetingActionError('开会结果尚未确认，请刷新会议列表')
        return result
      } finally { writing = false }
    },
    list: async (kind = 'rooms', page = 1) => meetingList(await read(kind === 'history' ? '/records' : '/my-rooms', { page, page_size: 20 }), page),
    create: fields => mutate('start', '/create', titleFields(fields)),
    schedule: fields => mutate('schedule', '/schedule', { ...titleFields(fields), scheduled_start_at: scheduleTimestamp(fields.start) }),
    async prepareEdit(row) {
      const expected = scope()
      await check('schedule')
      assertCurrent(expected)
      return ownedScheduled(row)
    },
    updateSchedule: (row, fields) => updateScheduled(row, fields, false),
    cancelSchedule: row => updateScheduled(row, {}, true),
    async prepareJoin(input, password = '') {
      const expected = scope()
      const code = parseMeetingCode(input)
      const permissions = meetingPermissions(await config())
      assertCurrent(expected)
      const row = unwrapMeeting(await read('/status', { meeting_code: code }))
      if (terminal.has(row.status) || !isMeetingOpen(row) || !row.meeting_code || !(row.meeting_id || row.id)) throw new MeetingActionError('会议已结束或不存在')
      // The unchanged backend permits the creator to re-enter their own room
      // even when ordinary attendee join permission is disabled.
      const creator = String(row.creator_id || '')
      if (!permissions.join && (!creator || creator !== String(getOwner()))) throw new MeetingActionError('此会议功能尚未开通，请查看会议权限')
      if (enabled(row.has_password) && !String(password || '').trim()) throw new MeetingActionError('请输入会议密码')
      // Status confirms the room exists. The room route still performs the
      // one real join, so a wrong password never occupies media first.
      return row
    },
    async invitation(row) {
      const expected = scope()
      await check('invite')
      assertCurrent(expected)
      const fresh = unwrapMeeting(await read('/status', { meeting_code: parseMeetingCode(row.meeting_code) }))
      if (!isMeetingOpen(fresh)) throw new MeetingActionError('会议已结束，不能继续邀请')
      return { ...row, ...fresh }
    },
  }
}
