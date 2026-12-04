import { computed, markRaw, ref, shallowRef } from 'vue'
import { defineStore } from 'pinia'
// #ifdef H5
import TRTC from '../services/tencent-trtc-web.js'
import {
  ConnectionQuality, Room, RoomEvent, Track, VideoPresets, VideoQuality,
  supportsAudioOutputSelection,
} from 'livekit-client'
// #endif
import { endCall, fallbackCall, getCallStatus, getCallToken, initiateCall, respondCall, sendCallSignal } from '../api/call.js'
import { getOneConversation, getUsersInfo, getLoginUserIDSync, isIMSessionReady } from '../composables/useIMSDK.js'
import { getAuthSessionID, getBusinessToken, getIMUserID, isOfficialCustomerService } from '../utils/storage.js'
import { createDesktopCallDevices } from '../desktop/services/desktopCallDevices.js'
import config from '../config/index.js'
import { SessionType } from '../config/constants.js'
import { startCallRingtone, stopCallRingtone } from '../services/call-ringtone.js'
import {
  answerCallKitCall, endCallKitCall, getActiveCallKitPayload, isCallKitCall, isIOSCallKitRuntime,
  reportOutgoingCallKitConnected, setCallKitAudioRoute, setCallKitCameraEnabled, setCallKitHeld, setCallKitMuted,
  startOutgoingCallKitCall, updateCallKitVideo,
} from '../services/callkit.js'
import { hideNativeCallMini, showNativeCallMini, updateNativeCallMini } from '../services/native-call-mini.js'
import {
  bindNativeTRTCEvents, enterNativeTRTCRoom, getNativeTRTCEngine, isAndroidAppRuntime, isNativeAppRuntime, mountNativeTRTCVideo, releaseNativeTRTCEngine,
  setNativeTRTCVideoMinimized, setNativeTRTCVideoPrimary,
} from '../services/native-trtc.js'
import { useContactStore } from './contact.js'
import { useConversationStore } from './conversation.js'
import { wantsDesktopClient } from '../desktop/navigation.js'
import { callMediaErrorMessage } from '../utils/callMediaError.js'
import { accessErrorKey, accessErrorMessage, localCallAccessDenied } from '../utils/accessError.js'
import { createCallPendingDeadline } from '../utils/callPendingDeadline.js'

const CALL_TIMEOUT_MS = 60000
const CALL_INVITE_VALIDITY_MS = 60000
const RECONNECT_DELAYS_MS = [1000, 2000, 4000, 8000]
const INITIAL_CONNECT_RETRY_DELAYS_MS = [0, 800, 1800]
const END_RETRY_DELAYS_MS = [1500, 4000]
const VIDEO_QUALITY_RESTORE_MS = 6000
const POOR_NETWORK_NOTICE_DELAY_MS = 3000
const CALL_STATUS_POLL_MS = 2000
const NATIVE_MEDIA_CONNECT_TIMEOUT_MS = 20000
const CALL_PAGE_MOUNT_TIMEOUT_MS = 5000
const CALL_PAGE_MOUNT_POLL_MS = 50
const CALL_PAGE_MOUNT_CONFIRMATIONS = 3
const CALL_PAGE_CLOSE_TIMEOUT_MS = 3000
const CALL_PAGE_CLOSE_POLL_MS = 20
const CALL_PAGE_OPEN_RETRY_DELAYS_MS = [120, 300, 700, 1500, 2500]
const TENCENT_VIDEO_ELEMENT_WAIT_MS = 5000
const TENCENT_VIDEO_ELEMENT_POLL_MS = 50
const REMOTE_VIDEO_ATTACH_DELAYS_MS = [0, 50, 150, 350, 750, 1500, 3000]
const REMOTE_SUBSCRIPTION_RETRY_DELAYS_MS = [250, 750, 1500]
const TAB_BAR_ROUTES = new Set([
  'pages/conversation/list/index',
  'pages/contact/index/index',
  'pages/discover/index/index',
  'pages/profile/index/index',
])
// The server accepts CN2 creation only for this explicit Tencent SDK region
// outage classification. Keep the client and server contract identical so a
// generic reconnect or UI error can never request the emergency route.
const TENCENT_REGION_FALLBACK_REASON_CODE = 'tencent-region-unavailable'

// #ifdef H5
const nativeCallSupported = true
// #endif

// #ifndef H5
const nativeCallSupported = true
const ConnectionQuality = {}
const RoomEvent = {}
const Track = { Kind: {}, Source: {} }
const VideoPresets = { h180: {}, h360: {}, h540: { resolution: {} } }
const VideoQuality = {}
const supportsAudioOutputSelection = () => false
const TRTC = {}
class Room {
  constructor() {
    throw new Error(NATIVE_CALL_UNAVAILABLE_MESSAGE)
  }
}
// #endif

