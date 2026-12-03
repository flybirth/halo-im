const VOIP_DEVICE_TOKEN_KEY = 'LinkxVoIPDeviceToken'
const PENDING_EVENT_KEY = 'LinkxCallKitPendingEvent'
const ACTIVE_PAYLOAD_KEY = 'LinkxCallKitActivePayload'
const AUDIO_ACTIVE_KEY = 'LinkxCallKitAudioActive'
const CONTROL_STATE_KEY = 'LinkxCallKitControlState'

let flushInFlight = null

export function isIOSCallKitRuntime() {
  // #ifdef APP-PLUS
  try {
    const info = uni.getSystemInfoSync?.() || {}
    const platform = String(info.osName || info.platform || '').toLowerCase()
    return typeof plus !== 'undefined' && Boolean(plus.ios) && platform.includes('ios')
  } catch {
    return typeof plus !== 'undefined' && Boolean(plus.ios)
  }
  // #endif
  // #ifndef APP-PLUS
  return false
  // #endif
}

function defaults() {
  if (!isIOSCallKitRuntime()) return null
  // #ifdef APP-PLUS
  try {
    const NSUserDefaults = plus.ios.importClass('NSUserDefaults')
    return NSUserDefaults.standardUserDefaults()
  } catch {
    return null
  }
  // #endif
  return null
}

function invoke(object, method, ...args) {
  // #ifdef APP-PLUS
  try { return plus.ios.invoke(object, method, ...args) } catch { return undefined }
  // #endif
  return undefined
}

function readString(key) {
  const store = defaults()
  if (!store) return ''
  let value = ''
  try { value = store.stringForKey(key) } catch {}
  if (!value) value = invoke(store, 'stringForKey:', key) || ''
  return value ? String(value).trim() : ''
}

function readBool(key) {
  const store = defaults()
  if (!store) return false
  try { return Boolean(store.boolForKey(key)) } catch {}
  return Boolean(invoke(store, 'boolForKey:', key))
}

function removeValue(key) {
  const store = defaults()
  if (!store) return
  try { store.removeObjectForKey(key) } catch { invoke(store, 'removeObjectForKey:', key) }
  try { store.synchronize() } catch { invoke(store, 'synchronize') }
}

function parseJSON(value) {
  if (!value) return null
  try { return JSON.parse(value) } catch { return null }
}

function appDelegate() {
  if (!isIOSCallKitRuntime()) return null
  // #ifdef APP-PLUS
  try {
    const UIApplication = plus.ios.importClass('UIApplication')
    const app = UIApplication.sharedApplication()
    return app?.delegate?.() || invoke(app, 'delegate') || null
  } catch {
    return null
  }
  // #endif
  return null
}

export function getVoIPDeviceToken() {
  return readString(VOIP_DEVICE_TOKEN_KEY)
}

export function getActiveCallKitPayload() {
  return parseJSON(readString(ACTIVE_PAYLOAD_KEY))
}

export function isCallKitAudioActive() {
  return readBool(AUDIO_ACTIVE_KEY)
}

export function getCallKitControlState() {
  return parseJSON(readString(CONTROL_STATE_KEY))
}

export function isCallKitCall(room = '', uuid = '') {
  const payload = getActiveCallKitPayload()
  if (!payload) return false
  const activeRoom = String(payload.roomName || payload.callID || '').trim()
  const activeUUID = String(payload.callUUID || '').trim().toLowerCase()
  return Boolean(
    (uuid && activeUUID === String(uuid).trim().toLowerCase())
    || (room && activeRoom === String(room).trim()),
  )
}

export function answerCallKitCall(uuid) {
  const delegate = appDelegate()
  if (!delegate || !uuid) return false
  invoke(delegate, 'linkxAnswerCall:', String(uuid))
  return true
}

export function startOutgoingCallKitCall({ uuid, roomName = '', handle = '', name = '', hasVideo = false } = {}) {
  const delegate = appDelegate()
  if (!delegate || !uuid) return false
  invoke(
    delegate,
    'linkxStartOutgoingCall:roomName:handle:name:hasVideo:',
    String(uuid), String(roomName), String(handle), String(name), Boolean(hasVideo),
  )
  return true
}

