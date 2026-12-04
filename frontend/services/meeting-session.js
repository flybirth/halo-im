let minimized = false
let skipNextCleanup = false
let payload = null

export function markMeetingMinimized(info = {}) {
  minimized = true
  skipNextCleanup = true
  payload = {
    meeting_code: String(info.meeting_code || ''),
    meeting_id: String(info.meeting_id || ''),
    title: String(info.title || '会议'),
    display_name: String(info.display_name || ''),
  }
}

export function consumeMeetingSkipCleanup() {
  const next = skipNextCleanup
  skipNextCleanup = false
  return next
}

export function isMeetingSessionMinimized() {
  return minimized
}

export function getMinimizedMeeting() {
  return payload
}

export function clearMeetingMinimized() {
  minimized = false
  skipNextCleanup = false
  payload = null
}
