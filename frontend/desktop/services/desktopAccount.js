export const ACCOUNT_PANELS = [
  { id: 'profile', label: '个人资料' }, { id: 'privacy', label: '隐私' },
  { id: 'security', label: '账号安全' }, { id: 'invite', label: '邀请好友' },
  { id: 'notifications', label: '消息通知' }, { id: 'help', label: '帮助与反馈' },
  { id: 'about', label: '关于 linkx' },
]
export function accountRoute(path) {
  return ({ '/pages/profile/editInfo/index': 'profile', '/pages/profile/privacy/index': 'privacy',
    '/pages/profile/settings/index': 'security', '/pages/profile/invite/index': 'invite',
    '/pages/profile/help/index': 'help', '/pages/profile/notifications/index': 'notifications',
    '/pages/profile/notification/index': 'notifications' })[path] || ''
}
export function profileDraft(profile = {}) {
  return { nickname: String(profile.nickname || ''), gender: [0, 1, 2].includes(Number(profile.gender)) ? Number(profile.gender) : 0,
    birthday: String(profile.birthday || '').slice(0, 10), signature: String(profile.signature || '') }
}
function invalid(message) { throw Object.assign(new Error(message), { userMessage: message }) }
export function profilePayload(draft, today = new Date().toISOString().slice(0, 10)) {
  const value = profileDraft(draft)
  value.nickname = value.nickname.trim(); value.signature = value.signature.trim()
  if (!value.nickname || Array.from(value.nickname).length > 20) invalid('昵称需要填写 1–20 个字')
  if (Array.from(value.signature).length > 255) invalid('个性签名不能超过 255 个字')
  if (value.birthday && (!/^\d{4}-\d{2}-\d{2}$/.test(value.birthday) || Number.isNaN(Date.parse(value.birthday)) || new Date(value.birthday).toISOString().slice(0, 10) !== value.birthday || value.birthday > today || value.birthday < '1900-01-01')) invalid('请选择有效的生日')
  return value
}
export function validateAvatar(file) {
  if (!file || !['image/jpeg', 'image/png', 'image/webp'].includes(file.type)) invalid('请选择 JPG、PNG 或 WebP 图片')
  if (file.size <= 0 || file.size > 5 * 1024 * 1024) invalid('头像图片需小于 5 MB，且不能是空文件')
  return file
}
export function passwordPayload(oldPassword, newPassword, confirmation) {
  if (!oldPassword) invalid('请输入当前密码')
  if (String(newPassword).length < 6 || String(newPassword).length > 128) invalid('新密码需要 6–128 位')
  if (oldPassword === newPassword) invalid('新密码不能与当前密码相同')
  if (newPassword !== confirmation) invalid('两次输入的新密码不一致')
  return { old_password: oldPassword, new_password: newPassword }
}
export function privacyPayload(value) {
  const online = Number(value.online_visibility), invite = Number(value.group_invite_permission)
  if (![0, 1, 2].includes(online) || ![0, 1, 2].includes(invite)) invalid('请选择有效的隐私设置')
  return { online_visibility: online, group_invite_permission: invite, allow_group_friend_add: Boolean(value.allow_group_friend_add) }
}
export function inviteMetrics(info = {}) {
  const count = value => Number.isFinite(Number(value)) ? Math.max(0, Number(value)) : 0
  return [ { label: '累计邀请', value: count(info.stats?.total ?? info.invited_count) },
    { label: '今日新增', value: count(info.stats?.today) }, { label: '近 7 日', value: count(info.stats?.week) },
    { label: '有效用户', value: count(info.stats?.active ?? info.invited_count) } ]
}
// Tap cadence is scoped to the About screen; diagnostics never surface by default.
export function createVersionReveal(now = Date.now) {
  let taps = 0, last = 0
  return () => { const time = now(); taps = time - last > 1500 ? 1 : taps + 1; last = time; if (taps >= 5) { taps = 0; return true } return false }
}

// A stuck IM SDK must not keep credentials and notifications alive indefinitely.
// finish must replace the document, not create a new SDK session in this document.
export async function completeDesktopSignOut({ current, revoke, disconnect, clearLocal, finish, deadlineMs = 2500 }) {
  if (!current()) return false
  let serverConfirmed = false, timer
  const remote = Promise.resolve().then(() => current() && revoke()).then(result => { serverConfirmed = Boolean(result) }, () => {})
  const sdk = Promise.resolve().then(() => current() && disconnect()).catch(() => {})
  try { await Promise.race([Promise.all([remote, sdk]), new Promise(resolve => { timer = setTimeout(resolve, deadlineMs) })]) }
  finally { clearTimeout(timer) }
  if (!current()) return false
  clearLocal()
  finish({ serverConfirmed })
  return true
}
