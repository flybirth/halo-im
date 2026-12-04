let meetingWebTRTCHandler = null

export function registerMeetingWebTRTCHandler(handler) {
  meetingWebTRTCHandler = typeof handler === 'function' ? handler : null
}

export function dispatchMeetingWebTRTCEvent(event) {
  meetingWebTRTCHandler?.(event)
}

export function clearMeetingWebTRTCHandler(handler) {
  if (!handler || meetingWebTRTCHandler === handler) meetingWebTRTCHandler = null
}
