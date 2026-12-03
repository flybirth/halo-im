// #ifdef APP-PLUS
import { NativeTRTCEngine } from '@/uni_modules/Linkx-TRTC'
// #endif

let engine = null
let eventListener = null

export function isNativeAppRuntime() {
  // #ifdef APP-PLUS
  return true
  // #endif
  return false
}

export function isAndroidAppRuntime() {
  // #ifdef APP-PLUS
  try {
    return String(uni.getSystemInfoSync().platform || '').toLowerCase() === 'android'
  } catch {}
  // #endif
  return false
}

export function isIOSAppRuntime() {
  // #ifdef APP-PLUS
  try {
    return String(uni.getSystemInfoSync().platform || '').toLowerCase() === 'ios'
  } catch {}
  // #endif
  return false
}

export function getNativeTRTCEngine() {
  if (!isNativeAppRuntime()) return null
  // #ifdef APP-PLUS
  if (!engine) engine = new NativeTRTCEngine()
  // #endif
  return engine
}

function invokeNative(name, args = []) {
  try {
    const nativeEngine = getNativeTRTCEngine()
    if (!nativeEngine) return false
    const fn = nativeEngine[name]
    if (typeof fn !== 'function') return false
    fn.apply(nativeEngine, args)
    return true
  } catch (error) {
    console.warn('[NativeTRTC] method failed:', name, error?.message || error)
    return false
  }
}

export function enterNativeTRTCRoom(options) {
  const nativeEngine = getNativeTRTCEngine()
  if (!nativeEngine) return Promise.reject(new Error('原生 TRTC 引擎不可用'))
  return new Promise((resolve, reject) => {
    nativeEngine.enterRoom({
      ...options,
      success: resolve,
      fail: (code, message) => {
        const error = new Error(message || `TRTC 入房失败（${code}）`)
        error.code = code
        reject(error)
      },
    })
  })
}

export function bindNativeTRTCEvents(listener) {
  const nativeEngine = getNativeTRTCEngine()
  if (!nativeEngine) return
  if (eventListener) {
    try { nativeEngine.offEvent(eventListener) } catch {}
  }
  eventListener = listener
  nativeEngine.onEvent(eventListener)
}

export function mountNativeTRTCVideo() {
  const nativeEngine = getNativeTRTCEngine()
  if (!nativeEngine) return
  nativeEngine.mountVideoLayout()
}

export function setNativeTRTCVideoPrimary(localPrimary) {
  const nativeEngine = getNativeTRTCEngine()
  if (!nativeEngine) return
  nativeEngine.setLocalVideoPrimary(Boolean(localPrimary))
}

export function setNativeTRTCVideoMinimized(minimized) {
  const nativeEngine = getNativeTRTCEngine()
  if (!nativeEngine || typeof nativeEngine.setVideoLayoutMinimized !== 'function') return
  nativeEngine.setVideoLayoutMinimized(Boolean(minimized))
}

export function releaseNativeTRTCEngine() {
  if (!engine) return
  // Tear down UIKit surfaces before leaving the room.  exitRoom is asynchronous
  // on iOS; doing it first could leave the stage view attached to the old page
  // while navigation is already in progress.
  try { engine.setVideoLayoutVisible?.(false) } catch {}
  try { engine.closeNativeMeetingUI?.() } catch {}
  try { engine.unmountVideoLayout() } catch {}
  try { engine.setScreenLayoutFullscreen?.(false) } catch {}
  try { engine.setNativeControlsEnabled?.(true) } catch {}
  if (eventListener) {
    try { engine.offEvent(eventListener) } catch {}
    eventListener = null
  }
  try { engine.exitRoom() } catch {}
  engine = null
}

export function setNativeTRTCControlsVisible(visible) {
  const nativeEngine = getNativeTRTCEngine()
  if (!nativeEngine || typeof nativeEngine.setNativeControlsEnabled !== 'function') return
  nativeEngine.setNativeControlsEnabled(Boolean(visible))
}