export const useCallStore = defineStore('call', () => {
  const status = ref('idle')
  const direction = ref('')
  const callType = ref('c101')
  const roomName = ref('')
  const callUUID = ref('')
  const serverURL = ref('')
  const token = ref('')
  const mediaProvider = ref('tencent')
  const mediaEpoch = ref(1)
  const peer = ref({ userID: '', nickname: '', faceURL: '' })
  const reason = ref('')
  const muted = ref(false)
  const cameraEnabled = ref(false)
  const cameraFacingMode = ref('user')
  const speakerEnabled = ref(true)
  const audioPlaybackBlocked = ref(false)
  const audioPlaybackError = ref('')
  const hasRemoteAudio = ref(false)
  const microphoneError = ref('')
  const connectionError = ref('')
  const accepting = ref(false)
  const networkStatus = ref('idle')
  const videoQuality = ref('high')
  const durationSeconds = ref(0)
  const room = shallowRef(null)
  const nativeMediaCommand = ref(null)
  const nativeMediaConnected = ref(false)
  const nativeRemoteVideoReady = ref(false)
  const nativeVideoSurfaceReady = ref(false)
  const isMinimized = ref(false)

  let timeoutTimer = null
  let durationTimer = null
  let reconnectTimer = null
  let qualityRestoreTimer = null
  let poorNetworkNoticeTimer = null
  let statusPollTimer = null
  let statusPollInFlight = false
  let statusIdleConfirmations = 0
  let reconnectAttempts = 0
  let reconnectInProgress = false
  let mediaEverConnected = false
  let callPageOpening = false
  let callPageOpenRetryTimer = null
  let minimizeNavigationPending = false
  let restoreAfterMinimizeNavigation = false
  let callSession = 0
  let callAccepted = false
  let audioOutputDeviceId = 'default'
  let audioInputDeviceId = 'default'
  let videoInputDeviceId = 'default'
  let manuallyEnding = false
  let preparedLocalMediaStream = null
  let preparedMediaGeneration = 0
  const pendingCallDeadline = createCallPendingDeadline({ timeoutMs: CALL_TIMEOUT_MS })
  let inviteTimeoutInFlight = ''
  // TRTC does not own tracks supplied through option.audioTrack/videoTrack.
  // Keep the acquired stream until disconnect so hangup releases the devices.
  let tencentLocalMediaStream = null
  let roomCleanupPromise = Promise.resolve()
  let mediaConnectPromise = null
  let mediaConnectKey = ''
  let videoElements = { local: null, remote: null }
  let tencentCredentials = null
  let tencentClient = null
  let tencentRemoteVideo = null
  let tencentRemoteAudioUserID = ''
  let tencentFallbackInFlight = false
  let tencentLocalVideoStarted = false
  let tencentLocalVideoStartPromise = null
  let outgoingStartPromise = null
  // The call page is pushed on top of the current route. Keep the originating
  // conversation so a completed call can return to that chat instead of
  // always dropping the user on the conversation inbox.
  let returnConversation = null
  let cameraDisabledByUser = false
  let nativeTencentEngine = null
  let pendingRemoteVideoTrack = null
  let remoteVideoAttachTimer = null
  const remoteSubscriptionRetryTimers = new Map()
  const remoteSubscriptionAttempts = new Map()
  const remoteAudioElements = []
  let nativeMediaCommandID = 0
  let nativeConnectResolve = null
  let nativeConnectReject = null
  let nativeConnectTimer = null
  let lastCallKitControlRevision = 0
  let callKitHeld = false
  const remoteAudioTrackElements = new Map()
  const recentInviteExpirations = new Map()

  const isVideo = computed(() => callType.value === 'c100')
  const isNativeTencent = computed(() => isNativeAppRuntime() && mediaProvider.value === 'tencent')
  const isIncoming = computed(() => direction.value === 'incoming')
  const isActive = computed(() => status.value !== 'idle' && status.value !== 'ended')
  const statusText = computed(() => {
    if (status.value === 'ringing') return isVideo.value ? '视频来电' : '语音来电'
    if (status.value === 'calling') return '等待对方接听…'
    if (status.value === 'connecting') return '正在连接…'
    if (status.value === 'connected') return formatDuration(durationSeconds.value)
    if (status.value === 'reconnecting') return '网络重连中…'
    if (status.value === 'ended') return reason.value || '通话已结束'
    return ''
  })

  async function startOutgoing(target, type) {
    if (outgoingStartPromise) return outgoingStartPromise
    const promise = performStartOutgoing(target, type).finally(() => {
      if (outgoingStartPromise === promise) outgoingStartPromise = null
    })
    outgoingStartPromise = promise
    return promise
  }

  async function performStartOutgoing(target, type) {
    if (!ensureCallSupported()) return
    if (!isIMSessionReady()) {
      uni.showToast({ title: '消息服务正在连接，请稍后重试', icon: 'none' })
      return
    }
    if (isActive.value) {
      uni.showToast({ title: '当前已有通话', icon: 'none' })
      return
    }
    const contactStore = useContactStore()
    const denied = localCallAccessDenied(target?.userID, {
      friendList: contactStore.friendList,
      blackList: contactStore.blackList,
      official: isOfficialCustomerService(target?.userID),
    })
    if (denied) {
      const error = new Error(denied)
      error.msgKey = accessErrorKey(denied)
      throw error
    }
    await waitForRoomCleanup()
    resetState()
    rememberReturnConversation(target?.returnConversation || target?.conversation || null, target?.userID)
    callSession += 1
    const session = callSession
    direction.value = 'outgoing'
    callType.value = type === 'c100' ? 'c100' : 'c101'
    peer.value = {
      userID: target.userID || '',
      nickname: target.nickname || target.userID || '',
      faceURL: target.faceURL || '',
    }
    status.value = 'connecting'
    openCallPage()

    try {
      await requestNativeCallPermissions(callType.value === 'c100')
      if (session !== callSession || !isActive.value) return
      await prepareH5LocalMedia(callType.value === 'c100')
      if (session !== callSession || !isActive.value) return
      const response = await initiateCall({ userID: peer.value.userID, callType: callType.value, maxParticipants: 2 }, { silent: true })
      const data = response.data || {}
      if (session !== callSession || !isActive.value) {
        const detachedRoom = data.roomName || ''
        if (detachedRoom) {
          try {
            await endCall(detachedRoom, { silent: true, timeout: 8000 })
          } catch (error) {
            console.warn('[Call] cancelled outgoing room cleanup failed:', error)
            retryEndCall(detachedRoom)
          }
        }
        return
      }
      roomName.value = data.roomName || ''
      callUUID.value = data.callUUID || ''
      applyMediaCredentials(data)
      if (callUUID.value) {
        startOutgoingCallKitCall({
          uuid: callUUID.value,
          roomName: roomName.value,
          handle: peer.value.userID,
          name: peer.value.nickname,
          hasVideo: isVideo.value,
        })
      }
      status.value = 'calling'
      if (!callAccepted) startCallRingtone()
      startCallTimeout(data)
      // #ifdef H5
      await connectRoomWithRetry({ session, targetRoomName: roomName.value })
      // #endif
    } catch (error) {
      if (session !== callSession) return
      const access = accessErrorMessage(error)
      const failedRoom = roomName.value
      if (access) {
        if (failedRoom) {
          try {
            await endCall(failedRoom, { silent: true, timeout: 8000 })
          } catch (cleanupError) {
            console.warn('[Call] access-denied room cleanup failed:', cleanupError)
          }
        }
        finishLocally(access)
        const wrapped = new Error(access, { cause: error })
        wrapped.msgKey = error?.msgKey || error?.msg_key || ''
        throw wrapped
      }
      if (failedRoom && isActive.value) {
        stopCallRingtone()
        console.warn('[Call] outgoing connection failed; room preserved for recovery:', error)
        disconnectRoom({ cancelReconnect: false, reason: 'outgoing-failed' })
        connectionError.value = describeConnectionError(error)
        status.value = 'connection_failed'
        networkStatus.value = 'failed'
        return
      }
      const message = describeConnectionError(error)
      finishLocally(message)
      throw new Error(message, { cause: error })
    }
  }

  async function acceptIncoming({ fromCallKit = false } = {}) {
    if (!ensureCallSupported()) return
    if (status.value !== 'ringing' || !roomName.value || accepting.value) return
    const session = callSession
    const incomingRoomName = roomName.value
    if (!fromCallKit && callUUID.value) answerCallKitCall(callUUID.value)
    stopCallRingtone()
    await waitForRoomCleanup()
    clearCallTimeout()
    accepting.value = true
    connectionError.value = ''
    status.value = 'connecting'
    try {
      await requestNativeCallPermissions(isVideo.value)
      if (session !== callSession || roomName.value !== incomingRoomName || !isActive.value) return
      await prepareH5LocalMedia(isVideo.value)
      if (session !== callSession || roomName.value !== incomingRoomName || !isActive.value) return
      const response = await respondCall({ roomName: incomingRoomName, action: 'accept' })
      if (session !== callSession || roomName.value !== incomingRoomName || !isActive.value) return
      const data = response.data || {}
      applyMediaCredentials(data)
      callAccepted = true
      startCallTimeout()
      await connectRoomWithRetry({ session, targetRoomName: incomingRoomName })
    } catch (error) {
      if (session !== callSession || roomName.value !== incomingRoomName || !isActive.value) return
      try {
        const statusResponse = await getCallStatus()
        const serverCall = statusResponse?.data || {}
        if (
          session === callSession
          && roomName.value === incomingRoomName
          && (serverCall.status === 'idle' || serverCall.roomName !== incomingRoomName)
        ) {
          finishLocally('通话已结束', { closeDelay: 0 })
          return
        }
      } catch (statusError) {
        console.warn('[Call] verify failed acceptance state failed:', statusError)
      }
      if (session !== callSession || roomName.value !== incomingRoomName || !isActive.value) return
      console.warn('[Call] incoming connection failed; room preserved for recovery:', error)
      disconnectRoom({ cancelReconnect: false, reason: 'incoming-failed' })
      connectionError.value = describeConnectionError(error)
      status.value = 'connection_failed'
      networkStatus.value = 'failed'
    } finally {
      if (session === callSession) accepting.value = false
    }
  }

  async function retryConnection() {
    if (!roomName.value || accepting.value || !['connection_failed', 'connecting'].includes(status.value)) return
    const session = callSession
    const targetRoomName = roomName.value
    accepting.value = true
    connectionError.value = ''
    status.value = 'connecting'
    markMediaReconnecting()
    try {
      const acceptingInvitation = direction.value === 'incoming' && !callAccepted
      await requestNativeCallPermissions(isVideo.value)
      if (session !== callSession || roomName.value !== targetRoomName || !isActive.value) return
      await prepareH5LocalMedia(isVideo.value)
      if (session !== callSession || roomName.value !== targetRoomName || !isActive.value) return
      const response = acceptingInvitation
        ? await respondCall({ roomName: targetRoomName, action: 'accept' })
        : await getCallToken(targetRoomName, { silent: true, timeout: 8000 })
      if (session !== callSession || roomName.value !== targetRoomName || !isActive.value) return
      const data = response.data || {}
      if (Number(data.expiresAt) > 0 && Number(data.serverNow) > 0 && Number(data.expiresAt) <= Number(data.serverNow)) {
        finishLocally('等待接听已结束')
        return
      }
      applyMediaCredentials(data)
      if (acceptingInvitation || (data.expiresAt === 0 && Number(data.serverNow) > 0)) callAccepted = true
      startCallTimeout(data)
      await connectRoomWithRetry({ session, targetRoomName })
    } catch (error) {
      if (session !== callSession || roomName.value !== targetRoomName || !isActive.value) return
      console.warn('[Call] manual connection retry failed:', error)
      disconnectRoom({ cancelReconnect: false, reason: 'manual-retry-failed' })
      connectionError.value = describeConnectionError(error)
      status.value = 'connection_failed'
      networkStatus.value = 'failed'
    } finally {
      if (session === callSession) accepting.value = false
    }
  }

  async function rejectIncoming({ fromCallKit = false } = {}) {
    stopCallRingtone()
    if (!roomName.value) return finishLocally('已拒绝')
    const currentRoom = roomName.value
    const callKitEndHandled = fromCallKit
      || Boolean(callUUID.value && endCallKitCall(callUUID.value))
    clearCallTimeout()
    try {
      await respondCall({ roomName: currentRoom, action: 'reject' })
    } finally {
      finishLocally('已拒绝', { reportCallKitEnd: !callKitEndHandled })
    }
  }

  async function hangup({ fromCallKit = false } = {}) {
    if (!isActive.value) return
    stopCallRingtone()
    const currentRoom = roomName.value
    const callKitEndHandled = fromCallKit
      || Boolean(callUUID.value && endCallKitCall(callUUID.value))
    const localReason = direction.value === 'outgoing' && !callAccepted ? '已取消' : '通话已结束'
    manuallyEnding = true
    clearCallTimeout()
    clearReconnect()
    // Notify the peer before touching the native media engine. TRTC cleanup
    // can take several seconds on some Android devices; waiting for it first
    // leaves the other side ringing even though the user already hung up.
    const endPromise = currentRoom
      ? endCall(currentRoom, { silent: true, timeout: 8000 }).catch((error) => {
        console.warn('[Call] end call failed:', error)
        retryEndCall(currentRoom)
      })
      : Promise.resolve()
    // End the local UI immediately while media cleanup and peer notification
    // continue independently. A weak native cleanup path must never trap the
    // user on the call screen after they tap hang up.
    const cleanupPromise = disconnectRoom({ reason: 'hangup' })
    finishLocally(localReason, {
      disconnect: false,
      closeDelay: callAccepted ? 900 : 0,
      reportCallKitEnd: !callKitEndHandled,
    })
    await Promise.allSettled([cleanupPromise, endPromise])
  }

  async function handleSignalMessage(message, { enforceInviteExpiry = false } = {}) {
    const signal = extractSignal(message)
    if (!signal) return false
    const action = Number(signal.action || 0)
    const signalRoomName = signal.room?.id || signal.roomID || signal.roomName || signal.callID || signal.callId || ''
    if (!action || !signalRoomName) return false
    console.log('[Call] signal received:', {
      action,
      roomName: signalRoomName,
      callType: signal.callType,
      sendID: message?.sendID || signal.inviterInfo?.userID || '',
    })

    if (action === 1) {
      const inviteKey = getCallInviteKey(signal, signalRoomName)
      const inviterUserID = String(signal.inviterInfo?.userID || message?.sendID || '').trim()
      // Direct APNs can contain only callID/roomName. That is enough to ask
      // the durable status endpoint for recovery, but not enough to create a
      // renderable call page. Creating a partial ringing state here makes the
      // invalid-call page close and reopen forever.
      if (enforceInviteExpiry && !inviterUserID) {
        console.warn('[Call] APNs invitation is missing caller identity; recovering from call status:', inviteKey)
        return false
      }
      // The durable call-status endpoint is authoritative for OpenIM events.
      // Only APNs payloads need a client-side freshness check: OpenIM can
      // legitimately deliver an invite after a slow cold-start login.
      if (enforceInviteExpiry && isCallInviteExpired(signal, message, signalRoomName)) {
        console.warn('[Call] ignored expired incoming invitation:', inviteKey)
        return true
      }
      if (isActive.value && direction.value === 'incoming' && roomName.value === signalRoomName) {
        if (!callUUID.value && signal.callUUID) callUUID.value = signal.callUUID
        return true
      }
      if (!claimCallInvite(inviteKey)) return true
      if (isActive.value) {
        retryCallSignal({
          action: 'busy',
          roomName: signalRoomName,
          recvID: signal.inviterInfo?.userID || message.sendID || '',
        })
        return true
      }
      resetState()
      callSession += 1
      direction.value = 'incoming'
      roomName.value = signalRoomName
      callUUID.value = signal.callUUID || ''
      callType.value = Number(signal.callType) === 100 || signal.callType === 'c100' ? 'c100' : 'c101'
      peer.value = {
        userID: inviterUserID,
        nickname: signal.inviterInfo?.nickname || message.senderNickname || '未知用户',
        faceURL: signal.inviterInfo?.faceURL || message.senderFaceUrl || '',
      }
      rememberReturnConversation(null, inviterUserID)
      status.value = 'ringing'
      // Only an active native CallKit call owns the ringtone. In foreground,
      // iOS performs a short compliance-only report and clears it immediately,
      // so OpenIM remains responsible for the visible page and App ringtone.
      if (!isCallKitCall(signalRoomName, callUUID.value)) startCallRingtone()
      openCallPage()
      startCallTimeout()
      return true
    }

    if (signalRoomName !== roomName.value) return true
    if (action === 2 && direction.value === 'outgoing') {
      if (!isActive.value) return true
      stopCallRingtone()
      clearCallTimeout()
      callAccepted = true
      if (callUUID.value) reportOutgoingCallKitConnected(callUUID.value)
      if (status.value !== 'connected') status.value = 'connecting'
      // #ifndef H5
      if (!room.value) {
        try {
          await connectRoomWithRetry({ session: callSession, targetRoomName: roomName.value })
        } catch (error) {
          if (!isActive.value) return true
          connectionError.value = describeConnectionError(error)
          status.value = 'connection_failed'
          networkStatus.value = 'failed'
        }
      }
      // #endif
      return true
    }
    if (action === 6) {
      const nextCallType = Number(signal.callType) === 100 || signal.callType === 'c100' ? 'c100' : 'c101'
      callType.value = nextCallType
      if (callUUID.value && isCallKitCall(signalRoomName, callUUID.value)) {
        updateCallKitVideo(callUUID.value, nextCallType === 'c100')
      }
      if (nextCallType === 'c101' && cameraEnabled.value) {
        // #ifndef H5
        if (mediaProvider.value === 'tencent' && isNativeAppRuntime()) nativeTencentEngine?.setCameraEnabled(false)
        else sendNativeMediaCommand('camera', { enabled: false })
        cameraEnabled.value = false
        // #endif
        // #ifdef H5
        if (!room.value) return true
        try {
          if (mediaProvider.value === 'tencent' && isNativeAppRuntime()) nativeTencentEngine?.setCameraEnabled(false)
          else if (mediaProvider.value === 'tencent') {
            await tencentClient?.stopLocalVideo()
            tencentLocalMediaStream?.getVideoTracks?.().forEach((track) => track.stop())
            tencentLocalVideoStarted = false
          }
          else await room.value.localParticipant.setCameraEnabled(false)
          cameraEnabled.value = false
        } catch (error) {
          console.warn('[Call] disable camera after remote audio switch failed:', error)
        }
        // #endif
      }
      return true
    }
    if (action === 9 && signal.mediaProvider === 'cn2' && signal.cn2FallbackApproved === true) {
      let nextEpoch = 0
      try { nextEpoch = parseMediaEpoch(signal, 0) } catch { return true }
      if (nextEpoch <= mediaEpoch.value || tencentFallbackInFlight) return true
      await switchWholeCallToCN2('peer requested fallback', { requestFallback: false, expectedEpoch: nextEpoch })
      return true
    }

    const endReasons = {
      3: '对方已拒绝',
      4: '对方已取消',
      5: '通话已结束',
      7: '对方忙线中',
      8: '无人接听',
    }
    if (endReasons[action]) {
      finishLocally(endReasons[action])
    }
    return true
  }

  async function handlePushInvitation(payload) {
    const invitation = extractPushInvitation(payload)
    if (!invitation) return false
    return handleSignalMessage({
      contentType: 1403,
      content: invitation,
      sendTime: invitation.sentAt || payload?.sendTime || payload?.sentAt || 0,
      senderNickname: invitation.inviterInfo?.nickname || '',
    }, { enforceInviteExpiry: true })
  }

  function claimCallInvite(inviteKey, now = Date.now()) {
    if (!inviteKey) return false
    for (const [key, expiresAt] of recentInviteExpirations) {
      if (expiresAt <= now) recentInviteExpirations.delete(key)
    }
    if ((recentInviteExpirations.get(inviteKey) || 0) > now) {
      console.log('[Call] duplicate invitation suppressed:', inviteKey)
      return false
    }
    recentInviteExpirations.set(inviteKey, now + CALL_INVITE_VALIDITY_MS)
    return true
  }

  function startStatusPolling() {
    if (!nativeCallSupported) return
    void pollCallStatus()
    if (statusPollTimer) return
    statusPollTimer = setInterval(pollCallStatus, CALL_STATUS_POLL_MS)
  }

  function stopStatusPolling() {
    if (statusPollTimer) clearInterval(statusPollTimer)
    statusPollTimer = null
    statusPollInFlight = false
  }

  async function pollCallStatus() {
    if (statusPollInFlight || !getBusinessToken()) return
    const requestedSession = callSession
    const requestedAuthSession = getAuthSessionID()
    const requestedRoomName = roomName.value
    statusPollInFlight = true
    try {
      const response = await getCallStatus()
      const data = response?.data || {}
      if (requestedSession !== callSession || requestedAuthSession !== getAuthSessionID()) return

      if (isActive.value && !hasCallPresentationContext()) {
        // Discard a partial APNs-created state so the authoritative ringing
        // response below can rebuild it with peer identity and call type.
        console.warn('[Call] clearing incomplete active call before status recovery:', roomName.value)
        resetState()
      }

      if (isActive.value) {
        // Ignore a stale response from a poll that started before this call.
        if (requestedSession !== callSession || requestedRoomName !== roomName.value) return
        if (data.roomName === roomName.value && !callAccepted && ['calling', 'ringing'].includes(data.status)) startCallTimeout(data)
        ensureActiveCallPage()
        let polledMediaEpoch = 0
        try { polledMediaEpoch = parseMediaEpoch(data, 0) } catch { polledMediaEpoch = 0 }
        if (
          data.roomName === roomName.value
          && data.mediaProvider === 'cn2'
          && data.cn2FallbackApproved === true
          && polledMediaEpoch > mediaEpoch.value
          && !tencentFallbackInFlight
        ) {
          await switchWholeCallToCN2('status polling recovered media switch', {
            requestFallback: false,
            expectedEpoch: polledMediaEpoch,
          })
          return
        }
        if (
          direction.value === 'outgoing'
          && data.status === 'in_call'
          && data.roomName === roomName.value
          && !callAccepted
        ) {
          stopCallRingtone()
          clearCallTimeout()
          callAccepted = true
          if (callUUID.value) reportOutgoingCallKitConnected(callUUID.value)
          status.value = 'connecting'
          markMediaReconnecting()
          try {
            const tokenResponse = await getCallToken(roomName.value, { silent: true, timeout: 8000 })
            if (requestedSession !== callSession || requestedRoomName !== roomName.value || !isActive.value) return
            applyMediaCredentials(tokenResponse?.data || {})
            startCallTimeout()
            await connectRoomWithRetry({ session: requestedSession, targetRoomName: requestedRoomName })
          } catch (error) {
            if (requestedSession !== callSession || requestedRoomName !== roomName.value || !isActive.value) return
            console.warn('[Call] accepted outgoing status recovery failed:', error)
            disconnectRoom({ cancelReconnect: false, reason: 'accepted-status-recovery-failed' })
            connectionError.value = describeConnectionError(error)
            status.value = 'connection_failed'
            networkStatus.value = 'failed'
          }
          return
        }
        if (data.status === 'idle' && roomName.value) {
          statusIdleConfirmations += 1
          if (statusIdleConfirmations >= 2) finishLocally('通话已结束')
        } else {
          statusIdleConfirmations = 0
        }
        return
      }

      if (!['ringing', 'calling'].includes(data.status) || !data.roomName || !data.peerID) return

      // A ringing response from the authenticated call-status endpoint is
      // current server state, even when the matching APNs/OpenIM invitation
      // was already deduplicated. Rebuild missing local state unconditionally.

      let peerInfo = { userID: data.peerID, nickname: data.peerID, faceURL: '' }
      const friend = useContactStore().friendList.find((item) => (
        (item.friendUserID || item.userID) === data.peerID
      ))
      if (friend) {
        peerInfo = {
          userID: data.peerID,
          nickname: friend.remark || friend.nickname || data.peerID,
          faceURL: friend.faceURL || '',
        }
      }
      try {
        const userResponse = await getUsersInfo([data.peerID])
        const users = userResponse?.data || []
        const user = Array.isArray(users) ? users[0] : null
        if (user) {
          peerInfo = {
            userID: data.peerID,
            nickname: user.nickname || data.peerID,
            faceURL: user.faceURL || '',
          }
        }
      } catch (error) {
        console.warn('[Call] load polled caller profile failed:', error)
      }

      if (isActive.value || requestedSession !== callSession || requestedAuthSession !== getAuthSessionID()) return
      resetState()
      callSession += 1
      direction.value = data.status === 'calling' ? 'outgoing' : 'incoming'
      roomName.value = data.roomName
      callUUID.value = data.callUUID || callUUID.value || ''
      callType.value = data.callType === 'c100' ? 'c100' : 'c101'
      peer.value = peerInfo
      rememberReturnConversation(null, peerInfo.userID)
      status.value = data.status
      if (!isCallKitCall(data.roomName, callUUID.value)) startCallRingtone()
      openCallPage()
      startCallTimeout(data)
      if (direction.value === 'outgoing' && pendingCallDeadline.remainingMs(`${callSession}:${roomName.value}`) > 0) {
        const restoredSession = callSession, restoredRoom = roomName.value
        try {
          const response = await getCallToken(restoredRoom, { silent: true, timeout: 8000 })
          if (restoredSession !== callSession || restoredRoom !== roomName.value || !isActive.value) return
          applyMediaCredentials(response.data || {})
          await connectRoomWithRetry({ session: restoredSession, targetRoomName: restoredRoom })
        } catch (error) {
          if (restoredSession !== callSession || restoredRoom !== roomName.value || !isActive.value) return
          connectionError.value = describeConnectionError(error)
          status.value = 'connection_failed'
        }
      }
    } catch (error) {
      const message = error?.message || error?.errMsg || ''
      if (!/network|timeout/i.test(message)) console.warn('[Call] status polling failed:', error)
    } finally {
      statusPollInFlight = false
    }
  }

  async function connectRoom({ reconnect = false, session = callSession } = {}) {
    if (tencentFallbackInFlight && mediaProvider.value === 'tencent') return
    if (mediaProvider.value === 'tencent') return connectTencentRoom({ reconnect, session })
    if (!roomName.value || !serverURL.value || !token.value) throw new Error('通话连接参数不完整')
    // #ifndef H5
    return connectNativeMedia({ reconnect, session })
    // #endif
    // #ifdef H5
    const connectingRoomName = roomName.value
    await disconnectRoom({
      cancelReconnect: false,
      preservePreparedMedia: true,
      reason: reconnect ? 'reconnect-replace' : 'connect-replace',
    })
    if (session !== callSession || !isActive.value) return
    manuallyEnding = false
    const nextRoom = markRaw(new Room({
      // A call only has one remote participant. Keeping the subscription active
      // avoids a DOM-mount visibility race pausing the only remote video track.
      adaptiveStream: false,
      // One-to-one calls have no spare video layers: pausing the only sender
      // while subscriptions settle can leave both peers permanently at zero
      // encoded frames.
      dynacast: false,
      videoCaptureDefaults: {
        resolution: VideoPresets.h540.resolution,
        frameRate: 24,
      },
      publishDefaults: {
        simulcast: true,
        degradationPreference: 'maintain-framerate',
        videoSimulcastLayers: [VideoPresets.h180, VideoPresets.h360],
      },
    }))
    room.value = nextRoom

    nextRoom.on(RoomEvent.ParticipantConnected, (participant) => {
      subscribeParticipantTracks(participant)
      markConnected()
    })
    nextRoom.on(RoomEvent.TrackPublished, (publication) => subscribeRemotePublication(publication))
    nextRoom.on(RoomEvent.TrackSubscribed, (track, publication) => {
      clearRemoteSubscriptionRetry(publication?.trackSid || track?.sid)
      if (track.kind === Track.Kind.Video) {
        pendingRemoteVideoTrack = track
        attachRemoteVideoWhenReady(track)
      } else {
        attachRemoteTrack(track)
      }
      // A subscribed remote media track proves the peer is present. This also
      // covers the fast-accept race where ParticipantConnected can arrive
      // while a retry is replacing the room instance.
      if (room.value === nextRoom && session === callSession && isActive.value) markConnected()
    })
    nextRoom.on(RoomEvent.TrackUnsubscribed, (track) => {
      if (track === pendingRemoteVideoTrack) {
        pendingRemoteVideoTrack = null
        clearRemoteVideoAttachTimer()
      }
      detachRemoteTrack(track)
    })
    nextRoom.on(RoomEvent.TrackSubscriptionFailed, (trackSid, participant) => {
      const publication = participant?.trackPublications?.get?.(trackSid)
      if (publication) scheduleRemoteSubscriptionRetry(publication)
    })
    nextRoom.on(RoomEvent.TrackUnpublished, (publication) => {
      clearRemoteSubscriptionRetry(publication?.trackSid)
    })
    if (RoomEvent.AudioPlaybackStatusChanged) {
      nextRoom.on(RoomEvent.AudioPlaybackStatusChanged, syncAudioPlaybackStatus)
    }
    nextRoom.on(RoomEvent.LocalTrackPublished, (publication) => {
      if (publication.track) {
        attachLocalTrack(publication.track)
        applyVideoPublishingQuality(videoQuality.value, nextRoom)
      }
    })
    nextRoom.on(RoomEvent.ConnectionQualityChanged, (quality, participant) => {
      if (room.value !== nextRoom || session !== callSession || participant !== nextRoom.localParticipant) return
      handleLocalConnectionQuality(quality, nextRoom, session)
    })
    nextRoom.on(RoomEvent.Reconnecting, () => {
      if (room.value !== nextRoom || session !== callSession) return
      markMediaReconnecting()
    })
    nextRoom.on(RoomEvent.Reconnected, () => {
      if (room.value !== nextRoom || session !== callSession) return
      reconnectAttempts = 0
      networkStatus.value = 'connected'
      status.value = nextRoom.remoteParticipants.size > 0 ? 'connected' : 'calling'
    })
    nextRoom.on(RoomEvent.Disconnected, () => {
      if (room.value !== nextRoom || session !== callSession || manuallyEnding || !isActive.value) return
      room.value = null
      scheduleReconnect(session, connectingRoomName)
    })

    await nextRoom.connect(serverURL.value, token.value, {
      autoSubscribe: false,
      maxRetries: 1,
      peerConnectionTimeout: 8000,
      websocketTimeout: 8000,
    })
    if (session !== callSession || roomName.value !== connectingRoomName || manuallyEnding || !isActive.value) {
      try { await nextRoom.disconnect(true) } catch (error) { console.warn('[Call] stale room disconnect failed:', error) }
      return
    }
    subscribeExistingRemoteTracks(nextRoom)
    const microphoneEnabled = reconnect ? !muted.value : true
    const videoEnabled = isVideo.value && (reconnect ? cameraEnabled.value : true)
    try {
      microphoneError.value = ''
      const localMedia = await enableLocalMedia(nextRoom, microphoneEnabled, videoEnabled)
      cameraEnabled.value = localMedia.videoEnabled
    } catch (error) {
      microphoneError.value = describeLocalMediaError(error, videoEnabled)
      throw new Error(microphoneError.value, { cause: error })
    }
    muted.value = !microphoneEnabled
    if (audioOutputDeviceId !== 'default' && supportsAudioOutputSelection()) {
      try {
        await nextRoom.switchActiveDevice('audiooutput', audioOutputDeviceId)
      } catch (error) {
        audioOutputDeviceId = 'default'
        speakerEnabled.value = true
        console.warn('[Call] restore audio output after reconnect failed:', error)
      }
    }
    reconnectAttempts = 0
    networkStatus.value = 'connected'
    attachExistingTracks()
    void unlockAudioPlayback()
    if (nextRoom.remoteParticipants.size > 0 || hasRemoteAudio.value) markConnected()
    // #endif
  }

  function connectNativeMedia({ reconnect = false, session = callSession } = {}) {
    if (session !== callSession || !isActive.value) return Promise.resolve()
    clearNativeConnectWaiter()
    manuallyEnding = false
    nativeMediaConnected.value = false
    nativeRemoteVideoReady.value = false
    nativeVideoSurfaceReady.value = false
    setNativeCallWakeLock(true)
    setNativeSpeakerEnabled(speakerEnabled.value)
    sendNativeMediaCommand('connect', {
      serverURL: serverURL.value,
      token: token.value,
      videoEnabled: isVideo.value && (reconnect ? cameraEnabled.value : true),
      microphoneEnabled: reconnect ? !muted.value : true,
      facingMode: cameraFacingMode.value,
    })
    return new Promise((resolve, reject) => {
      nativeConnectResolve = resolve
      nativeConnectReject = reject
      nativeConnectTimer = setTimeout(() => {
        clearNativeConnectWaiter(new Error('App 音视频连接超时，请检查网络后重试'))
      }, NATIVE_MEDIA_CONNECT_TIMEOUT_MS)
    })
  }

  function sendNativeMediaCommand(action, payload = {}) {
    nativeMediaCommandID += 1
    nativeMediaCommand.value = {
      id: nativeMediaCommandID,
      action,
      payload,
      createdAt: Date.now(),
    }
  }

  function clearNativeConnectWaiter(error = null) {
    if (nativeConnectTimer) clearTimeout(nativeConnectTimer)
    nativeConnectTimer = null
    const resolve = nativeConnectResolve
    const reject = nativeConnectReject
    nativeConnectResolve = null
    nativeConnectReject = null
    if (error && reject) reject(error)
    else if (!error && resolve) resolve()
  }

  function handleNativeMediaEvent(event = {}) {
    const type = String(event.type || '')
    const data = event.data || {}
    if (type === 'room-ready') {
      nativeMediaConnected.value = true
      muted.value = !Boolean(data.microphoneEnabled)
      cameraEnabled.value = Boolean(data.cameraEnabled)
      microphoneError.value = ''
      networkStatus.value = 'connected'
      clearNativeConnectWaiter()
      return
    }
    if (type === 'participant-connected') {
      markConnected()
      return
    }
    if (type === 'remote-audio') {
      hasRemoteAudio.value = Boolean(data.available)
      if (data.available) markConnected()
      return
    }
    if (type === 'remote-video') {
      nativeRemoteVideoReady.value = Boolean(data.available)
      if (data.available) markConnected()
      return
    }
    if (type === 'media-state') {
      if (typeof data.microphoneEnabled === 'boolean') muted.value = !data.microphoneEnabled
      if (typeof data.cameraEnabled === 'boolean') cameraEnabled.value = data.cameraEnabled
      if (data.facingMode) cameraFacingMode.value = data.facingMode
      return
    }
    if (type === 'media-error') {
      const target = data.scope === 'camera' ? '摄像头' : '麦克风'
      microphoneError.value = callMediaErrorMessage(data, { stage: 'capture', device: data.scope === 'camera' ? 'camera' : 'microphone' })
      console.warn(`[Call] App ${target} startup failed:`, data)
      return
    }
    if (type === 'quality') {
      const quality = String(data.quality || '').toLowerCase()
      if (quality === 'poor' || quality === 'lost') {
        networkStatus.value = 'poor'
        videoQuality.value = 'low'
      } else if (quality) {
        networkStatus.value = 'connected'
        videoQuality.value = quality === 'excellent' ? 'high' : 'medium'
      }
      return
    }
    if (type === 'reconnecting') {
      markMediaReconnecting()
      return
    }
    if (type === 'reconnected') {
      nativeMediaConnected.value = true
      networkStatus.value = 'connected'
      status.value = hasRemoteAudio.value || nativeRemoteVideoReady.value ? 'connected' : 'calling'
      return
    }
    if (type === 'disconnected') {
      nativeMediaConnected.value = false
      nativeRemoteVideoReady.value = false
      nativeVideoSurfaceReady.value = false
      hasRemoteAudio.value = false
      if (!manuallyEnding && isActive.value) scheduleReconnect(callSession, roomName.value)
      return
    }
    if (type === 'audio-playback-blocked') {
      audioPlaybackBlocked.value = true
      audioPlaybackError.value = callMediaErrorMessage(data, { stage: 'playback', device: 'speaker' })
      return
    }
    if (type === 'error') {
      const message = data.message || 'App 音视频模块运行失败'
      microphoneError.value = callMediaErrorMessage(data, { stage: 'capture' })
      clearNativeConnectWaiter(new Error(message))
    }
  }

  function isApprovedCN2Credentials(data = {}) {
    const epoch = parseMediaEpoch(data, 0)
    const hasLiveKitCredentials = Boolean(data.serverURL && (data.token || data.callerToken))
    return String(data.mediaProvider || '').toLowerCase() === 'cn2'
      && data.cn2FallbackApproved === true
      && Number.isInteger(epoch)
      && epoch >= 2
      && Boolean(String(data.mediaNode || '').trim())
      && hasLiveKitCredentials
  }

  function applyMediaCredentials(data = {}) {
    const declaredProvider = String(data.mediaProvider || '').toLowerCase()
    const hasTencentCredentials = Boolean(data.sdkAppID && data.userSig && data.userID && data.roomID)
    const incomingEpoch = parseMediaEpoch(data, 1)
    const currentProvider = mediaProvider.value
    if (declaredProvider === 'cn2') {
      if (!isApprovedCN2Credentials(data) || incomingEpoch < mediaEpoch.value) {
        throw new Error('CN2 emergency route is not explicitly approved or is stale')
      }
    } else if (currentProvider === 'cn2') {
      // Once an emergency route is active, a late/partial Tencent response
      // must not silently move the call back or corrupt the active provider.
      throw new Error('Ignoring stale Tencent credentials after CN2 activation')
    } else if (declaredProvider && declaredProvider !== 'tencent') {
      throw new Error('Unknown media provider; Tencent primary route was not changed')
    } else if (!hasTencentCredentials) {
      // Never infer CN2 from a missing/legacy provider field or stray LiveKit
      // fields. A malformed primary response remains a primary-path failure.
      throw new Error('Tencent primary credentials are incomplete; CN2 was not selected')
    }
    const provider = declaredProvider === 'cn2' ? 'cn2' : 'tencent'
    mediaProvider.value = provider
    mediaEpoch.value = Math.max(mediaEpoch.value, incomingEpoch)
    if (provider === 'cn2') {
      serverURL.value = config.getLiveKitUrl(data.serverURL || serverURL.value)
      token.value = data.token || data.callerToken || ''
      tencentCredentials = null
      console.log('[Call] CN2 credentials applied:', {
        mediaNode: data.mediaNode || '',
        mediaEpoch: mediaEpoch.value,
        serverURL: serverURL.value,
      })
      return
    }
    tencentCredentials = {
      sdkAppID: Number(data.sdkAppID || 0),
      userSig: data.userSig || '',
      userID: data.userID || '',
      roomID: Number(data.roomID || 0),
    }
    serverURL.value = ''
    token.value = ''
  }

  async function connectTencentRoom({ reconnect = false, session = callSession } = {}) {
    const credentials = tencentCredentials
    if (!credentials?.sdkAppID || !credentials.userSig || !credentials.userID || !credentials.roomID) {
      throw new Error('腾讯 RTC 连接凭证不完整')
    }
    const connectingRoomName = roomName.value
    await disconnectRoom({ cancelReconnect: false, preservePreparedMedia: true, reason: reconnect ? 'trtc-reconnect' : 'trtc-connect' })
    if (session !== callSession || !isActive.value) return

    if (isNativeAppRuntime()) {
      return connectNativeTencentRoom({ credentials, reconnect, session, connectingRoomName })
    }

    const client = markRaw(TRTC.create())
    tencentClient = client
    room.value = client
    manuallyEnding = false
    let entered = false
    const active = () => tencentClient === client && session === callSession && roomName.value === connectingRoomName && isActive.value
    client.on(TRTC.EVENT.REMOTE_USER_ENTER, () => { if (active()) markConnected() })
    client.on(TRTC.EVENT.REMOTE_AUDIO_AVAILABLE, ({ userId }) => {
      if (!active()) return
      tencentRemoteAudioUserID = userId
      hasRemoteAudio.value = true
      markConnected()
    })
    client.on(TRTC.EVENT.REMOTE_AUDIO_UNAVAILABLE, ({ userId }) => {
      if (!active()) return
      if (tencentRemoteAudioUserID === userId) tencentRemoteAudioUserID = ''
      hasRemoteAudio.value = false
    })
    client.on(TRTC.EVENT.REMOTE_VIDEO_AVAILABLE, async ({ userId, streamType }) => {
      if (!active()) return
      tencentRemoteVideo = { userId, streamType }
      await attachTencentRemoteVideo(client)
      markConnected()
    })
    client.on(TRTC.EVENT.REMOTE_VIDEO_UNAVAILABLE, ({ userId }) => {
      if (tencentRemoteVideo?.userId === userId) tencentRemoteVideo = null
    })
    client.on(TRTC.EVENT.AUTOPLAY_FAILED, () => {
      if (!active()) return
      audioPlaybackBlocked.value = true
      audioPlaybackError.value = '点击此处允许浏览器播放通话声音'
    })
    client.on(TRTC.EVENT.NETWORK_QUALITY, ({ uplinkNetworkQuality, downlinkNetworkQuality }) => {
      if (!active()) return
      const worst = Math.max(Number(uplinkNetworkQuality || 0), Number(downlinkNetworkQuality || 0))
      if (worst >= 4) {
        networkStatus.value = 'poor'
        videoQuality.value = 'low'
      } else if (worst > 0) {
        networkStatus.value = 'connected'
        videoQuality.value = 'high'
      }
    })
    client.on(TRTC.EVENT.CONNECTION_STATE_CHANGED, ({ state }) => {
      if (!active() || manuallyEnding) return
      if (state === 'CONNECTING') {
        markMediaReconnecting()
      } else if (state === 'CONNECTED') {
        networkStatus.value = 'connected'
      } else if (state === 'DISCONNECTED') {
        scheduleReconnect(session, connectingRoomName)
      }
    })
    client.on(TRTC.EVENT.ERROR, (error) => {
      if (!active()) return
      if (!entered) {
        connectionError.value = describeConnectionError(error)
        return
      }
      handlePermanentTencentRuntimeError(error)
    })

    await client.enterRoom({
      sdkAppId: credentials.sdkAppID,
      userId: credentials.userID,
      userSig: credentials.userSig,
      roomId: credentials.roomID,
      scene: TRTC.TYPE.SCENE_RTC,
      autoReceiveAudio: true,
      autoReceiveVideo: false,
      enableAutoPlayDialog: false,
    })
    entered = true
    if (!active()) {
      await client.exitRoom().catch(() => {})
      client.destroy()
      return
    }
    try {
      microphoneError.value = ''
      const prepared = takePreparedLocalMediaStream()
      tencentLocalMediaStream = prepared
      const audioTrack = prepared?.getAudioTracks?.()[0]
      const videoTrack = isVideo.value ? prepared?.getVideoTracks?.()[0] : null
      await client.startLocalAudio({
        mute: reconnect ? muted.value : false,
        ...(audioTrack ? { option: { audioTrack } } : audioInputDeviceId !== 'default' ? { option: { microphoneId: audioInputDeviceId } } : {}),
      })
      if (!active()) return
      muted.value = reconnect ? muted.value : false
      if (isVideo.value) {
        cameraEnabled.value = true
        await ensureTencentLocalVideoAttached(client, { videoTrack, requireElement: true })
      }
      if (!active()) return
      prepared?.getTracks?.().forEach((track) => {
        if (track !== audioTrack && track !== videoTrack) track.stop()
      })
    } catch (error) {
      microphoneError.value = describeLocalMediaError(error, isVideo.value)
      throw error
    }
    reconnectAttempts = 0
    networkStatus.value = 'connected'
    if (tencentRemoteVideo) await attachTencentRemoteVideo(client)
  }

  async function connectNativeTencentRoom({ credentials, reconnect, session, connectingRoomName }) {
    const engine = getNativeTRTCEngine()
    if (!engine) throw new Error('原生 TRTC 引擎加载失败')
    nativeTencentEngine = engine
    let entered = false
    const active = () => (
      nativeTencentEngine === engine
      && session === callSession
      && roomName.value === connectingRoomName
      && isActive.value
    )
    bindNativeTRTCEvents((eventName, data = {}) => {
      if (!active()) return
      if (
        eventName === 'video-layout'
        || eventName === 'video-layout-mounted'
        || eventName === 'video-layout-host'
        || eventName === 'local-video-state'
        || eventName === 'remote-video-state'
        || eventName === 'camera-ready'
        || eventName === 'first-video-frame'
      ) {
        console.info('[Call] native TRTC video layout:', data)
        if (eventName === 'local-video-state' && data.available) nativeVideoSurfaceReady.value = true
        if (
          eventName === 'first-video-frame'
          && String(data.userID || '').length > 0
          && Number(data.width || 0) > 0
          && Number(data.height || 0) > 0
        ) {
          nativeRemoteVideoReady.value = true
          nativeVideoSurfaceReady.value = true
        }
        return
      }
      if (eventName === 'native-control') {
        const action = String(data.action || '')
        console.info('[Call] native control:', action)
        if (action === 'hangup') void hangup()
        else if (action === 'mute') void toggleMute()
        else if (action === 'camera') void toggleCamera()
        else if (action === 'switch-camera') void switchCamera()
        else if (action === 'speaker') void toggleSpeaker()
        else if (action === 'minimize') minimizeCall()
        else if (action === 'restore') requestRestoreCall()
        return
      }
      if (eventName === 'video-layout-error') {
        connectionError.value = callMediaErrorMessage(data, { stage: 'connect', device: 'camera' })
        return
      }
      if (eventName === 'remote-user-enter') {
        markConnected()
      } else if (eventName === 'remote-user-leave') {
        hasRemoteAudio.value = false
        nativeRemoteVideoReady.value = false
        nativeVideoSurfaceReady.value = false
        statusIdleConfirmations = 0
        if (!manuallyEnding) finishLocally('对方已挂断')
      } else if (eventName === 'remote-audio') {
        hasRemoteAudio.value = Boolean(data.available)
        if (data.available) markConnected()
      } else if (eventName === 'remote-video') {
        nativeRemoteVideoReady.value = Boolean(data.available)
        if (!data.available) nativeVideoSurfaceReady.value = false
        if (data.available) markConnected()
      } else if (eventName === 'network-quality') {
        const quality = Number(data.quality || 0)
        networkStatus.value = quality >= 4 ? 'poor' : 'connected'
        videoQuality.value = quality >= 4 ? 'low' : 'high'
      } else if (eventName === 'reconnecting' || eventName === 'connection-lost') {
        markMediaReconnecting()
      } else if (eventName === 'reconnected') {
        networkStatus.value = 'connected'
        status.value = callAccepted ? 'connected' : 'calling'
      } else if (eventName === 'error') {
        const error = createTencentError(data, '原生 TRTC 运行错误')
        if (entered) handlePermanentTencentRuntimeError(error)
        else connectionError.value = describeConnectionError(error)
      }
    })
    room.value = markRaw({ native: true, provider: 'tencent', name: connectingRoomName })
    manuallyEnding = false
    nativeVideoSurfaceReady.value = false
    if (isVideo.value) {
      if (isMinimized.value) setNativeTRTCVideoMinimized(true)
      else mountNativeTRTCVideo()
    }
    await enterNativeTRTCRoom({
      sdkAppID: credentials.sdkAppID,
      userID: credentials.userID,
      userSig: credentials.userSig,
      roomID: credentials.roomID,
      video: isVideo.value && (reconnect ? cameraEnabled.value : true),
      muted: reconnect ? muted.value : false,
      speaker: speakerEnabled.value,
    })
    entered = true
    if (!active()) {
      releaseNativeTRTCEngine()
      return
    }
    muted.value = reconnect ? muted.value : false
    cameraEnabled.value = isVideo.value && (reconnect ? cameraEnabled.value : true)
    microphoneError.value = ''
    reconnectAttempts = 0
    networkStatus.value = 'connected'
  }

  function syncCallKitMediaSession(active) {
    if (!isIOSCallKitRuntime() || !isActive.value) return
    if (!isCallKitCall(roomName.value, callUUID.value)) return
    if (!isNativeAppRuntime() || mediaProvider.value !== 'tencent') return
    const engine = nativeTencentEngine || getNativeTRTCEngine()
    if (!engine || typeof engine.syncCallKitAudioSession !== 'function') return
    engine.syncCallKitAudioSession(Boolean(active))
    if (active && isVideo.value && cameraEnabled.value) engine.setCameraEnabled(true)
  }

  function applyCallKitHeldState(nextHeld) {
    callKitHeld = Boolean(nextHeld)
    if (mediaProvider.value === 'tencent' && isNativeAppRuntime()) {
      const engine = nativeTencentEngine || getNativeTRTCEngine()
      engine?.setHeld?.(callKitHeld)
      return
    }
    sendNativeMediaCommand('hold', {
      held: callKitHeld,
      microphoneEnabled: !muted.value,
      cameraEnabled: isVideo.value && cameraEnabled.value,
    })
  }

  function setCallHeld(nextHeld, { fromCallKit = false } = {}) {
    if (!isActive.value || !callUUID.value || !isCallKitCall(roomName.value, callUUID.value)) return false
    if (!fromCallKit) setCallKitHeld(callUUID.value, Boolean(nextHeld))
    applyCallKitHeldState(nextHeld)
    return true
  }

  function syncCallKitControlState(state = null) {
    if (!state || !isActive.value || !isCallKitCall(roomName.value, callUUID.value)) return
    const stateUUID = String(state.callUUID || '').trim().toLowerCase()
    if (stateUUID && stateUUID !== String(callUUID.value || '').trim().toLowerCase()) return
    const revision = Number(state.revision || 0)
    if (!Number.isSafeInteger(revision) || revision <= lastCallKitControlRevision) return
    lastCallKitControlRevision = revision

    if (typeof state.muted === 'boolean' && state.muted !== muted.value) {
      muted.value = state.muted
      if (mediaProvider.value === 'tencent' && isNativeAppRuntime()) {
        const engine = nativeTencentEngine || getNativeTRTCEngine()
        engine?.setMuted(state.muted)
      } else {
        sendNativeMediaCommand('microphone', { enabled: !state.muted && !callKitHeld })
      }
    }
    if (typeof state.held === 'boolean' && state.held !== callKitHeld) applyCallKitHeldState(state.held)
    if (typeof state.speaker === 'boolean') {
      speakerEnabled.value = state.speaker
      if (mediaProvider.value === 'tencent' && isNativeAppRuntime()) {
        const engine = nativeTencentEngine || getNativeTRTCEngine()
        engine?.setSpeaker(state.speaker)
      }
    }
    if (typeof state.hasVideo === 'boolean') callType.value = state.hasVideo ? 'c100' : 'c101'
    if (typeof state.audioActive === 'boolean') syncCallKitMediaSession(state.audioActive)
  }

  async function attachTencentRemoteVideo(client = tencentClient) {
    if (!client || client !== tencentClient || !tencentRemoteVideo || !videoElements.remote) return
    await client.startRemoteVideo({
      ...tencentRemoteVideo,
      view: videoElements.remote,
      option: { fillMode: 'cover' },
    }).catch((error) => console.warn('[Call] TRTC remote video attach failed:', error))
  }

  async function waitForTencentVideoElement(kind, {
    timeout = TENCENT_VIDEO_ELEMENT_WAIT_MS,
    pollInterval = TENCENT_VIDEO_ELEMENT_POLL_MS,
  } = {}) {
    const startedAt = Date.now()
    while (!videoElements[kind] && Date.now() - startedAt < timeout) {
      await wait(pollInterval)
    }
    return videoElements[kind]
  }

  function getTencentLocalVideoOption(extra = {}) {
    const hasVideoTrack = Boolean(extra.videoTrack)
    return {
      profile: '480p',
      fillMode: 'cover',
      qosPreference: TRTC.TYPE.QOS_PREFERENCE_SMOOTH,
      ...(!hasVideoTrack && videoInputDeviceId !== 'default' ? { cameraId: videoInputDeviceId } : {}),
      ...extra,
    }
  }

  async function ensureTencentLocalVideoAttached(client = tencentClient, {
    videoTrack = null,
    requireElement = false,
  } = {}) {
    if (!client || client !== tencentClient || isNativeAppRuntime() || !isVideo.value || !cameraEnabled.value) return false
    const localView = videoElements.local || await waitForTencentVideoElement('local')
    if (!client || client !== tencentClient || !isActive.value || !isVideo.value || !cameraEnabled.value) return false
    if (!localView && requireElement) throw new Error('视频预览容器未就绪')
    if (tencentLocalVideoStarted) {
      if (localView) await client.updateLocalVideo({ view: localView, option: { fillMode: 'cover' } })
      return true
    }
    if (tencentLocalVideoStartPromise) return tencentLocalVideoStartPromise
    const attempt = client.startLocalVideo({
      ...(localView ? { view: localView } : {}),
      option: getTencentLocalVideoOption(videoTrack ? { videoTrack } : {}),
    }).then(async () => {
      if (client !== tencentClient || !isActive.value) return false
      tencentLocalVideoStarted = true
      // The desktop can replace its preview container while publication waits.
      // Rebind the existing track; never open a second camera to attach a view.
      if (videoElements.local && videoElements.local !== localView) {
        await client.updateLocalVideo({ view: videoElements.local, option: { fillMode: 'cover' } })
      }
      return true
    }).finally(() => {
      if (tencentLocalVideoStartPromise === attempt) tencentLocalVideoStartPromise = null
    })
    tencentLocalVideoStartPromise = attempt
    return tencentLocalVideoStartPromise
  }

  async function switchWholeCallToCN2(reasonText, { requestFallback = true, expectedEpoch = 0, reasonCode = '' } = {}) {
    if (!roomName.value || tencentFallbackInFlight || mediaProvider.value !== 'tencent') return false
    const minimumEpoch = Number(expectedEpoch || 0)
    if (!Number.isSafeInteger(minimumEpoch) || minimumEpoch < 0) return false
    if (requestFallback && reasonCode !== TENCENT_REGION_FALLBACK_REASON_CODE) return false
    tencentFallbackInFlight = true
    const session = callSession
    const targetRoomName = roomName.value
    try {
      const response = requestFallback
        ? await fallbackCall(targetRoomName, reasonText, { silent: true, timeout: 12000 })
        : await getCallToken(targetRoomName, { silent: true, timeout: 8000 })
      if (session !== callSession || roomName.value !== targetRoomName || !isActive.value) return
      const data = response.data || {}
      const responseEpoch = parseMediaEpoch(data, 0)
      if (!isApprovedCN2Credentials(data) || responseEpoch <= mediaEpoch.value || responseEpoch < minimumEpoch) {
        throw new Error('容灾媒体路由尚未就绪')
      }
      // A minimized Android Tencent call has no call page in the uni-app
      // stack. CN2 is driven by the call page's RenderJS bridge, so restore
      // the route before sending the new provider's connect command. Keep
      // this state transition explicit: disconnectRoom() tears down Tencent
      // and hides the native mini view, but must not leave isMinimized=true
      // while the CN2 page is being mounted.
      const wasMinimized = isMinimized.value
      if (wasMinimized) {
        hideNativeCallMini()
        isMinimized.value = false
      }
      await disconnectRoom({ cancelReconnect: false, preservePreparedMedia: false, reason: 'switch-to-cn2' })
      if (session !== callSession || roomName.value !== targetRoomName || !isActive.value || mediaProvider.value !== 'tencent') return false
      applyMediaCredentials(data)
      markMediaReconnecting()
      // A provider failover is a fresh media connection. Preserve only an
      // explicit user camera choice, not Tencent's failed startup state.
      if (isVideo.value && !cameraDisabledByUser) cameraEnabled.value = true
      if (wasMinimized) {
        openCallPage()
        await waitForCallPageMount()
        if (session !== callSession || roomName.value !== targetRoomName || !isActive.value || mediaProvider.value !== 'cn2') return false
      }
      await connectRoom({ reconnect: false, session })
      return true
    } finally {
      tencentFallbackInFlight = false
    }
  }

  async function connectRoomWithRetry({ session = callSession, targetRoomName = roomName.value } = {}) {
    const connectKey = `${session}:${targetRoomName}`
    if (mediaConnectPromise && mediaConnectKey === connectKey) return mediaConnectPromise

    const activePromise = runInitialConnectWithRetry({ session, targetRoomName })
    mediaConnectKey = connectKey
    mediaConnectPromise = activePromise
    try {
      return await activePromise
    } finally {
      if (mediaConnectPromise === activePromise) {
        mediaConnectPromise = null
        mediaConnectKey = ''
      }
    }
  }

  async function runInitialConnectWithRetry({ session, targetRoomName }) {
    let lastError = null
    for (let attempt = 0; attempt < INITIAL_CONNECT_RETRY_DELAYS_MS.length; attempt += 1) {
      if (session !== callSession || roomName.value !== targetRoomName || !isActive.value) return
      const delay = INITIAL_CONNECT_RETRY_DELAYS_MS[attempt]
      if (delay) await wait(delay)
      try {
        if (attempt > 0) {
          const response = await getCallToken(targetRoomName, { silent: true, timeout: 8000 })
          if (session !== callSession || roomName.value !== targetRoomName || !isActive.value) return
          const data = response.data || {}
          applyMediaCredentials(data)
        }
        await connectRoom({ reconnect: false, session })
        connectionError.value = ''
        return
      } catch (error) {
        lastError = error
        await disconnectRoom({ cancelReconnect: false, reason: `initial-attempt-${attempt + 1}-failed` })
        console.warn(`[Call] initial connection attempt ${attempt + 1} failed:`, error)
        if (mediaProvider.value === 'tencent' && isPermanentTencentConnectionError(error)) {
          await switchWholeCallToCN2(formatTencentFallbackReason(error), {
            reasonCode: TENCENT_REGION_FALLBACK_REASON_CODE,
          })
          return
        }
      }
    }
    // Exhausting local retries is still a transient/client-side failure. Do
    // not mutate the shared call's media provider here: CN2 is entered only
    // by an explicit permanent Tencent error or a server/peer media-switch
    // signal. The caller keeps the call recoverable through Retry.
    throw lastError || new Error('无法连接通话服务')
  }

  function isPermanentTencentConnectionError(error) {
    const codes = collectTencentErrorValues(error, ['code', 'errCode', 'errorCode', 'extraCode'])
      .map((value) => Number(value))
    const message = collectTencentErrorValues(error, ['message', 'errMsg', 'reason', 'originMessage'])
      .join(' ')
    // -3301 only means that enterRoom failed. Tencent explicitly requires the
    // accompanying onError details to determine the cause, so it must not be
    // treated as a permanent regional failure on its own.
    return codes.includes(-100038)
      || /services are not available in your region|service(?:s)? (?:is|are) unavailable in (?:the )?(?:current|your) region/i.test(message)
  }

  function formatTencentFallbackReason(error) {
    const code = collectTencentErrorValues(error, ['code', 'errCode', 'errorCode', 'extraCode'])
      .map((value) => Number(value))
      .find((value) => value === -100038)
      || Number(error?.code ?? error?.errCode ?? 0)
    const message = collectTencentErrorValues(error, ['message', 'errMsg', 'reason', 'originMessage'])
      .find((value) => String(value).trim())
      || 'Tencent RTC unavailable'
    return `Tencent RTC permanent failure${code ? ` (${code})` : ''}: ${message}`
  }

  function createTencentError(data = {}, fallbackMessage = 'Tencent RTC unavailable') {
    const error = new Error(data.message || data.errMsg || data.reason || fallbackMessage)
    error.code = Number(data.code ?? data.errCode ?? data.errorCode ?? 0)
    if (data.extraCode != null) error.extraCode = Number(data.extraCode)
    return error
  }

  function collectTencentErrorValues(error, keys, depth = 0) {
    if (!error || depth > 3) return []
    const values = keys
      .map((key) => error?.[key])
      .filter((value) => value !== undefined && value !== null && value !== '')
    return values.concat(collectTencentErrorValues(error.cause, keys, depth + 1))
  }

  function handlePermanentTencentRuntimeError(error) {
    connectionError.value = describeConnectionError(error)
    if (!isPermanentTencentConnectionError(error) || mediaProvider.value !== 'tencent') return false
    connectionError.value = '腾讯 RTC 主线路不可用，正在切换备用线路…'
    markMediaReconnecting()
    void switchWholeCallToCN2(formatTencentFallbackReason(error), {
      reasonCode: TENCENT_REGION_FALLBACK_REASON_CODE,
    }).catch((fallbackError) => {
      if (!isActive.value || mediaProvider.value !== 'tencent') return
      connectionError.value = describeConnectionError(fallbackError)
      status.value = 'connection_failed'
      networkStatus.value = 'failed'
    })
    return true
  }

  function describeConnectionError(error) {
    if (microphoneError.value) return microphoneError.value
    return accessErrorMessage(error) || callMediaErrorMessage(error, { stage: 'connect', device: isVideo.value ? 'both' : 'microphone' })
  }

  function describeLocalMediaError(error, videoEnabled) {
    return callMediaErrorMessage(error, { stage: 'capture', device: videoEnabled ? 'both' : 'microphone' })
  }

  async function enableLocalMedia(targetRoom, microphoneEnabled, videoEnabled) {
    if (microphoneEnabled && videoEnabled && isH5Runtime() && canUseBrowserMediaCapture()) {
      let stream = null
      try {
        stream = takePreparedLocalMediaStream() || await navigator.mediaDevices.getUserMedia(buildLocalMediaConstraints())
        // Establish audio first; its acknowledgement is consistently fast and
        // avoids starting a second SDP negotiation while video is still pending.
        const orderedTracks = [...stream.getAudioTracks(), ...stream.getVideoTracks()]
        const publicationPromises = []
        for (let index = 0; index < orderedTracks.length; index += 1) {
          const mediaTrack = orderedTracks[index]
          const publicationPromise = targetRoom.localParticipant.publishTrack(mediaTrack, {
            source: mediaTrack.kind === 'video' ? Track.Source.Camera : Track.Source.Microphone,
            ...(mediaTrack.kind === 'video' ? { simulcast: false, videoCodec: 'vp8' } : {}),
          })
          publicationPromises.push(publicationPromise)
          if (index < orderedTracks.length - 1) {
            // Normal publications remain sequential so their SDP negotiations
            // cannot race. A lost acknowledgement may not starve the next track.
            await Promise.race([publicationPromise.catch(() => {}), wait(2500)])
          }
        }
        await withTimeout(Promise.all(publicationPromises), 10000, '音视频发布确认超时')
        updateCameraFacingMode(targetRoom)
        return { videoEnabled: true }
      } catch (error) {
        const activeVideoTrack = stream?.getVideoTracks().find((track) => track.readyState === 'live')
        const publishedVideo = activeVideoTrack && [...targetRoom.localParticipant.videoTrackPublications.values()]
          .some((publication) => publication.track?.mediaStreamTrack === activeVideoTrack)
        if (error?.code === 'PROMISE_TIMEOUT' && activeVideoTrack) {
          // The SFU can accept a track before the client receives its publication
          // acknowledgement. Keep that live sender instead of falsely degrading.
          console.warn('[Call] publication acknowledgement delayed; preserving live video:', error)
          updateCameraFacingMode(targetRoom)
          return { videoEnabled: true }
        }
        stream?.getTracks().forEach((mediaTrack) => mediaTrack.stop())
        // If only the camera is unavailable, a microphone-only retry keeps the
        // shared call usable. A real microphone failure still rejects here.
        await targetRoom.localParticipant.setMicrophoneEnabled(true, ...(audioInputDeviceId !== 'default' ? [{ deviceId: audioInputDeviceId }] : []))
        microphoneError.value = describeLocalMediaError(error, true)
        console.warn('[Call] combined media unavailable; continuing with audio:', error)
        return { videoEnabled: false }
      }
    }

    if (microphoneEnabled) await targetRoom.localParticipant.setMicrophoneEnabled(true, ...(audioInputDeviceId !== 'default' ? [{ deviceId: audioInputDeviceId }] : []))
    let cameraStarted = false
    if (videoEnabled) {
      try {
        await targetRoom.localParticipant.setCameraEnabled(true, {
          resolution: VideoPresets.h540.resolution,
          frameRate: 24,
          ...(videoInputDeviceId !== 'default' ? { deviceId: videoInputDeviceId } : {}),
        })
        cameraStarted = true
        updateCameraFacingMode(targetRoom)
      } catch (error) {
        // Camera availability must not tear down an already established audio
        // path. Keep the call alive and expose the degraded state to the user.
        cameraEnabled.value = false
        microphoneError.value = describeLocalMediaError(error, true)
        console.warn('[Call] camera unavailable; continuing with audio:', error)
      }
    }
    return { videoEnabled: cameraStarted }
  }

  async function prepareH5LocalMedia(videoEnabled) {
    if (!videoEnabled || !isH5Runtime() || !canUseBrowserMediaCapture()) return
    releasePreparedLocalMedia()
    const generation = preparedMediaGeneration
    const session = callSession
    try {
      const stream = await navigator.mediaDevices.getUserMedia(buildLocalMediaConstraints())
      if (generation !== preparedMediaGeneration || session !== callSession || !isActive.value) {
        stream.getTracks().forEach((track) => track.stop())
        return
      }
      preparedLocalMediaStream = stream
      cameraEnabled.value = true
    } catch (error) {
      if (generation !== preparedMediaGeneration || session !== callSession || !isActive.value) return
      const message = describeLocalMediaError(error, true)
      microphoneError.value = message
      throw new Error(message, { cause: error })
    }
  }

  function buildLocalMediaConstraints() {
    const resolution = VideoPresets.h540.resolution
    const video = {
      width: { ideal: resolution.width },
      height: { ideal: resolution.height },
      frameRate: { ideal: 24 },
    }
    if (videoInputDeviceId !== 'default') video.deviceId = { ideal: videoInputDeviceId }
    return {
      audio: { autoGainControl: true, echoCancellation: true, noiseSuppression: true, ...(audioInputDeviceId !== 'default' ? { deviceId: { ideal: audioInputDeviceId } } : {}) },
      video,
    }
  }

  function isH5Runtime() {
    try {
      const platform = uni.getSystemInfoSync?.().uniPlatform
      if (platform) return platform === 'web'
    } catch {}
    return typeof window !== 'undefined' && typeof document !== 'undefined'
  }

  function canUseBrowserMediaCapture() {
    return typeof navigator !== 'undefined' && typeof navigator.mediaDevices?.getUserMedia === 'function'
  }

  function takePreparedLocalMediaStream() {
    const stream = preparedLocalMediaStream
    preparedLocalMediaStream = null
    if (!stream) return null
    if (stream.getTracks().some((track) => track.readyState !== 'live')) {
      stream.getTracks().forEach((track) => track.stop())
      return null
    }
    return stream
  }

  function releasePreparedLocalMedia() {
    preparedMediaGeneration += 1
    if (!preparedLocalMediaStream) return
    preparedLocalMediaStream.getTracks().forEach((track) => track.stop())
    preparedLocalMediaStream = null
  }

  function releaseTencentLocalMedia() {
    const stream = tencentLocalMediaStream
    tencentLocalMediaStream = null
    stream?.getTracks?.().forEach((track) => track.stop())
  }

  async function toggleMute() {
    // #ifndef H5
    const nextMuted = !muted.value
    if (mediaProvider.value === 'tencent' && isNativeAppRuntime()) nativeTencentEngine?.setMuted(nextMuted)
    else sendNativeMediaCommand('microphone', { enabled: !nextMuted })
    muted.value = nextMuted
    if (callUUID.value && isCallKitCall(roomName.value, callUUID.value)) setCallKitMuted(callUUID.value, nextMuted)
    return
    // #endif
    // #ifdef H5
    if (!room.value) return
    const enabled = muted.value
    if (mediaProvider.value === 'tencent') {
      if (isNativeAppRuntime()) {
        const nextMuted = !muted.value
        nativeTencentEngine?.setMuted(nextMuted)
        muted.value = nextMuted
        return
      }
      await tencentClient?.updateLocalAudio({ mute: !enabled })
      muted.value = !enabled
      return
    }
    await room.value.localParticipant.setMicrophoneEnabled(enabled)
    muted.value = !enabled
    // #endif
  }

  async function toggleSpeaker() {
    // #ifndef H5
    const enabled = !speakerEnabled.value
    if (callUUID.value && isCallKitCall(roomName.value, callUUID.value)) {
      // Keep TRTC's desired route aligned immediately. Its active CallKit
      // session deliberately leaves the actual AVAudioSession switch to iOS.
      if (mediaProvider.value === 'tencent' && isNativeAppRuntime()) {
        const engine = nativeTencentEngine || getNativeTRTCEngine()
        engine?.setSpeaker(enabled)
      }
      setCallKitAudioRoute(callUUID.value, enabled ? 'speaker' : 'receiver')
      speakerEnabled.value = enabled
      return
    }
    setNativeSpeakerEnabled(enabled)
    if (mediaProvider.value === 'tencent' && isNativeAppRuntime()) nativeTencentEngine?.setSpeaker(enabled)
    else sendNativeMediaCommand('speaker', { enabled })
    speakerEnabled.value = enabled
    uni.showToast({ title: enabled ? '已切换到扬声器' : '已切换到听筒', icon: 'none' })
    return
    // #endif
    // #ifdef H5
    if (!room.value) return
    if (mediaProvider.value === 'tencent' && isNativeAppRuntime()) {
      const enabled = !speakerEnabled.value
      nativeTencentEngine?.setSpeaker(enabled)
      speakerEnabled.value = enabled
      return
    }
    const playbackReady = await unlockAudioPlayback()
    if (mediaProvider.value === 'tencent') {
      try {
        const outputs = await TRTC.getSpeakerList()
        const target = outputs.find((device) => device.deviceId !== audioOutputDeviceId)
        if (!target) throw new Error('no alternate speaker')
        await TRTC.setCurrentSpeaker(target.deviceId)
        audioOutputDeviceId = target.deviceId
        speakerEnabled.value = !speakerEnabled.value
      } catch (error) {
        uni.showToast({ title: playbackReady ? '当前浏览器不支持切换听筒' : '请点击页面提示恢复声音', icon: 'none' })
      }
      return
    }
    if (!supportsAudioOutputSelection() || typeof navigator === 'undefined' || !navigator.mediaDevices?.enumerateDevices) {
      uni.showToast({
        title: playbackReady ? '声音已恢复；当前浏览器不支持切换听筒' : '请点击页面提示恢复声音',
        icon: 'none',
      })
      return
    }

    try {
      const outputs = (await navigator.mediaDevices.enumerateDevices())
        .filter((device) => device.kind === 'audiooutput' && device.deviceId)
      if (outputs.length < 2) {
        uni.showToast({ title: '没有可切换的音频输出设备', icon: 'none' })
        return
      }

      const currentID = room.value.getActiveDevice('audiooutput') || audioOutputDeviceId || 'default'
      const targetSpeaker = !speakerEnabled.value
      const preferredPattern = targetSpeaker
        ? /(speaker|loudspeaker|扬声器|免提)/i
        : /(earpiece|receiver|听筒|手机)/i
      const target = outputs.find((device) => device.deviceId !== currentID && preferredPattern.test(device.label || ''))
        || outputs.find((device) => device.deviceId !== currentID)
      if (!target) {
        uni.showToast({ title: '没有可切换的音频输出设备', icon: 'none' })
        return
      }

      const switched = await room.value.switchActiveDevice('audiooutput', target.deviceId)
      if (!switched) throw new Error('audio output switch returned false')
      audioOutputDeviceId = target.deviceId
      speakerEnabled.value = targetSpeaker
      uni.showToast({ title: targetSpeaker ? '已切换到扬声器' : '已切换到听筒', icon: 'none' })
    } catch (error) {
      console.warn('[Call] switch audio output failed:', error)
      uni.showToast({ title: '音频输出切换失败', icon: 'none' })
    }
    // #endif
  }

  async function toggleCamera() {
    // #ifndef H5
    if (!isVideo.value) return
    const enabled = !cameraEnabled.value
    cameraDisabledByUser = !enabled
    if (mediaProvider.value === 'tencent' && isNativeAppRuntime()) nativeTencentEngine?.setCameraEnabled(enabled)
    else sendNativeMediaCommand('camera', { enabled })
    cameraEnabled.value = enabled
    if (callUUID.value && isCallKitCall(roomName.value, callUUID.value)) setCallKitCameraEnabled(callUUID.value, enabled)
    return
    // #endif
    // #ifdef H5
    if (!room.value || !isVideo.value) return
    const enabled = !cameraEnabled.value
    cameraDisabledByUser = !enabled
    if (mediaProvider.value === 'tencent') {
      if (isNativeAppRuntime()) {
        nativeTencentEngine?.setCameraEnabled(enabled)
        cameraEnabled.value = enabled
        return
      }
      if (enabled) {
        cameraEnabled.value = true
        await ensureTencentLocalVideoAttached(tencentClient, { requireElement: true })
      } else {
        await tencentClient?.stopLocalVideo()
        // Supplying a custom track makes the application its owner. Disabling
        // the camera must stop capture, not only stop publishing to the room.
        tencentLocalMediaStream?.getVideoTracks?.().forEach((track) => track.stop())
        tencentLocalVideoStarted = false
      }
      cameraEnabled.value = enabled
      return
    }
    await room.value.localParticipant.setCameraEnabled(enabled)
    cameraEnabled.value = enabled
    if (enabled) await restoreVideoInputDevice(room.value)
    attachExistingTracks()
    if (enabled) applyVideoPublishingQuality(videoQuality.value)
    // #endif
  }

  async function switchCamera() {
    // #ifndef H5
    if (!isVideo.value) return
    if (mediaProvider.value === 'tencent' && isNativeAppRuntime()) {
      try {
        const front = nativeTencentEngine?.switchCamera()
        cameraFacingMode.value = front === false ? 'environment' : 'user'
      } catch (error) {
        console.warn('[Call] native camera switch failed:', error)
        uni.showToast({ title: '摄像头切换失败', icon: 'none' })
      }
    } else {
      sendNativeMediaCommand('switch-camera')
    }
    return
    // #endif
    // #ifdef H5
    if (!room.value || !navigator?.mediaDevices?.enumerateDevices) return
    try {
      const devices = (await navigator.mediaDevices.enumerateDevices()).filter((device) => device.kind === 'videoinput')
      if (devices.length < 2) {
        uni.showToast({ title: '没有可切换的摄像头', icon: 'none' })
        return
      }
      const active = getActiveVideoInputDeviceID(room.value)
      const index = devices.findIndex((device) => device.deviceId === active)
      const next = devices[(index + 1) % devices.length]
      if (mediaProvider.value === 'tencent') {
        await tencentClient?.updateLocalVideo({ option: { cameraId: next.deviceId } })
        videoInputDeviceId = next.deviceId
        updateTencentCameraFacingMode(next)
        return
      }
      const switched = await room.value.switchActiveDevice('videoinput', next.deviceId)
      if (!switched) throw new Error('video input switch returned false')
      videoInputDeviceId = next.deviceId
      updateCameraFacingMode(room.value, next)
    } catch (error) {
      console.warn('[Call] switch video input failed:', error)
      uni.showToast({ title: '摄像头切换失败', icon: 'none' })
    }
    // #endif
  }

  let desktopDevices = null
  const desktopDeviceController = () => desktopDevices || (desktopDevices = createDesktopCallDevices({
    context: () => ({ native: !isH5Runtime() || isNativeAppRuntime(), connected: status.value === 'connected' && isIMSessionReady(), visible: typeof document !== 'undefined' && !document.hidden,
      owner: getIMUserID(), sdkOwner: getLoginUserIDSync(), session: getAuthSessionID(), call: `${callSession}:${roomName.value}:${mediaEpoch.value}`,
      provider: mediaProvider.value, client: mediaProvider.value === 'tencent' ? tencentClient : room.value, video: isVideo.value, cameraEnabled: cameraEnabled.value, muted: muted.value }),
    mediaDevices: () => typeof navigator !== 'undefined' ? navigator.mediaDevices : null,
    tencent: () => TRTC,
    outputSupported: () => typeof HTMLMediaElement !== 'undefined' && typeof HTMLMediaElement.prototype.setSinkId === 'function' && supportsAudioOutputSelection(),
    commit: (kind, id, device) => {
      if (kind === 'audioinput') audioInputDeviceId = id
      else if (kind === 'audiooutput') audioOutputDeviceId = id
      else { videoInputDeviceId = id; if (mediaProvider.value === 'tencent') updateTencentCameraFacingMode(device); else updateCameraFacingMode(room.value, device) }
    },
  }))
  const desktopDeviceCapabilities = () => desktopDeviceController().capabilities()
  const listDesktopDevices = current => desktopDeviceController().list(current)
  const selectDesktopDevice = (kind, id, current) => desktopDeviceController().select(kind, id, current)
  const desktopSelectedDevices = () => ({ audioinput: audioInputDeviceId, videoinput: videoInputDeviceId, audiooutput: audioOutputDeviceId })

  function refreshNativeVideoLayer() {
    if (mediaProvider.value === 'tencent' && isNativeAppRuntime() && isVideo.value) {
      sendNativeMediaCommand('sync-page-stack')
      if (room.value) {
        // Android keeps the minimized bit inside the UTS session even while
        // the call page is removed. Re-apply both states when the page mounts;
        // otherwise a restored page can remount an INVISIBLE native surface.
        setNativeTRTCVideoMinimized(Boolean(isMinimized.value))
        if (!isMinimized.value) mountNativeTRTCVideo()
      }
    }
  }

  function parseMediaEpoch(data = {}, fallback = 1) {
    if (data.mediaEpoch === undefined || data.mediaEpoch === null || data.mediaEpoch === '') return fallback
    const epoch = Number(data.mediaEpoch)
    if (!Number.isSafeInteger(epoch) || epoch < 1) throw new Error('Invalid media route epoch')
    return epoch
  }

  function restoreNativeVideoLayer() {
    if (!isNativeTencent.value || !isVideo.value || !room.value) return
    nativeVideoSurfaceReady.value = false
    sendNativeMediaCommand('sync-page-stack')
    setNativeTRTCVideoMinimized(false)
    mountNativeTRTCVideo()
  }

  function minimizeCall() {
    if (!isNativeAppRuntime() || !isNativeTencent.value || !isActive.value || status.value === 'ringing') return false
    if (minimizeNavigationPending) return true
    const minimizingSession = callSession
    const useNativeVideoMini = isVideo.value && Boolean(room.value)
    console.info('[Call] minimize requested:', { video: isVideo.value, nativeVideoMini: useNativeVideoMini })
    isMinimized.value = true
    if (useNativeVideoMini) setNativeTRTCVideoMinimized(true)
    minimizeNavigationPending = true
    // Finish removing the call route before exposing the global bubble. This
    // serializes restore taps with navigateBack; a tap cannot reopen a page
    // that the pending close navigation will immediately remove again.
    closeCallPage((closed) => {
      minimizeNavigationPending = false
      if (minimizingSession !== callSession) return
      let currentRoute = ''
      try {
        const pages = getCurrentPages()
        currentRoute = pages[pages.length - 1]?.route || ''
      } catch (error) {
        console.warn('[Call] unable to inspect minimized call route:', error)
      }
      console.info('[Call] minimize navigation settled:', { closed, currentRoute })
      if (closed && restoreAfterMinimizeNavigation && isActive.value) {
        restoreAfterMinimizeNavigation = false
        hideNativeCallMini()
        isMinimized.value = false
        if (useNativeVideoMini) setNativeTRTCVideoMinimized(false)
        openCallPage()
        return
      }
      restoreAfterMinimizeNavigation = false
      if (!closed || !isMinimized.value || !isActive.value || currentRoute === 'pages/call/index') {
        if (useNativeVideoMini) setNativeTRTCVideoMinimized(false)
        if (!isActive.value) hideNativeCallMini()
        isMinimized.value = false
        return
      }
      if (useNativeVideoMini) return
      const shown = showNativeCallMini({
        name: peer.value.nickname || peer.value.userID,
        video: isVideo.value,
        status: statusText.value,
        onRestore: () => {
          if (restoreCall()) openCallPage()
        },
        onHangup: () => { void hangup() },
      })
      if (!shown) {
        isMinimized.value = false
        if (useNativeVideoMini) setNativeTRTCVideoMinimized(false)
        openCallPage()
      }
    }, { preferConversationTab: isNativeAppRuntime() })
    return true
  }

  function requestRestoreCall() {
    if (!isMinimized.value) return false
    if (minimizeNavigationPending) {
      restoreAfterMinimizeNavigation = true
      console.info('[Call] restore queued until minimize navigation settles')
      return true
    }
    if (!restoreCall()) return false
    openCallPage()
    return true
  }

  function restoreCall() {
    if (!isMinimized.value || minimizeNavigationPending) return false
    hideNativeCallMini()
    isMinimized.value = false
    return true
  }

  function setVideoLayoutPrimary(localPrimary) {
    if (mediaProvider.value === 'tencent' && isNativeAppRuntime()) {
      setNativeTRTCVideoPrimary(localPrimary)
    }
  }

  async function restoreVideoInputDevice(targetRoom) {
    if (!targetRoom || videoInputDeviceId === 'default') {
      const active = getActiveVideoInputDeviceID(targetRoom)
      if (active) videoInputDeviceId = active
      updateCameraFacingMode(targetRoom)
      return
    }
    try {
      const switched = await targetRoom.switchActiveDevice('videoinput', videoInputDeviceId)
      if (!switched) throw new Error('video input restore returned false')
      updateCameraFacingMode(targetRoom)
    } catch (error) {
      videoInputDeviceId = 'default'
      console.warn('[Call] restore video input after camera restart failed:', error)
    }
  }

  function getActiveVideoInputDeviceID(targetRoom) {
    const active = targetRoom?.getActiveDevice('videoinput')
    if (active) return active
    let deviceID = ''
    targetRoom?.localParticipant?.videoTrackPublications?.forEach((publication) => {
      if (deviceID || publication.track?.kind !== Track.Kind.Video) return
      deviceID = publication.track.mediaStreamTrack?.getSettings?.().deviceId || ''
    })
    return deviceID
  }

  function updateCameraFacingMode(targetRoom, selectedDevice = null) {
    let facingMode = ''
    targetRoom?.localParticipant?.videoTrackPublications?.forEach((publication) => {
      if (facingMode || publication.track?.kind !== Track.Kind.Video) return
      facingMode = publication.track.mediaStreamTrack?.getSettings?.().facingMode || ''
    })
    if (facingMode === 'environment' || facingMode === 'user') {
      cameraFacingMode.value = facingMode
      return
    }
    const label = selectedDevice?.label || ''
    cameraFacingMode.value = /(back|rear|environment|后置|背面)/i.test(label) ? 'environment' : 'user'
  }

  function updateTencentCameraFacingMode(selectedDevice = null) {
    const facingMode = tencentClient?.getVideoTrack?.()?.getSettings?.().facingMode || ''
    if (facingMode === 'environment' || facingMode === 'user') {
      cameraFacingMode.value = facingMode
      return
    }
    cameraFacingMode.value = /(back|rear|environment|后置|背面)/i.test(selectedDevice?.label || '') ? 'environment' : 'user'
  }

  async function switchToAudio() {
    if (!isVideo.value) return
    const previousCameraEnabled = cameraEnabled.value
    const previousCameraDisabledByUser = cameraDisabledByUser
    try {
      // #ifndef H5
      if (mediaProvider.value === 'tencent' && isNativeAppRuntime()) nativeTencentEngine?.setCameraEnabled(false)
      else sendNativeMediaCommand('camera', { enabled: false })
      // #endif
      // #ifdef H5
      if (mediaProvider.value === 'tencent') {
        await tencentClient?.stopLocalVideo()
        tencentLocalMediaStream?.getVideoTracks?.().forEach((track) => track.stop())
        tencentLocalVideoStarted = false
      }
      else if (room.value) await room.value.localParticipant.setCameraEnabled(false)
      // #endif
      cameraEnabled.value = false
      cameraDisabledByUser = true
      callType.value = 'c101'
      if (callUUID.value && isCallKitCall(roomName.value, callUUID.value)) updateCallKitVideo(callUUID.value, false)
      if (roomName.value) {
        await sendCallSignal({ action: 'update', roomName: roomName.value, callType: 'c101' })
      }
    } catch (error) {
      callType.value = 'c100'
      if (callUUID.value && isCallKitCall(roomName.value, callUUID.value)) updateCallKitVideo(callUUID.value, true)
      cameraEnabled.value = previousCameraEnabled
      cameraDisabledByUser = previousCameraDisabledByUser
      // #ifndef H5
      if (previousCameraEnabled) {
        if (mediaProvider.value === 'tencent' && isNativeAppRuntime()) nativeTencentEngine?.setCameraEnabled(true)
        else sendNativeMediaCommand('camera', { enabled: true })
      }
      // #endif
      // #ifdef H5
      if (mediaProvider.value === 'tencent' && previousCameraEnabled) {
        try {
          cameraEnabled.value = true
          await ensureTencentLocalVideoAttached(tencentClient, { requireElement: true })
        } catch (restoreError) {
          cameraEnabled.value = false
          console.warn('[Call] restore Tencent camera after audio switch failure failed:', restoreError)
        }
      } else if (room.value && previousCameraEnabled) {
        try {
          await room.value.localParticipant.setCameraEnabled(true)
        } catch (restoreError) {
          cameraEnabled.value = false
          console.warn('[Call] restore camera after audio switch failure failed:', restoreError)
        }
      }
      // #endif
      console.warn('[Call] sync audio switch failed, local state restored:', error)
    }
  }

  function bindVideoElements(localVideo, remoteVideo) {
    if (isNativeAppRuntime()) return
    const isHTMLElement = (element) => typeof HTMLElement !== 'undefined' && element instanceof HTMLElement
    videoElements = {
      local: isHTMLElement(localVideo) ? localVideo : null,
      remote: isHTMLElement(remoteVideo) ? remoteVideo : null,
    }
    if (mediaProvider.value === 'tencent') {
      // The connection pipeline owns initial capture and its prepared track.
      // A view arriving before enterRoom/startLocalAudio must only register its
      // element; starting here would race that pipeline and reopen the camera.
      if (tencentClient && localVideo && cameraEnabled.value && tencentLocalVideoStarted) {
        ensureTencentLocalVideoAttached(tencentClient).catch((error) => {
          console.warn('[Call] TRTC local video attach failed:', error)
        })
      }
      void attachTencentRemoteVideo()
      return
    }
    attachExistingTracks()
    if (pendingRemoteVideoTrack) attachRemoteVideoWhenReady(pendingRemoteVideoTrack)
  }

  function attachExistingTracks() {
    if (mediaProvider.value === 'tencent') {
      void attachTencentRemoteVideo()
      return
    }
    if (!room.value) return
    room.value.localParticipant.videoTrackPublications.forEach((publication) => {
      if (publication.track) attachLocalTrack(publication.track)
    })
    room.value.remoteParticipants.forEach((participant) => {
      participant.trackPublications.forEach((publication) => {
        if (!publication.track) {
          subscribeRemotePublication(publication)
          return
        }
        if (publication.track.kind === Track.Kind.Video) {
          pendingRemoteVideoTrack = publication.track
          attachRemoteVideoWhenReady(publication.track)
        } else {
          attachRemoteTrack(publication.track)
        }
      })
    })
  }

  function subscribeExistingRemoteTracks(targetRoom = room.value) {
    targetRoom?.remoteParticipants?.forEach((participant) => subscribeParticipantTracks(participant))
  }

  function subscribeParticipantTracks(participant) {
    participant?.trackPublications?.forEach((publication) => subscribeRemotePublication(publication))
  }

  function subscribeRemotePublication(publication) {
    if (!publication || publication.isSubscribed) return
    try {
      publication.setSubscribed(true)
      // TrackSubscriptionFailed is not guaranteed for every lost signalling
      // acknowledgement, so keep a short watchdog until the track materializes.
      if (!publication.track) scheduleRemoteSubscriptionRetry(publication)
    } catch (error) {
      console.warn('[Call] remote track subscription request failed:', publication.trackSid, error)
      scheduleRemoteSubscriptionRetry(publication)
    }
  }

  function scheduleRemoteSubscriptionRetry(publication) {
    const trackSid = publication?.trackSid
    if (!trackSid || remoteSubscriptionRetryTimers.has(trackSid)) return
    const attempt = remoteSubscriptionAttempts.get(trackSid) || 0
    if (attempt >= REMOTE_SUBSCRIPTION_RETRY_DELAYS_MS.length) return
    remoteSubscriptionAttempts.set(trackSid, attempt + 1)
    remoteSubscriptionRetryTimers.set(trackSid, setTimeout(() => {
      remoteSubscriptionRetryTimers.delete(trackSid)
      if (!room.value || publication.track || publication.isSubscribed) {
        clearRemoteSubscriptionRetry(trackSid)
        return
      }
      try {
        publication.setSubscribed(false)
        publication.setSubscribed(true)
      } catch (error) {
        console.warn('[Call] remote track subscription retry failed:', trackSid, error)
      }
      if (!publication.track) scheduleRemoteSubscriptionRetry(publication)
    }, REMOTE_SUBSCRIPTION_RETRY_DELAYS_MS[attempt]))
  }

  function clearRemoteSubscriptionRetry(trackSid) {
    if (!trackSid) return
    const timer = remoteSubscriptionRetryTimers.get(trackSid)
    if (timer) clearTimeout(timer)
    remoteSubscriptionRetryTimers.delete(trackSid)
    remoteSubscriptionAttempts.delete(trackSid)
  }

  function clearRemoteSubscriptionRetries() {
    remoteSubscriptionRetryTimers.forEach((timer) => clearTimeout(timer))
    remoteSubscriptionRetryTimers.clear()
    remoteSubscriptionAttempts.clear()
  }

  function attachLocalTrack(track) {
    if (track.kind === Track.Kind.Video && videoElements.local) track.attach(ensureLiveKitVideo(videoElements.local, 'local'))
  }

  function describeAudioPlaybackError(error) {
    return callMediaErrorMessage(error, { stage: 'playback', device: 'speaker' })
  }

  async function playRemoteAudioElement(element) {
    if (!element || typeof element.play !== 'function') return true
    try {
      await element.play()
      audioPlaybackBlocked.value = room.value?.canPlaybackAudio === false
      if (!audioPlaybackBlocked.value) audioPlaybackError.value = ''
      return true
    } catch (error) {
      audioPlaybackBlocked.value = true
      audioPlaybackError.value = describeAudioPlaybackError(error)
      return false
    }
  }

  async function unlockAudioPlayback() {
    // #ifndef H5
    sendNativeMediaCommand('unlock-audio')
    audioPlaybackBlocked.value = false
    audioPlaybackError.value = ''
    return true
    // #endif
    // #ifdef H5
    audioPlaybackError.value = ''
    if (mediaProvider.value === 'tencent') {
      if (isNativeAppRuntime()) {
        audioPlaybackBlocked.value = false
        return true
      }
      const track = tencentRemoteAudioUserID
        ? tencentClient?.getAudioTrack?.({ userId: tencentRemoteAudioUserID })
        : null
      if (track && typeof document !== 'undefined') {
        let element = remoteAudioElements[0]
        if (!element) {
          element = document.createElement('audio')
          element.autoplay = true
          element.playsInline = true
          element.style.display = 'none'
          element.srcObject = new MediaStream([track])
          document.body.appendChild(element)
          remoteAudioElements.push(element)
        }
        const ready = await playRemoteAudioElement(element)
        audioPlaybackBlocked.value = !ready
        return ready
      }
      audioPlaybackBlocked.value = false
      return true
    }
    let roomReady = true
    try {
      if (typeof room.value?.startAudio === 'function') await room.value.startAudio()
    } catch (error) {
      roomReady = false
      audioPlaybackError.value = describeAudioPlaybackError(error)
    }
    const results = await Promise.all(remoteAudioElements.map((element) => playRemoteAudioElement(element)))
    audioPlaybackBlocked.value = !roomReady || !results.every(Boolean) || room.value?.canPlaybackAudio === false
    if (audioPlaybackBlocked.value && !audioPlaybackError.value) {
      audioPlaybackError.value = '点击此处允许浏览器播放通话声音'
    }
    return !audioPlaybackBlocked.value
    // #endif
  }

  function syncAudioPlaybackStatus() {
    audioPlaybackBlocked.value = room.value?.canPlaybackAudio === false
    if (!audioPlaybackBlocked.value) audioPlaybackError.value = ''
  }

  function attachRemoteTrack(track) {
    if (track.kind === Track.Kind.Video) {
      pendingRemoteVideoTrack = track
      attachRemoteVideoWhenReady(track)
      return
    }
    if (track.kind === Track.Kind.Audio && typeof document !== 'undefined') {
      if (remoteAudioTrackElements.has(track)) return
      const element = track.attach()
      if (!element) return
      element.autoplay = true
      element.playsInline = true
      element.muted = false
      element.setAttribute?.('data-livekit-remote-audio', String(track.sid || 'remote'))
      element.style.display = 'none'
      document.body.appendChild(element)
      remoteAudioElements.push(element)
      remoteAudioTrackElements.set(track, element)
      hasRemoteAudio.value = true
      void playRemoteAudioElement(element)
    }
  }

  function attachRemoteVideoWhenReady(track, attempt = 0) {
    if (!track || track !== pendingRemoteVideoTrack) return
    clearRemoteVideoAttachTimer()
    const element = ensureLiveKitVideo(videoElements.remote, 'remote')
    if (element) {
      try {
        element.autoplay = true
        element.playsInline = true
        track.attach(element)
        const playResult = element.play?.()
        if (playResult?.catch) {
          playResult.catch((error) => {
            console.warn('[Call] remote video playback is waiting for interaction:', error)
          })
        }
        return
      } catch (error) {
        console.warn('[Call] remote video attach failed; retrying:', error)
      }
    }
    if (attempt >= REMOTE_VIDEO_ATTACH_DELAYS_MS.length - 1) return
    const nextAttempt = attempt + 1
    remoteVideoAttachTimer = setTimeout(() => {
      remoteVideoAttachTimer = null
      attachRemoteVideoWhenReady(track, nextAttempt)
    }, REMOTE_VIDEO_ATTACH_DELAYS_MS[nextAttempt])
  }

  function clearRemoteVideoAttachTimer() {
    if (remoteVideoAttachTimer) clearTimeout(remoteVideoAttachTimer)
    remoteVideoAttachTimer = null
  }

  function ensureLiveKitVideo(container, role) {
    if (!container) return null
    if (container instanceof HTMLVideoElement) return container
    let video = container.querySelector(`video[data-call-video="${role}"]`)
    if (!video) {
      video = document.createElement('video')
      video.dataset.callVideo = role
      video.autoplay = true
      video.playsInline = true
      video.muted = role === 'local'
      container.appendChild(video)
    }
    return video
  }

  function detachRemoteTrack(track) {
    if (!track || typeof track.detach !== 'function') return
    const detached = track.detach() || []
    detached.forEach((element) => {
      const index = remoteAudioElements.indexOf(element)
      if (index >= 0) remoteAudioElements.splice(index, 1)
      try { element.remove?.() } catch (error) { console.warn('[Call] detached media cleanup failed:', error) }
    })
    remoteAudioTrackElements.delete(track)
    hasRemoteAudio.value = remoteAudioElements.length > 0
  }

  function handleLocalConnectionQuality(quality, targetRoom, session) {
    clearQualityRestoreTimer()
    if (quality === ConnectionQuality.Poor || quality === ConnectionQuality.Lost) {
      applyVideoPublishingQuality('low', targetRoom)
      schedulePoorNetworkNotice(targetRoom, session)
      return
    }
    clearPoorNetworkNoticeTimer()
    if (quality === ConnectionQuality.Good) {
      networkStatus.value = 'connected'
      applyVideoPublishingQuality('medium', targetRoom)
      return
    }
    if (quality !== ConnectionQuality.Excellent) return
    networkStatus.value = 'connected'
    if (videoQuality.value === 'high') return
    qualityRestoreTimer = setTimeout(() => {
      qualityRestoreTimer = null
      if (room.value !== targetRoom || session !== callSession || !isVideo.value) return
      applyVideoPublishingQuality('high', targetRoom)
    }, VIDEO_QUALITY_RESTORE_MS)
  }

  function schedulePoorNetworkNotice(targetRoom, session) {
    if (poorNetworkNoticeTimer) return
    poorNetworkNoticeTimer = setTimeout(() => {
      poorNetworkNoticeTimer = null
      if (room.value !== targetRoom || session !== callSession || !isVideo.value) return
      networkStatus.value = 'poor'
    }, POOR_NETWORK_NOTICE_DELAY_MS)
  }

  function applyVideoPublishingQuality(level, targetRoom = room.value) {
    const quality = {
      low: VideoQuality.LOW,
      medium: VideoQuality.MEDIUM,
      high: VideoQuality.HIGH,
    }[level] ?? VideoQuality.HIGH
    videoQuality.value = level
    if (!targetRoom) return
    targetRoom.localParticipant.videoTrackPublications.forEach((publication) => {
      const track = publication.track
      if (track?.kind === Track.Kind.Video && typeof track.setPublishingQuality === 'function') {
        track.setPublishingQuality(quality)
      }
    })
  }

  function clearQualityRestoreTimer() {
    if (qualityRestoreTimer) clearTimeout(qualityRestoreTimer)
    qualityRestoreTimer = null
  }

  function clearPoorNetworkNoticeTimer() {
    if (poorNetworkNoticeTimer) clearTimeout(poorNetworkNoticeTimer)
    poorNetworkNoticeTimer = null
  }

  function markConnected() {
    stopCallRingtone()
    clearCallTimeout()
    callAccepted = true
    mediaEverConnected = true
    status.value = 'connected'
    networkStatus.value = 'connected'
    connectionError.value = ''
    statusIdleConfirmations = 0
    if (!durationTimer) {
      durationTimer = setInterval(() => {
        durationSeconds.value += 1
        if (isMinimized.value) updateNativeCallMini({ status: statusText.value })
      }, 1000)
    }
    if (isMinimized.value) updateNativeCallMini({ status: statusText.value })
  }

  function markMediaReconnecting() {
    // The SDK may report CONNECTING while joining for the first time. That is
    // normal setup, not a network recovery after an established call.
    if (!mediaEverConnected) {
      networkStatus.value = 'connecting'
      if (callAccepted && status.value !== 'connected') status.value = 'connecting'
      return
    }
    networkStatus.value = 'reconnecting'
    status.value = 'reconnecting'
  }

  function startCallTimeout(timing = {}) {
    clearCallTimeout()
    const expectedSession = callSession, currentRoom = roomName.value
    const key = `${expectedSession}:${currentRoom}`
    const remaining = pendingCallDeadline.start(key, callAccepted ? { status: 'in_call' } : timing)
    // Accepted media setup has a separate bounded timer. Polling may shorten an
    // invitation's server-relative deadline, but never restart sixty seconds.
    const delay = callAccepted ? CALL_TIMEOUT_MS : remaining
    if (delay === null || (!callAccepted && inviteTimeoutInFlight === key)) return
    timeoutTimer = setTimeout(async () => {
      if (expectedSession !== callSession || currentRoom !== roomName.value) return
      if (!['ringing', 'calling', 'connecting', 'connection_failed'].includes(status.value)) return
      const accepted = callAccepted
      if (!accepted) {
        if (inviteTimeoutInFlight === key) return
        inviteTimeoutInFlight = key
        try {
          let remote = null
          try {
            remote = (await sendCallSignal({ action: 'no_reply', roomName: currentRoom, recvID: peer.value.userID }))?.data
          } catch (error) {
            console.warn('[Call] invite timeout confirmation failed:', error)
            try { remote = (await getCallStatus())?.data } catch {}
          }
          if (expectedSession !== callSession || currentRoom !== roomName.value || !isActive.value) return
          if (callAccepted || (remote?.status === 'in_call' && remote.roomName === currentRoom)) {
            callAccepted = true
            pendingCallDeadline.update(key, { status: 'in_call' })
            stopCallRingtone()
            if (status.value !== 'connected') { status.value = 'connecting'; startCallTimeout() }
            return
          }
          // Never follow no_reply with end: acceptance can win that race, and end
          // would then terminate an accepted call. The server worker owns cleanup
          // even when this browser closes or the timeout request loses its ACK.
          finishLocally(remote?.status === 'idle' ? '无人接听' : '等待接听已结束')
          return
        } finally {
          if (inviteTimeoutInFlight === key) inviteTimeoutInFlight = ''
        }
      }
      stopCallRingtone()
      // 超时时也先关闭本地媒体连接，避免服务端删房造成非正常 WebRTC 错误。
      disconnectRoom({ reason: 'call-timeout' })
      try {
        await endCall(currentRoom, { silent: true, timeout: 8000 })
      } catch (error) {
        console.warn('[Call] timeout cleanup failed:', error)
        if (expectedSession === callSession && currentRoom === roomName.value && isActive.value) retryEndCall(currentRoom)
      } finally {
        if (expectedSession === callSession && currentRoom === roomName.value && isActive.value) {
          disconnectRoom({ reason: 'call-timeout-finally' })
          finishLocally('连接失败，通话已结束')
        }
      }
    }, delay)
  }

  function clearCallTimeout() {
    if (timeoutTimer) clearTimeout(timeoutTimer)
    timeoutTimer = null
  }

  async function disconnectRoom({
    cancelReconnect = true,
    preservePreparedMedia = false,
    reason: disconnectReason = 'unspecified',
  } = {}) {
    manuallyEnding = true
    // A provider reconnect tears down only the media engine. Keep the global
    // Android mini window alive so a minimized call never loses its restore
    // and hangup entry while the replacement connection is being prepared.
    // Terminal cleanup uses cancelReconnect=true (or clears isMinimized first)
    // and must always remove it.
    if (cancelReconnect || !isMinimized.value) hideNativeCallMini()
    clearQualityRestoreTimer()
    clearPoorNetworkNoticeTimer()
    if (!preservePreparedMedia) releasePreparedLocalMedia()
    releaseTencentLocalMedia()
    if (cancelReconnect) clearReconnect()
    // #ifndef H5
    sendNativeMediaCommand('disconnect')
    clearNativeConnectWaiter()
    nativeMediaConnected.value = false
    nativeRemoteVideoReady.value = false
    nativeVideoSurfaceReady.value = false
    setNativeSpeakerEnabled(false, true)
    setNativeCallWakeLock(false)
    // #endif
    const targetRoom = room.value
    // The native engine can already have mounted its black video surface while
    // the business room is still being created. Do not let the empty-room
    // early return skip native view cleanup on an unanswered video call.
    const targetNativeTencent = nativeTencentEngine && (
      targetRoom?.native === true
      || mediaProvider.value === 'tencent'
    )
    // #ifdef H5
    const targetTencentClient = targetRoom && targetRoom === tencentClient ? tencentClient : null
    // #endif
    // #ifndef H5
    const targetTencentClient = null
    // #endif
    room.value = null
    pendingRemoteVideoTrack = null
    clearRemoteVideoAttachTimer()
    clearRemoteSubscriptionRetries()
    remoteAudioElements.splice(0).forEach((element) => {
      try { element.pause?.() } catch (error) {}
      try { element.remove() } catch (error) { console.warn('[Call] remote audio cleanup failed:', error) }
    })
    remoteAudioTrackElements.clear()
    hasRemoteAudio.value = false
    audioPlaybackBlocked.value = false
    audioPlaybackError.value = ''
    if (targetNativeTencent) {
      nativeTencentEngine = null
      roomCleanupPromise = Promise.resolve().then(() => releaseNativeTRTCEngine())
      await roomCleanupPromise
      return
    }
    if (!targetRoom) return waitForRoomCleanup()
    console.warn('[Call] disconnect room:', disconnectReason, targetRoom.name || roomName.value)
    if (targetTencentClient) {
      tencentClient = null
      tencentRemoteVideo = null
      tencentRemoteAudioUserID = ''
      tencentLocalVideoStarted = false
      tencentLocalVideoStartPromise = null
      roomCleanupPromise = Promise.resolve()
        .then(() => targetTencentClient.stopLocalVideo().catch(() => {}))
        .then(() => targetTencentClient.stopLocalAudio().catch(() => {}))
        .then(() => targetTencentClient.exitRoom().catch(() => {}))
        .then(() => targetTencentClient.destroy())
        .catch((error) => console.warn('[Call] TRTC room disconnect failed:', error))
      await roomCleanupPromise
      return
    }
    roomCleanupPromise = Promise.resolve(targetRoom.disconnect(true)).catch((error) => {
      console.warn('[Call] room disconnect failed:', error)
    })
    await roomCleanupPromise
  }

  async function waitForRoomCleanup() {
    await roomCleanupPromise.catch(() => {})
  }

  function scheduleReconnect(session, disconnectedRoomName) {
    if (session !== callSession || roomName.value !== disconnectedRoomName || manuallyEnding || !isActive.value) return
    if (tencentFallbackInFlight) return
    if (reconnectTimer || reconnectInProgress) return
    if (reconnectAttempts >= RECONNECT_DELAYS_MS.length) {
      console.warn('[Call] reconnect attempts exhausted:', disconnectedRoomName)
      // Keep the existing provider and call state intact. A user-visible
      // retry can request fresh credentials without silently moving a
      // healthy China Tencent deployment onto CN2 after a transient outage.
      connectionError.value = '通话网络暂时中断，请点击重新连接'
      status.value = 'connection_failed'
      networkStatus.value = 'failed'
      return
    }

    const delay = RECONNECT_DELAYS_MS[reconnectAttempts]
    reconnectAttempts += 1
    markMediaReconnecting()
    reconnectTimer = setTimeout(async () => {
      reconnectTimer = null
      if (session !== callSession || roomName.value !== disconnectedRoomName || manuallyEnding || !isActive.value) return
      reconnectInProgress = true
      try {
        const response = await getCallToken(disconnectedRoomName, { silent: true, timeout: 8000 })
        if (session !== callSession || roomName.value !== disconnectedRoomName || manuallyEnding || !isActive.value) return
        if (tencentFallbackInFlight) return
        const data = response.data || {}
        applyMediaCredentials(data)
        await connectRoom({ reconnect: true, session })
      } catch (error) {
        console.warn(`[Call] reconnect attempt ${reconnectAttempts} failed:`, error)
        if (Number(error?.code) === 403 || Number(error?.code) === 404) {
          finishLocally('通话已结束')
          return
        }
        reconnectInProgress = false
        scheduleReconnect(session, disconnectedRoomName)
        return
      } finally {
        reconnectInProgress = false
      }
    }, delay)
  }

  function clearReconnect() {
    if (reconnectTimer) clearTimeout(reconnectTimer)
    reconnectTimer = null
    reconnectAttempts = 0
    reconnectInProgress = false
  }

  async function retryCallSignal(payload, attempt = 0) {
    try {
      await sendCallSignal(payload, { silent: true, timeout: 8000 })
    } catch (error) {
      if (attempt < 1) {
        await wait(1200)
        return retryCallSignal(payload, attempt + 1)
      }
      console.warn('[Call] signal delivery failed:', payload.action, error)
    }
  }

  async function retryEndCall(targetRoomName) {
    if (!targetRoomName) return
    for (const delay of END_RETRY_DELAYS_MS) {
      await wait(delay)
      try {
        await endCall(targetRoomName, { silent: true, timeout: 8000 })
        return
      } catch (error) {
        console.warn('[Call] end call retry failed:', error)
      }
    }
  }

  function finishLocally(message, { disconnect = true, closeDelay = 900, reportCallKitEnd = true } = {}) {
    const finishingSession = callSession
    const finishingConversation = returnConversation ? { ...returnConversation } : null
    const finishingConversationPromise = resolveReturnConversation(finishingConversation)
    // A local reject/hangup already submitted CXEndCallAction, while an action
    // originating in CallKit has already been fulfilled by the native delegate.
    // Reporting the same UUID ended in this tick races that transaction and
    // produces CXErrorCodeRequestTransactionErrorUnknownCallUUID (code 4).
    if (reportCallKitEnd) {
      const uuid = callUUID.value || getActiveCallKitPayload()?.callUUID || ''
      if (uuid) endCallKitCall(uuid, { reportOnly: true })
    }
    stopCallRingtone()
    hideNativeCallMini()
    if (disconnect) disconnectRoom({ reason: 'finish-locally' })
    clearCallTimeout()
    clearReconnect()
    if (durationTimer) clearInterval(durationTimer)
    durationTimer = null
    reason.value = message
    status.value = 'ended'
    setTimeout(async () => {
      if (finishingSession !== callSession || status.value !== 'ended') return
      const resolvedConversation = await finishingConversationPromise
      if (finishingSession !== callSession || status.value !== 'ended') return
      closeCallPage((closed) => {
        // App navigation still holds references to the call page while
        // navigateBack is settling. Resetting its reactive tree in the same
        // tick can make uni-jsframework read nodeId from an already removed node.
        setTimeout(() => {
          if (finishingSession !== callSession || status.value !== 'ended') return
          resetState()
          if (closed && resolvedConversation) {
            // The call route must be gone before pushing a chat route. This
            // ordering also avoids the native WebView nodeId crash seen when a
            // call page is destroyed and a new page is opened in the same tick.
            void openReturnConversation(resolvedConversation, finishingSession)
          }
        }, 50)
      }, {
        preferConversationTab: isNativeAppRuntime(),
        targetConversation: resolvedConversation,
      })
    }, closeDelay)
  }

  function resetState() {
    stopCallRingtone()
    hideNativeCallMini()
    clearCallTimeout()
    pendingCallDeadline.clear()
    inviteTimeoutInFlight = ''
    clearReconnect()
    clearQualityRestoreTimer()
    clearPoorNetworkNoticeTimer()
    releasePreparedLocalMedia()
    releaseTencentLocalMedia()
    if (durationTimer) clearInterval(durationTimer)
    durationTimer = null
    status.value = 'idle'
    direction.value = ''
    callType.value = 'c101'
    roomName.value = ''
    callUUID.value = ''
    serverURL.value = ''
    token.value = ''
    mediaProvider.value = 'tencent'
    mediaEpoch.value = 1
    lastCallKitControlRevision = 0
    callKitHeld = false
    tencentCredentials = null
    tencentClient = null
    tencentRemoteVideo = null
    tencentRemoteAudioUserID = ''
    tencentFallbackInFlight = false
    tencentLocalVideoStarted = false
    tencentLocalVideoStartPromise = null
    cameraDisabledByUser = false
    nativeTencentEngine = null
    peer.value = { userID: '', nickname: '', faceURL: '' }
    reason.value = ''
    muted.value = false
    cameraEnabled.value = false
    cameraFacingMode.value = 'user'
    speakerEnabled.value = true
    audioPlaybackBlocked.value = false
    audioPlaybackError.value = ''
    hasRemoteAudio.value = false
    microphoneError.value = ''
    connectionError.value = ''
    accepting.value = false
    audioOutputDeviceId = 'default'
    audioInputDeviceId = 'default'
    videoInputDeviceId = 'default'
    networkStatus.value = 'idle'
    videoQuality.value = 'high'
    durationSeconds.value = 0
    statusIdleConfirmations = 0
    callAccepted = false
    mediaEverConnected = false
    manuallyEnding = false
    returnConversation = null
    callPageOpening = false
    clearCallPageOpenRetry()
    minimizeNavigationPending = false
    restoreAfterMinimizeNavigation = false
    mediaConnectPromise = null
    mediaConnectKey = ''
    pendingRemoteVideoTrack = null
    clearRemoteVideoAttachTimer()
    clearRemoteSubscriptionRetries()
    videoElements = { local: null, remote: null }
    nativeMediaCommand.value = null
    nativeMediaConnected.value = false
    nativeRemoteVideoReady.value = false
    nativeVideoSurfaceReady.value = false
    isMinimized.value = false
  }

  function waitForCallPageMount({
    timeout = CALL_PAGE_MOUNT_TIMEOUT_MS,
    pollInterval = CALL_PAGE_MOUNT_POLL_MS,
    confirmations = CALL_PAGE_MOUNT_CONFIRMATIONS,
  } = {}) {
    const startedAt = Date.now()
    let consecutive = 0
    return new Promise((resolve, reject) => {
      const check = () => {
        let currentRoute = ''
        try {
          const pages = getCurrentPages()
          currentRoute = pages[pages.length - 1]?.route || ''
        } catch (error) {
          console.warn('[Call] unable to inspect call page mount:', error)
        }
        const desktopMounted = currentRoute === 'pages/desktop/index' && typeof document !== 'undefined' && wantsDesktopClient() && Boolean(document.getElementById('desktop-call-surface'))
        if (currentRoute === 'pages/call/index' || desktopMounted) {
          consecutive += 1
          if (consecutive >= confirmations) {
            resolve(true)
            return
          }
        } else {
          consecutive = 0
        }
        if (Date.now() - startedAt >= timeout) {
          const error = new Error('通话页面加载超时，无法切换备用通话线路')
          error.code = 'CALL_PAGE_MOUNT_TIMEOUT'
          reject(error)
          return
        }
        setTimeout(check, pollInterval)
      }
      check()
    })
  }

  function openCallPage() {
    // A minimized call deliberately has no call route in the page stack.
    // Status polling, App.onShow and push recovery all pass through this
    // helper, so none of them may treat that intentional absence as a lost
    // call page. restoreCall() clears the flag before reopening explicitly.
    if (isMinimized.value || minimizeNavigationPending) return
    if (callPageOpening || callPageOpenRetryTimer) return
    openCallPageAttempt(0)
  }

  function openCallPageAttempt(attempt) {
    let currentRoute = ''
    try {
      const pages = getCurrentPages()
      currentRoute = pages[pages.length - 1]?.route || ''
    } catch (error) {
      console.warn('[Call] unable to inspect page stack before opening call:', error)
    }
    // The opt-in browser desktop keeps its call surface mounted in the shell.
    // Native/mobile navigation remains unchanged.
    // #ifdef H5
    if (currentRoute === 'pages/desktop/index' && wantsDesktopClient() && hasCallPresentationContext()) {
      window.dispatchEvent(new CustomEvent('linkx:desktop-navigate', { detail: { url: '/pages/call/index' } }))
      callPageOpening = false
      clearCallPageOpenRetry()
      return
    }
    // #endif
    if (currentRoute === 'pages/call/index') {
      callPageOpening = false
      clearCallPageOpenRetry()
      return
    }
    if (!hasCallPresentationContext() || callPageOpening) return
    callPageOpening = true
    let navigationStarted = false
    const navigate = () => {
      if (navigationStarted) return
      if (!hasCallPresentationContext()) {
        callPageOpening = false
        showTabBarAfterCallNavigation()
        return
      }
      navigationStarted = true
      uni.navigateTo({
        url: '/pages/call/index',
        success: () => {
          waitForCallPageMount()
            .catch((error) => {
              console.warn('[Call] call page mount confirmation failed:', error)
              scheduleCallPageOpenRetry(attempt, error)
            })
            .finally(() => { callPageOpening = false })
        },
        fail: (error) => {
          callPageOpening = false
          console.warn('[Call] call page navigation failed:', error)
          showTabBarAfterCallNavigation(() => scheduleCallPageOpenRetry(attempt, error))
        },
      })
    }
    // HBuilder Android can retain the native TabBar height after a
    // switchTab -> navigateTo restore. Hide it before creating the call
    // WebView so TRTC receives a full-height host on the first mount.
    if (isNativeAppRuntime() && typeof uni.hideTabBar === 'function') {
      // Some iOS cold starts never deliver the native TabBar completion
      // callback. A guarded fallback keeps call presentation from stalling.
      const fallbackTimer = setTimeout(navigate, 160)
      uni.hideTabBar({
        animation: false,
        complete: () => {
          clearTimeout(fallbackTimer)
          navigate()
        },
      })
      return
    }
    navigate()
  }

  function scheduleCallPageOpenRetry(attempt, error) {
    if (!hasCallPresentationContext() || isCallPageVisible() || callPageOpenRetryTimer) return
    if (attempt >= CALL_PAGE_OPEN_RETRY_DELAYS_MS.length) {
      console.error('[Call] unable to open active call page after retries:', error)
      return
    }
    const delay = CALL_PAGE_OPEN_RETRY_DELAYS_MS[attempt]
    callPageOpenRetryTimer = setTimeout(() => {
      callPageOpenRetryTimer = null
      openCallPageAttempt(attempt + 1)
    }, delay)
  }

  function clearCallPageOpenRetry() {
    if (callPageOpenRetryTimer) clearTimeout(callPageOpenRetryTimer)
    callPageOpenRetryTimer = null
  }

  function isCallPageVisible() {
    try {
      const pages = getCurrentPages()
      return pages[pages.length - 1]?.route === 'pages/call/index'
    } catch {
      return false
    }
  }

  function ensureActiveCallPage() {
    if (isMinimized.value || minimizeNavigationPending || !hasCallPresentationContext() || isCallPageVisible()) return false
    openCallPage()
    return true
  }

  function hasCallPresentationContext() {
    return Boolean(
      isActive.value
      && ['incoming', 'outgoing'].includes(direction.value)
      && peer.value?.userID,
    )
  }

  function waitForCallPageClosed(onClosed, startedAt = Date.now()) {
    let currentRoute = ''
    try {
      const pages = getCurrentPages()
      currentRoute = pages[pages.length - 1]?.route || ''
    } catch {}
    if (currentRoute !== 'pages/call/index') {
      onClosed(true)
      return
    }
    if (Date.now() - startedAt >= CALL_PAGE_CLOSE_TIMEOUT_MS) {
      onClosed(false)
      return
    }
    setTimeout(() => waitForCallPageClosed(onClosed, startedAt), CALL_PAGE_CLOSE_POLL_MS)
  }

  function showTabBarAfterCallNavigation(onShown = () => {}) {
    if (!isNativeAppRuntime() || typeof uni.showTabBar !== 'function') {
      onShown()
      return
    }
    let currentRoute = ''
    try {
      const pages = getCurrentPages()
      currentRoute = pages[pages.length - 1]?.route || ''
    } catch {}
    if (!TAB_BAR_ROUTES.has(currentRoute)) {
      onShown()
      return
    }
    uni.showTabBar({ animation: false })
    setTimeout(onShown, 50)
  }

  function closeCallPage(onClosed = () => {}, { preferConversationTab = false, targetConversation = null } = {}) {
    callPageOpening = false
    clearCallPageOpenRetry()
    const pages = getCurrentPages()
    const currentRoute = pages[pages.length - 1]?.route || ''
    if (currentRoute !== 'pages/call/index') {
      showTabBarAfterCallNavigation(() => onClosed(true))
      return
    }
    const verifyClosed = () => waitForCallPageClosed((closed) => {
      if (closed) {
        // HBuilder discards showTabBar when it runs from call-page unmount
        // before switchTab has committed. Restore it only after the target
        // route is confirmed so every call exit shares the same ordering.
        showTabBarAfterCallNavigation(() => onClosed(true))
        return
      }
      console.warn('[Call] call page did not close after navigateBack; switching to conversation tab')
      uni.switchTab({ url: '/pages/conversation/list/index' })
      waitForCallPageClosed((fallbackClosed) => {
        if (!fallbackClosed) {
          onClosed(false)
          return
        }
        showTabBarAfterCallNavigation(() => onClosed(true))
      })
    })
    const previousRoute = pages[pages.length - 2]?.route || ''
    // When a call was opened from an existing chat, always return to that
    // page even if the SDK could not refresh the conversation snapshot during
    // a reconnect. The chat page keeps its conversation context and can retry
    // history loading instead of being destroyed by switchTab.
    if (previousRoute === 'pages/conversation/chat/index') {
      if (targetConversation?.conversationID) {
        const store = useConversationStore()
        store.setCurrentConversation(targetConversation)
        if (Number(targetConversation.conversationType) === SessionType.Group && targetConversation.groupID) {
          void store.getCurrentGroup(targetConversation.groupID)
          void store.getCurrentMemberInGroup(targetConversation.groupID)
        }
      }
      uni.navigateBack({ delta: 1 })
      verifyClosed()
      return
    }
    if (targetConversation?.conversationID) {
      const store = useConversationStore()
      store.setCurrentConversation(targetConversation)
      if (Number(targetConversation.conversationType) === SessionType.Group && targetConversation.groupID) {
        void store.getCurrentGroup(targetConversation.groupID)
        void store.getCurrentMemberInGroup(targetConversation.groupID)
      }
      // Cold-started incoming calls usually sit directly above the inbox.
      // Replace the call WebView with the resolved chat so the inbox never
      // flashes between the call and its conversation.
      uni.redirectTo({
        url: '/pages/conversation/chat/index',
        fail: () => uni.switchTab({ url: '/pages/conversation/list/index' }),
      })
      verifyClosed()
      return
    }
    if (preferConversationTab) {
      uni.switchTab({ url: '/pages/conversation/list/index' })
      verifyClosed()
      return
    }
    if (pages.length > 1) {
      uni.navigateBack({ delta: 1 })
      verifyClosed()
    } else {
      uni.switchTab({ url: '/pages/conversation/list/index' })
      verifyClosed()
    }
  }

  function rememberReturnConversation(candidate, userID = '') {
    const conversation = candidate && typeof candidate === 'object' ? candidate : null
    const targetID = String(userID || conversation?.userID || '').trim()
    if (conversation?.conversationID) {
      returnConversation = {
        conversationID: String(conversation.conversationID),
        conversationType: Number(conversation.conversationType || SessionType.Single),
        userID: String(conversation.userID || targetID),
        groupID: String(conversation.groupID || ''),
        showName: String(conversation.showName || conversation.nickname || targetID || '聊天'),
        faceURL: String(conversation.faceURL || conversation.faceUrl || ''),
      }
      return
    }
    if (!targetID) return
    const store = useConversationStore()
    const existing = store.currentConversation?.userID === targetID && store.currentConversation?.conversationID
      ? store.currentConversation
      : store.conversationList.find((item) => (
        Number(item?.conversationType) === SessionType.Single && item?.userID === targetID
      ))
    if (existing?.conversationID) {
      returnConversation = { ...existing }
      return
    }
    returnConversation = {
      conversationID: '',
      conversationType: SessionType.Single,
      userID: targetID,
      groupID: '',
      showName: targetID,
      faceURL: '',
    }
  }

  async function resolveReturnConversation(candidate) {
    let conversation = candidate
    if (!conversation?.conversationID && conversation?.userID) {
      const store = useConversationStore()
      const local = store.currentConversation?.userID === conversation.userID && store.currentConversation?.conversationID
        ? store.currentConversation
        : store.conversationList.find((item) => (
          Number(item?.conversationType) === SessionType.Single && item?.userID === conversation.userID
        ))
      if (local?.conversationID) conversation = { ...local }
    }
    if (!conversation?.conversationID && conversation?.userID && isIMSessionReady()) {
      try {
        const response = await Promise.race([
          getOneConversation({ sourceID: conversation.userID, sessionType: SessionType.Single }),
          wait(1500).then(() => null),
        ])
        const resolved = response?.data || response || conversation
        const resolvedType = Number(resolved?.conversationType ?? resolved?.sessionType ?? conversation.conversationType)
        conversation = Number.isFinite(resolvedType)
          ? { ...resolved, conversationType: resolvedType }
          : resolved
      } catch (error) {
        console.warn('[Call] resolve return conversation failed:', error)
      }
    }
    return conversation?.conversationID ? conversation : null
  }

  async function openReturnConversation(candidate, expectedSession) {
    const store = useConversationStore()
    const conversation = await resolveReturnConversation(candidate)
    if (!conversation) return
    if (callSession !== expectedSession || isActive.value) return
    if (Number(conversation.conversationType) === SessionType.Group && conversation.groupID) {
      void store.getCurrentGroup(conversation.groupID)
      void store.getCurrentMemberInGroup(conversation.groupID)
    }
    store.setCurrentConversation(conversation)
    setTimeout(() => {
      if (callSession !== expectedSession || isActive.value) return
      const currentRoute = (() => {
        try {
          const pages = getCurrentPages()
          return pages[pages.length - 1]?.route || ''
        } catch { return '' }
      })()
      if (currentRoute === 'pages/conversation/chat/index') return
      uni.navigateTo({ url: '/pages/conversation/chat/index' })
    }, 100)
  }

  return {
    status, direction, callType, roomName, callUUID, serverURL, token, mediaProvider, mediaEpoch, peer, reason, muted, cameraEnabled, cameraFacingMode, speakerEnabled,
    audioPlaybackBlocked, audioPlaybackError, hasRemoteAudio, microphoneError, connectionError, accepting,
    networkStatus, videoQuality, durationSeconds, room, nativeMediaCommand, nativeMediaConnected, nativeRemoteVideoReady, nativeVideoSurfaceReady,
    isMinimized,
    isVideo, isNativeTencent, isIncoming, isActive, statusText,
    startOutgoing, acceptIncoming, rejectIncoming, hangup, handleSignalMessage, handlePushInvitation, ensureActiveCallPage,
    startStatusPolling, stopStatusPolling, pollCallStatus,
    retryConnection, toggleMute, toggleSpeaker, toggleCamera, switchCamera, switchToAudio, minimizeCall, restoreCall, refreshNativeVideoLayer, restoreNativeVideoLayer, setVideoLayoutPrimary, bindVideoElements, unlockAudioPlayback,
    desktopDeviceCapabilities, listDesktopDevices, selectDesktopDevice, desktopSelectedDevices,
    handleNativeMediaEvent, syncCallKitMediaSession, syncCallKitControlState, setCallHeld,
  }
})

