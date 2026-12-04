/**
 * Presentation-only group member policy helpers.
 *
 * The OpenIM member object still carries userID/nickname because the SDK
 * needs those values to send messages and @ mentions.  These helpers keep
 * those internal values out of the group discovery UI when the administrator
 * enables the group restriction, while preserving exact-ID search outside the
 * group.
 */

function memberID(member) {
  return String(member?.userID || member?.sendID || member?.im_user_id || '')
}

function policyRows(response) {
  const payload = response?.data ?? response ?? {}
  if (Array.isArray(payload)) return { rows: payload, disabled: null }
  const rows = Array.isArray(payload?.data) ? payload.data : []
  const disabled = payload?.member_friend_add_disabled
  return {
    rows,
    disabled: disabled === undefined || disabled === null ? null : Number(disabled) === 1,
  }
}

export function parseGroupMemberPolicy(response) {
  const { rows, disabled } = policyRows(response)
  const map = new Map()
  rows.forEach((row) => {
    const id = memberID(row)
    if (id) map.set(id, row)
  })
  return { map, disabled }
}

export function isGroupDiscoveryDisabled(group, fallback = null) {
  if (fallback !== null && fallback !== undefined) return fallback === true
  const value = group?.applyMemberFriend
  if (value !== undefined && value !== null) return Number(value) === 1
  // While group context is still loading, keep the presentation masked. The
  // normal (restriction-off) state is restored as soon as the business group
  // policy or SDK group info arrives.
  return fallback === null || fallback === undefined ? true : fallback === true
}

export function maskGroupMemberName(value) {
  const name = String(value || '').trim()
  const chars = Array.from(name)
  if (chars.length < 2) return '群成员'
  return `${chars[0]}${'*'.repeat(Math.min(3, chars.length - 1))}`
}

export function groupMemberDisplayName(member, policies = new Map(), restricted = false) {
  const policy = policies.get(memberID(member))
  const explicit = String(policy?.group_nickname || member?.groupNickname || '').trim()
  if (explicit) return explicit
  if (restricted) {
    return String(policy?.masked_name || '').trim() || maskGroupMemberName(member?.nickname || member?.senderNickname)
  }
  return String(policy?.display_name || member?.nickname || member?.senderNickname || '').trim() || '群成员'
}

export function canOpenGroupMemberProfile(member, policies = new Map(), restricted = false) {
  if (restricted) return false
  const policy = policies.get(memberID(member))
  // A missing policy row means the local membership mirror is still catching
  // up.  Let the profile open in that case; userCard performs a second,
  // server-verified privacy check before showing the add-friend action.
  return !policy
    || policy.allows_group_profile_entry === undefined
    || Number(policy.allows_group_profile_entry) === 1
}

export function groupMemberSearchText(member, policies, restricted) {
  const name = groupMemberDisplayName(member, policies, restricted).toLowerCase()
  if (restricted) return name
  return `${name} ${memberID(member).toLowerCase()}`
}
