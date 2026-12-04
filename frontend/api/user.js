import { get, post } from './request.js'

export function getProfile() {
  return get('/front/api/user/profile')
}

export function getUserInfo(userId, groupId = '') {
  const data = { user_id: userId }
  if (groupId) data.group_id = groupId
  return get('/front/api/user/info', data)
}

export function searchUser(keyword, page = 1, pageSize = 20) {
  return get('/front/api/user/search', { keyword, page, page_size: pageSize })
}

export function searchByGroup(keyword, groupId, options = {}) {
  return get('/front/api/user/searchByGroup', { keyword, groupId }, options)
}

export function updateProfile(data) {
  return post('/front/api/user/update_profile', data)
}

export function updateFriendRemark(friendUserId, remark) {
  return post('/front/api/user/friend_remark', { friend_user_id: friendUserId, remark })
}

export function changePassword(data) {
  return post('/front/api/user/change_password', data)
}

export function getPrivacy() {
  return get('/front/api/user/privacy')
}

export function updatePrivacy(data) {
  return post('/front/api/user/privacy', data)
}

export function getInviteInfo() {
  return get('/front/api/user/invite_info')
}

export function submitFeedback(data) {
  return post('/front/api/user/feedback', data)
}

export function submitReport(data) {
  return post('/front/api/report/submit', data)
}