function ensureCallSupported() {
  if (nativeCallSupported) return true
  uni.showToast({ title: NATIVE_CALL_UNAVAILABLE_MESSAGE, icon: 'none', duration: 2600 })
  return false
}

async function requestNativeCallPermissions(videoEnabled) {
  // #ifdef H5
  return true
  // #endif
  // #ifndef H5
  if (!isAndroidAppRuntime()) return true
  if (typeof plus === 'undefined' || !plus.android?.requestPermissions) return true
  const permissions = ['android.permission.RECORD_AUDIO']
  if (videoEnabled) permissions.push('android.permission.CAMERA')
  return new Promise((resolve, reject) => {
    plus.android.requestPermissions(permissions, (result) => {
      const denied = [
        ...(result?.deniedAlways || []),
        ...(result?.deniedPresent || []),
      ]
      if (denied.length === 0) {
        resolve(true)
        return
      }
      const target = videoEnabled ? '麦克风和摄像头' : '麦克风'
      reject(new Error(`${target}权限未开启，请在系统设置中允许后重试`))
    }, () => reject(new Error('无法申请通话权限，请在系统设置中手动开启')))
  })
  // #endif
}

function setNativeSpeakerEnabled(enabled, resetMode = false) {
  // #ifdef APP-PLUS
  try {
    const main = plus.android.runtimeMainActivity()
    const Context = plus.android.importClass('android.content.Context')
    const AudioManager = plus.android.importClass('android.media.AudioManager')
    const manager = main.getSystemService(Context.AUDIO_SERVICE)
    plus.android.importClass(manager)
    manager.setMode(resetMode ? AudioManager.MODE_NORMAL : AudioManager.MODE_IN_COMMUNICATION)
    manager.setSpeakerphoneOn(Boolean(enabled))
  } catch (error) {
    console.warn('[Call] Android audio route switch failed:', error)
  }
  // #endif
}

