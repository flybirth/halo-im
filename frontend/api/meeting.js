import { get, post } from './request.js'
import { getIMUserID } from '../utils/storage.js'

// Legacy PHP stores appointment times as Beijing wall clocks without an offset.
function meetingStartMs(value) {
  const text = String(value || '').trim()
  if (!text) return 0
  const hasZone = /(?:Z|[+-]\d{2}:?\d{2})$/i.test(text)
  const parsed = Date.parse(hasZone ? text : `${text.replace(' ', 'T')}+08:00`)
  return Number.isNaN(parsed) ? 0 : parsed
}

// Empty when this person may open the room. The host may enter early.
export function scheduledMeetingJoinBlock(meeting, userId, now = Date.now()) {
  if (String(meeting?.status || '').toLowerCase() !== 'scheduled') return ''
  const raw = String(meeting?.scheduled_start_at || meeting?.scheduledStartAt || '').trim()
  const start = meetingStartMs(raw)
  if (!start || start <= now) return ''
  const creator = String(meeting?.creator_id || meeting?.creatorId || '').trim()
  const self = String(userId || '').trim()
  if (!self || (creator && creator === self)) return ''
  const when = raw.replace('T', ' ').slice(0, 16)
  return when ? `会议尚未开始，预约时间：${when}` : '会议尚未开始'
}

export const createMeeting = (data = {}) => post('/front/api/meeting/create', data)
export const getMeetingConfig = () => get('/front/api/meeting/config')
export const applyMeetingPermission = (data = {}) => post('/front/api/meeting/permission/apply', data)
export const getMeetingPermissionApplications = (params = {}) => get('/front/api/meeting/permission/applications', params)
export const scheduleMeeting = (data = {}) => post('/front/api/meeting/schedule', data)
export const updateScheduledMeeting = (data = {}) => post('/front/api/meeting/schedule/update', data)
export const cancelScheduledMeeting = (meetingId) => post('/front/api/meeting/schedule/cancel', { meeting_id: meetingId, id: meetingId })
export const startScheduledMeeting = (meetingId) => post('/front/api/meeting/start', { meeting_id: meetingId })
export const getMyMeetingRooms = (params = {}) => get('/front/api/meeting/my-rooms', params)
export const joinMeeting = (data = {}, options = {}) => post('/front/api/meeting/join', data, options)
export const getMeetingStatus = (meetingCode, options = {}) => get('/front/api/meeting/status', { meeting_code: meetingCode }, options)
export function meetingHasPassword(meeting) {
  const value = meeting?.has_password
  return value === true || value === 1 || value === '1'
}

export function meetingJoinNeedsPassword(meeting, userId) {
  if (!meetingHasPassword(meeting)) return false
  return String(meeting?.creator_id || '') !== String(userId || '')
}

export function isMeetingPasswordError(error) {
  const message = String(error?.message || error?.msg || error || '')
  return /会议密码|meeting password|password_required|password_invalid/i.test(message)
}

export async function ensureJoinableMeeting(meetingCode) {
  const response = await getMeetingStatus(meetingCode, { silent: true })
  const meeting = response?.data || response || {}
  const status = String(meeting.status || '').toLowerCase()
  if ((!meeting.meeting_id && !meeting.id) || ['ended', 'expired', 'cancelled'].includes(status)) {
    throw new Error('会议已结束或不存在')
  }
  const waiting = scheduledMeetingJoinBlock(meeting, getIMUserID())
  if (waiting) throw new Error(waiting)
  return meeting
}
export const getMeetingParticipants = (meetingId) => get('/front/api/meeting/participants', { meeting_id: meetingId })
export const renameMeetingParticipant = (meetingId, displayName) => post('/front/api/meeting/participant/rename', { meeting_id: meetingId, display_name: displayName })
export const getMeetingDiscussion = (meetingId, afterId = 0) => get('/front/api/meeting/discussion', { meeting_id: meetingId, after_id: afterId, limit: 100 }, { silent: true })
export const sendMeetingDiscussion = (meetingId, content) => post('/front/api/meeting/discussion/send', { meeting_id: meetingId, content })
export const leaveMeeting = (meetingId) => post('/front/api/meeting/leave', { meeting_id: meetingId })
export const endMeeting = (meetingId) => post('/front/api/meeting/end', { meeting_id: meetingId })
export const kickMeetingParticipant = (meetingId, userId) => post('/front/api/meeting/kick', { meeting_id: meetingId, user_id: userId })
export const muteAllMeetingParticipants = (meetingId, muted = true) => post('/front/api/meeting/mute-all', { meeting_id: meetingId, muted })
export const getMeetingRecords = (params = {}) => get('/front/api/meeting/records', params)
export const startMeetingScreenShare = (meetingId) => post('/front/api/meeting/screen-share/start', { meeting_id: meetingId })
export const stopMeetingScreenShare = (meetingId) => post('/front/api/meeting/screen-share/stop', { meeting_id: meetingId })
export const forceStopMeetingScreenShare = (meetingId) => post('/front/api/meeting/screen-share/force-stop', { meeting_id: meetingId })
