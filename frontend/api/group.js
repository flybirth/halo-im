import { get, post } from './request.js'

export function createGroup(data) {
  return post('/front/api/group/create', data)
}

export function getGroupDetail(groupId) {
  return get('/front/api/group/detail', { group_id: groupId })
}

export function getGroupInviteCode(groupId) {
  return get('/front/api/group/invite_code', { group_id: groupId })
}

export function resolveGroupInviteCode(inviteCode) {
  return post('/front/api/group/resolve_invite_code', { invite_code: inviteCode })
}

export function setGroupNickname(groupId, nickname) {
  return post('/front/api/group/set_nickname', { group_id: groupId, nickname })
}

export function getGroupMembers(groupId, page = 1, pageSize = 50) {
  return get('/front/api/group/members', { group_id: groupId, page, page_size: pageSize })
}

export function getGroupOnlineStats(groupId) {
  return get('/front/api/group/online_stats', { group_id: groupId })
}

export function addMember(data) {
  return post('/front/api/group/add_member', data)
}

export function removeMember(data) {
  return post('/front/api/group/remove_member', data)
}

export function reconcileApprovedMember(data, options = {}) {
  return post('/front/api/group/reconcile_approved_member', data, options)
}

export function setAnnouncement(data) {
  return post('/front/api/group/announcement', data)
}

export function updateGroupName(data) {
  return post('/front/api/group/update_name', data)
}

export function setNickname(data) {
  return post('/front/api/group/set_nickname', data)
}

export function setJoinApproval(data) {
  return post('/front/api/group/set_join_approval', data)
}

export function setMemberFriendAdd(data) {
  return post('/front/api/group/set_member_friend_add', data)
}

export function setAdmin(data) {
  return post('/front/api/group/set_admin', data)
}

export function transferOwner(data) {
  return post('/front/api/group/transfer_owner', data)
}

export function setAllMute(data) {
  return post('/front/api/group/set_all_mute', data)
}

export function setMemberMute(data) {
  return post('/front/api/group/set_member_mute', data)
}

export function dissolveGroup(data) {
  return post('/front/api/group/dissolve', data)
}