function setNativeCallWakeLock(enabled) {
  // #ifdef APP-PLUS
  try { plus.device.setWakelock(Boolean(enabled)) } catch (error) {
    console.warn('[Call] App wake lock switch failed:', error)
  }
  // #endif
}

function wait(milliseconds) {
  return new Promise((resolve) => setTimeout(resolve, milliseconds))
}

function withTimeout(promise, milliseconds, message) {
  let timer = null
  const timeout = new Promise((_, reject) => {
    timer = setTimeout(() => {
      const error = new Error(message)
      error.code = 'PROMISE_TIMEOUT'
      reject(error)
    }, milliseconds)
  })
  return Promise.race([promise, timeout]).finally(() => clearTimeout(timer))
}

function extractSignal(message) {
  const candidates = [
    message?.signalElem,
    message?.signalingElem,
    message?.notificationElem,
    message?.notificationElem?.detail,
    message?.customElem?.data,
    message?.content,
  ]
  for (const candidate of candidates) {
    const parsed = parseValue(candidate)
    if (!parsed || typeof parsed !== 'object') continue
    const signal = parsed.signalInfo || parsed.signal || parsed.invitation || parsed.data || parsed
    if (signal?.action && (signal?.room?.id || signal?.roomID || signal?.roomName || signal?.callID || signal?.callId)) return signal
  }
  return null
}