export function openNativeMeetingUI(title = '会议', code = '', host = false, password = '') {
  const nativeEngine = getNativeTRTCEngine()
  if (!nativeEngine || typeof nativeEngine.openNativeMeetingUI !== 'function') return false
  nativeEngine.openNativeMeetingUI(String(title || '会议'), String(code || ''), Boolean(host), String(password || ''))
  return true
}

export function closeNativeMeetingUI() {
  const nativeEngine = getNativeTRTCEngine()
  if (!nativeEngine || typeof nativeEngine.closeNativeMeetingUI !== 'function') return false
  nativeEngine.closeNativeMeetingUI()
  return true
}

export function setNativeMeetingVisible(visible) {
  const nativeEngine = getNativeTRTCEngine()
  if (!nativeEngine || typeof nativeEngine.setNativeMeetingVisible !== 'function') return false
  nativeEngine.setNativeMeetingVisible(Boolean(visible))
  return true
}

export function setNativeMeetingStatus(status, count = 0) {
  const nativeEngine = getNativeTRTCEngine()
  if (!nativeEngine || typeof nativeEngine.setNativeMeetingStatus !== 'function') return false
  nativeEngine.setNativeMeetingStatus(String(status || ''), Number(count || 0))
  return true
}

export function setNativeMeetingTiming(elapsed, remaining = '') {
  const nativeEngine = getNativeTRTCEngine()
  if (!nativeEngine || typeof nativeEngine.setNativeMeetingTiming !== 'function') return false
  nativeEngine.setNativeMeetingTiming(String(elapsed || ''), String(remaining || ''))
  return true
}

export function setNativeMeetingButtonState(action, active) {
  const nativeEngine = getNativeTRTCEngine()
  if (!nativeEngine || typeof nativeEngine.setNativeMeetingButtonState !== 'function') return false
  nativeEngine.setNativeMeetingButtonState(String(action || ''), Boolean(active))
  return true
}

export function setNativeMeetingMoreState(screenSharing, speakerEnabled, canForceStopScreen = false, muteAllActive = false) {
  const nativeEngine = getNativeTRTCEngine()
  if (!nativeEngine || typeof nativeEngine.setNativeMeetingMoreState !== 'function') return false
  nativeEngine.setNativeMeetingMoreState(Boolean(screenSharing), Boolean(speakerEnabled), Boolean(canForceStopScreen), Boolean(muteAllActive))
  return true
}

export function appendNativeMeetingDiscussion(messageID, author, content, mine = false, time = '') {
  const nativeEngine = getNativeTRTCEngine()
  if (!nativeEngine || typeof nativeEngine.appendNativeMeetingDiscussion !== 'function') return false
  if (isIOSAppRuntime()) nativeEngine.appendNativeMeetingDiscussion(String(messageID || ''), String(author || ''), String(content || ''), Boolean(mine), String(time || ''))
  else nativeEngine.appendNativeMeetingDiscussion(String(author || ''), String(content || ''), Boolean(mine))
  return true
}

export function clearNativeMeetingDiscussion() {
  return invokeNative('clearNativeMeetingDiscussion')
}

export function clearNativeMeetingDiscussionInput() {
  return invokeNative('clearNativeMeetingDiscussionInput')
}

export function setNativeTRTCScreenFullscreen(fullscreen) {
  const nativeEngine = getNativeTRTCEngine()
  if (!nativeEngine || typeof nativeEngine.setScreenLayoutFullscreen !== 'function') return false
  nativeEngine.setScreenLayoutFullscreen(Boolean(fullscreen))
  return true
}