export function reportOutgoingCallKitConnected(uuid) {
  const delegate = appDelegate()
  if (!delegate || !uuid) return false
  invoke(delegate, 'linkxReportOutgoingConnected:', String(uuid))
  return true
}

export function endCallKitCall(uuid, { reportOnly = false } = {}) {
  const delegate = appDelegate()
  if (!delegate || !uuid) return false
  invoke(delegate, reportOnly ? 'linkxReportCallEnded:' : 'linkxEndCall:', String(uuid))
  return true
}

export function setCallKitMuted(uuid, muted) {
  const delegate = appDelegate()
  if (!delegate || !uuid) return false
  invoke(delegate, 'linkxSetCallMuted:muted:', String(uuid), Boolean(muted))
  return true
}

export function setCallKitHeld(uuid, held) {
  const delegate = appDelegate()
  if (!delegate || !uuid) return false
  invoke(delegate, 'linkxSetCallHeld:held:', String(uuid), Boolean(held))
  return true
}

export function setCallKitAudioRoute(uuid, route) {
  const delegate = appDelegate()
  if (!delegate || !uuid) return false
  invoke(delegate, 'linkxSetCallAudioRoute:route:', String(uuid), String(route || 'receiver'))
  return true
}

export function updateCallKitVideo(uuid, hasVideo) {
  const delegate = appDelegate()
  if (!delegate || !uuid) return false
  invoke(delegate, 'linkxUpdateCallVideo:hasVideo:', String(uuid), Boolean(hasVideo))
  return true
}

export function setCallKitCameraEnabled(uuid, enabled) {
  const delegate = appDelegate()
  if (!delegate || !uuid) return false
  invoke(delegate, 'linkxSetCallCameraEnabled:enabled:', String(uuid), Boolean(enabled))
  return true
}

export async function flushPendingCallKitEvent(callStore, { ready = true } = {}) {
  if (!isIOSCallKitRuntime() || !ready || !callStore) return false
  if (flushInFlight) return flushInFlight
  flushInFlight = (async () => {
    // CallKit owns AVAudioSession activation. Keep forwarding its current
    // state even after the one-shot answer event has been consumed, because
    // TRTC may finish entering the room after didActivateAudioSession fired.
    callStore.syncCallKitMediaSession?.(isCallKitAudioActive())
    callStore.syncCallKitControlState?.(getCallKitControlState())
    const event = parseJSON(readString(PENDING_EVENT_KEY))
    if (!event?.action) return false
    const payload = {
      ...(event.payload || {}),
      action: 1,
      callUUID: event.callUUID || event.payload?.callUUID || '',
      voipDelivered: true,
      _fromCallKit: true,
    }
    const room = String(payload.roomName || payload.callID || '').trim()
    if (!room) {
      removeValue(PENDING_EVENT_KEY)
      return false
    }

    const action = String(event.action).toLowerCase()
    if (!callStore.isActive && ['incoming', 'accept', 'reject', 'hangup'].includes(action)) {
      await callStore.handlePushInvitation(payload)
      if (!callStore.isActive) await callStore.pollCallStatus()
    }
    if (action === 'accept' && callStore.isActive) {
      await callStore.acceptIncoming({ fromCallKit: true })
    } else if (action === 'reject' && callStore.isActive) {
      await callStore.rejectIncoming({ fromCallKit: true })
    } else if (action === 'hangup' && callStore.isActive) {
      await callStore.hangup({ fromCallKit: true })
    } else if (action === 'cancel' && callStore.isActive) {
      await callStore.hangup({ fromCallKit: true })
    } else if (action === 'reset' && callStore.isActive) {
      await callStore.hangup({ fromCallKit: true })
    } else if (['remote_end', 'timeout'].includes(action)) {
      await callStore.handleSignalMessage({
        contentType: 1403,
        content: { action: action === 'timeout' ? 8 : 4, room: { id: room }, callUUID: payload.callUUID },
      })
    }
    removeValue(PENDING_EVENT_KEY)
    callStore.syncCallKitMediaSession?.(isCallKitAudioActive())
    callStore.syncCallKitControlState?.(getCallKitControlState())
    if (callStore.isActive) callStore.ensureActiveCallPage()
    return true
  })().catch((error) => {
    console.warn('[CallKit] pending event processing failed:', error)
    return false
  }).finally(() => {
    flushInFlight = null
  })
  return flushInFlight
}