function extractPushInvitation(payload) {
  const androidGatewayPayload = payload?.event_type ? payload : {}
  const candidates = [
    payload,
    payload?.data,
    payload?.invitation,
    payload?.signal,
    payload?.signalInfo,
    parseValue(payload?.payload),
  ]
  for (const candidate of candidates) {
    if (!candidate || typeof candidate !== 'object') continue
    const room = String(
      candidate.roomName
      || candidate.roomID
      || candidate.room?.id
      || candidate.callID
      || candidate.callId
      || '',
    ).trim()
    if (!room) continue
    const action = Number(candidate.action || candidate.callAction || 1)
    const contentType = Number(candidate.contentType || payload?.contentType || 0)
    const kind = String(candidate.event || candidate.type || candidate.kind || '').toLowerCase()
    const looksLikeCall = action === 1 && (
      contentType === 1403
      || kind.includes('call')
      || Boolean(candidate.callID || candidate.callId || candidate.callType)
      || /^call_/.test(room)
    )
    if (!looksLikeCall) continue
    return {
      ...candidate,
      action: 1,
      callID: candidate.callID || candidate.callId || room,
      room: { ...(candidate.room || {}), id: room },
      callType: candidate.callType || 'c101',
      sentAt: candidate.sentAt || candidate.sent_at || androidGatewayPayload.sentAt || androidGatewayPayload.sent_at || 0,
      expiresAt: candidate.expiresAt || candidate.expires_at || androidGatewayPayload.expiresAt || androidGatewayPayload.expires_at || 0,
      inviterInfo: {
        ...(candidate.inviterInfo || {}),
        userID: candidate.inviterInfo?.userID || candidate.userID || candidate.senderID || candidate.sendID || androidGatewayPayload.senderID || androidGatewayPayload.sender_id || '',
        nickname: candidate.inviterInfo?.nickname || candidate.nickname || candidate.senderNickname || payload?.aps?.alert?.title || '未知用户',
        faceURL: candidate.inviterInfo?.faceURL || candidate.faceURL || candidate.avatar || '',
      },
    }
  }
  return null
}