export function setNativeTRTCStageFrame(rect = {}) {
  const nativeEngine = getNativeTRTCEngine()
  if (!nativeEngine || typeof nativeEngine.setMeetingStageFrame !== 'function') return false
  const ratio = Number(uni.getSystemInfoSync?.().pixelRatio || 1)
  nativeEngine.setMeetingStageFrame(
    Math.round(Number(rect.top || 0) * ratio),
    Math.round(Number(rect.left || 0) * ratio),
    Math.round(Number(rect.width || 0) * ratio),
    Math.round(Number(rect.height || 0) * ratio),
  )
  return true
}

export function updateNativeMeetingMember(member = {}) {
  const nativeEngine = getNativeTRTCEngine()
  if (!nativeEngine || typeof nativeEngine.updateMeetingMember !== 'function' || !member?.id) return false
  const args = [String(member.id), String(member.name || member.id), Boolean(member.muted), Boolean(member.speaking), String(member.role || 'participant'), String(member.avatarLocalPath || '')]
  nativeEngine.updateMeetingMember(...args)
  return true
}

export function removeNativeMeetingMember(userID) {
  const nativeEngine = getNativeTRTCEngine()
  if (!nativeEngine || typeof nativeEngine.removeMeetingMember !== 'function' || !userID) return false
  nativeEngine.removeMeetingMember(String(userID))
  return true
}

export function clearNativeMeetingMembers() {
  const nativeEngine = getNativeTRTCEngine()
  if (!nativeEngine || typeof nativeEngine.clearMeetingMembers !== 'function') return false
  nativeEngine.clearMeetingMembers()
  return true
}

export function setNativeTRTCRemoteScreen(userID, available = true, streamType = -1) {
  const nativeEngine = getNativeTRTCEngine()
  if (!nativeEngine || typeof nativeEngine.setRemoteScreen !== 'function' || !userID) return false
  nativeEngine.setRemoteScreen(String(userID), Boolean(available), Number.isFinite(Number(streamType)) ? Number(streamType) : -1)
  return true
}

export function setNativeMeetingMemberOrder(members = []) {
  const nativeEngine = getNativeTRTCEngine()
  if (!isIOSAppRuntime()) return false
  if (!nativeEngine || typeof nativeEngine.setMeetingMemberOrder !== 'function') return false
  const ids = (Array.isArray(members) ? members : []).map((member) => String(member?.id || member || '')).filter(Boolean)
  nativeEngine.setMeetingMemberOrder(ids)
  return true
}

export function setNativeMeetingMemberVideo(userID, enabled) {
  const nativeEngine = getNativeTRTCEngine()
  if (!isIOSAppRuntime()) return false
  if (!nativeEngine || typeof nativeEngine.setMeetingMemberVideo !== 'function' || !userID) return false
  nativeEngine.setMeetingMemberVideo(String(userID), Boolean(enabled))
  return true
}

export function setNativeMeetingStageFrame(rect = {}) {
  const nativeEngine = getNativeTRTCEngine()
  if (!isIOSAppRuntime() || !nativeEngine || typeof nativeEngine.setMeetingStageFrame !== 'function') return false
  try {
    const info = uni.getSystemInfoSync()
    const windowWidth = Math.max(1, Number(info?.windowWidth || info?.screenWidth || 1))
    const windowHeight = Math.max(1, Number(info?.windowHeight || info?.screenHeight || 1))
    const normalizeX = (value, total) => Math.max(0, Math.min(10000, Math.round(Number(value || 0) * 10000 / total)))
    nativeEngine.setMeetingStageFrame(
      normalizeX(rect.left, windowWidth),
      normalizeX(rect.top, windowHeight),
      normalizeX(rect.width, windowWidth),
      normalizeX(rect.height, windowHeight),
    )
    return true
  } catch {
    return false
  }
}

export function setNativeMeetingMemberFrames(rects = []) {
  const nativeEngine = getNativeTRTCEngine()
  if (!isIOSAppRuntime() || !nativeEngine || typeof nativeEngine.setMeetingMemberFrames !== 'function') return false
  try {
    const info = uni.getSystemInfoSync()
    const windowWidth = Math.max(1, Number(info?.windowWidth || info?.screenWidth || 1))
    const windowHeight = Math.max(1, Number(info?.windowHeight || info?.screenHeight || 1))
    const normalize = (value, total) => Math.max(0, Math.min(10000, Math.round(Number(value || 0) * 10000 / total)))
    const values = (Array.isArray(rects) ? rects : []).flatMap((rect) => [
      normalize(rect?.left, windowWidth),
      normalize(rect?.top, windowHeight),
      normalize(rect?.width, windowWidth),
      normalize(rect?.height, windowHeight),
    ])
    nativeEngine.setMeetingMemberFrames(values)
    return true
  } catch {
    return false
  }
}

export function removeNativeMeetingRemoteVideo(userID) {
  const nativeEngine = getNativeTRTCEngine()
  if (!nativeEngine || typeof nativeEngine.removeMeetingRemoteVideo !== 'function' || !userID) return false
  nativeEngine.removeMeetingRemoteVideo(String(userID))
  return true
}

export function stopNativeRemoteScreen(userID) {
  const nativeEngine = getNativeTRTCEngine()
  if (!nativeEngine || !userID) return false
  const id = String(userID)
  if (typeof nativeEngine.stopRemoteScreen === 'function') {
    nativeEngine.stopRemoteScreen(id)
    return true
  }
  // Older custom bases expose only setRemoteScreen. Keep the cleanup path
  // compatible with those bases so a stopped share cannot leave the native
  // receiver surface and "sharing" state behind.
  if (typeof nativeEngine.setRemoteScreen === 'function') {
    nativeEngine.setRemoteScreen(id, false, -1)
    return true
  }
  return false
}

export function clearNativeRemoteScreen() {
  if (invokeNative('clearRemoteScreen')) return true
  return stopNativeRemoteScreen('__linkx_clear_remote_screen__')
}

export function muteAllNativeRemoteAudio() {
  const nativeEngine = getNativeTRTCEngine()
  if (!nativeEngine || typeof nativeEngine.muteAllRemoteAudio !== 'function') return
  nativeEngine.muteAllRemoteAudio()
}

export function setNativeTRTCVideoVisible(visible) {
  invokeNative('setVideoLayoutVisible', [Boolean(visible)])
}

export function requestNativeTRTCScreenCapture(options = null) {
  const nativeEngine = getNativeTRTCEngine()
  if (!nativeEngine || typeof nativeEngine.requestScreenCapture !== 'function') {
    try { uni.showToast({ title: '当前安装包不支持屏幕共享，请重新生成基座', icon: 'none' }) } catch {}
    return false
  }
  if (options && isIOSAppRuntime() && typeof nativeEngine.requestScreenCaptureWithOptions === 'function') {
    nativeEngine.requestScreenCaptureWithOptions({
      sdkAppID: Number(options.sdkAppID),
      userID: String(options.userID || ''),
      userSig: String(options.userSig || ''),
      roomID: Number(options.roomID || options.room_id),
    })
  } else nativeEngine.requestScreenCapture()
  return true
}

export function releaseNativeTRTCScreenPublisher() {
  const nativeEngine = getNativeTRTCEngine()
  // Android publishes screen content through the room's shared TRTCCloud and
  // has no separate screen publisher to release. Calling the iOS-only method
  // on Android produces a misleading "method not found" error during leave.
  if (!isIOSAppRuntime()) return false
  if (!nativeEngine || typeof nativeEngine.releaseScreenPublisher !== 'function') return false
  nativeEngine.releaseScreenPublisher()
  return true
}

export function stopNativeTRTCScreenCapture() {
  const nativeEngine = getNativeTRTCEngine()
  if (!nativeEngine || typeof nativeEngine.stopScreenCapture !== 'function') return false
  nativeEngine.stopScreenCapture()
  return true
}