function getCallInviteKey(invite, fallbackRoomName = '') {
  return String(
    invite?.callID
    || invite?.callId
    || invite?.room?.id
    || invite?.roomID
    || invite?.roomName
    || fallbackRoomName
    || '',
  ).trim()
}

function isCallInviteExpired(invite, message, fallbackRoomName = '', now = Date.now()) {
  const expiresAt = normalizeEpochMilliseconds(
    invite?.expiresAt
    || invite?.expireAt
    || invite?.expiration
    || message?.expiresAt
    || message?.expireAt,
  )
  if (expiresAt > 0) return now >= expiresAt

  const room = getCallInviteKey(invite, fallbackRoomName)
  const roomTimestamp = normalizeEpochMilliseconds(room.match(/_(\d{10,13})$/)?.[1])
  const sentAt = normalizeEpochMilliseconds(
    invite?.sentAt
    || invite?.createdAt
    || message?.sendTime
    || message?.createTime
    || roomTimestamp,
  )
  return sentAt > 0 && now - sentAt >= CALL_INVITE_VALIDITY_MS
}

function normalizeEpochMilliseconds(value) {
  const timestamp = Number(value || 0)
  if (!Number.isFinite(timestamp) || timestamp <= 0) return 0
  return timestamp < 100000000000 ? timestamp * 1000 : timestamp
}

function parseValue(value) {
  let current = value
  for (let i = 0; i < 3 && typeof current === 'string'; i += 1) {
    try { current = JSON.parse(current) } catch (error) { return null }
  }
  return current
}

function formatDuration(seconds) {
  const minutes = Math.floor(seconds / 60).toString().padStart(2, '0')
  const remaining = (seconds % 60).toString().padStart(2, '0')
  return `${minutes}:${remaining}`
}
