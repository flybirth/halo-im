<template>
  <view
    v-if="hasValidCallContext"
    :id="desktopMode ? 'desktop-call-surface' : undefined"
    :class="[
      'call-page',
      {
        'desktop-call': desktopMode,
        'native-tencent-video': isVideo && isNativeTencent,
        'ios-native-tencent-video': isVideo && isNativeTencent && isIOSNativeRuntime,
        'native-video-stack-active': isVideo && isNativeTencent && Boolean(room),
        'native-video-visible': isVideo && isNativeTencent && nativeVideoSurfaceReady,
        'is-video-call': isVideo,
        'is-audio-call': !isVideo,
      },
    ]"
    :native-media-command="nativeMediaCommand"
    :change:native-media-command="nativeMedia.onCommand"
    @click="showVideoControls"
  >
    <view v-if="supportsCallMinimize && !usesNativeVideoControls && status !== 'ringing' && (!isVideo || controlsVisible)" class="call-minimize-button" role="button" aria-label="收起通话" @click.stop="minimizeCall">
      <view class="call-minimize-icon" aria-hidden="true"><view class="call-minimize-window" /><view class="call-minimize-chevron" /></view>
      <view class="call-minimize-copy"><text class="call-minimize-label">收起通话</text><text class="call-minimize-hint">保持通话</text></view>
    </view>
    <image v-show="!isVideo || controlsVisible" class="call-brand call-overlay" src="/static/images/linkx-logo-wintermute.png" mode="widthFix" alt="LINKX" />
    <view v-if="isVideo" class="video-stage" @click="showVideoControls">
      <view
        v-if="isNativeTencent && hasMediaRoom"
        class="native-video-swap-target"
        aria-label="切换主画面"
        @tap.stop="toggleVideoLayout"
      ></view>
      <view
        v-if="hasMediaRoom && !isNativeTencent"
        id="remote-call-video"
        :class="['remote-video', localVideoPrimary ? 'video-thumbnail' : 'video-primary']"
        @click.stop="handleVideoSurfaceTap(localVideoPrimary)"
      ></view>
      <view
        v-if="hasMediaRoom && !isNativeTencent"
        id="local-call-video"
        :class="[
          'local-video',
          localVideoPrimary ? 'video-primary' : 'video-thumbnail',
          { mirrored: cameraFacingMode !== 'environment' },
        ]"
        @click.stop="handleVideoSurfaceTap(!localVideoPrimary)"
      ></view>
    </view>

    <view v-else :class="['audio-stage', { 'is-dialing': isDialAnimating }]">
      <view v-if="isDialAnimating" class="dial-ripples" aria-hidden="true">
        <view class="dial-ripple ripple-one"></view>
        <view class="dial-ripple ripple-two"></view>
        <view class="dial-ripple ripple-three"></view>
      </view>
      <view class="call-avatar-shell">
        <MyAvatar :src="peer.faceURL" :name="peer.nickname" :user-id="peer.userID" :size="200" />
      </view>
    </view>

    <view
      v-show="!isVideo || controlsVisible || status !== 'connected'"
      class="call-info call-overlay"
      :class="{ 'is-dialing': isDialAnimating }"
    >
      <text class="peer-name">{{ peer.nickname || peer.userID }}</text>
      <text class="call-status">{{ statusText }}</text>
      <text v-if="networkStatus === 'reconnecting'" class="network-tip">网络不稳定，正在自动重连</text>
      <text v-else-if="isVideo && networkStatus === 'poor' && videoQuality === 'low'" class="network-tip">网络较差，已自动降低画质</text>
    </view>

    <view
      v-if="audioPlaybackBlocked"
      class="audio-unlock-banner"
      role="button"
      aria-label="恢复通话声音"
      @click="unlockAudioPlayback"
    >
      <image class="audio-alert-icon" src="/static/icons/alert-circle.png" mode="aspectFit" aria-hidden="true" />
      <view class="audio-unlock-copy">
        <text class="audio-unlock-title">点击恢复声音</text>
        <text class="audio-unlock-detail">{{ audioPlaybackError || '浏览器阻止了通话音频自动播放' }}</text>
      </view>
      <text class="audio-unlock-action">恢复</text>
    </view>
    <view v-else-if="microphoneError" class="media-health-banner has-error" aria-live="assertive">
      <text>{{ microphoneError }}</text>
      <button v-if="status === 'connection_failed'" class="connection-retry-button" :disabled="accepting" @click="retryConnection">{{ accepting ? '正在重试…' : '重新连接' }}</button>
    </view>
    <view v-else-if="connectionError" class="connection-recovery" aria-live="assertive">
      <text class="connection-recovery-copy">{{ connectionError }}</text>
      <button class="connection-retry-button" :disabled="accepting" @click="retryConnection">
        {{ accepting ? '正在重试…' : '重新连接' }}
      </button>
    </view>
    <view v-else-if="status === 'connected' && !hasRemoteAudio" class="media-health-banner" aria-live="polite">
      <view class="media-health-pulse" aria-hidden="true"></view>
      <text>等待对方音频轨道…</text>
    </view>

    <view v-if="status === 'ringing' && isIncoming" class="incoming-actions call-overlay">
      <view class="round-action reject" @click="rejectIncoming">
        <view class="action-icon"><image class="call-action-icon hangup-icon" src="/static/icons/reference-phone-hangup-white.png" mode="aspectFit" /></view>
        <text class="action-label">拒绝</text>
      </view>
      <view class="round-action accept" :class="{ disabled: accepting }" @click="acceptIncoming">
        <view class="action-icon"><image class="call-action-icon" src="/static/icons/reference-phone.png" mode="aspectFit" /></view>
        <text class="action-label">{{ accepting ? '接听中…' : '接听' }}</text>
      </view>
    </view>

    <view v-else-if="isOutgoingPending && usesNativeVideoControls" class="outgoing-cancel call-overlay" role="button" aria-label="取消呼叫" @click.stop="hangup">
      <view class="action-icon"><image class="call-action-icon hangup-icon" src="/static/icons/reference-phone-hangup-white.png" mode="aspectFit" /></view>
      <text class="action-label">取消呼叫</text>
    </view>

    <view v-else-if="status !== 'ended' && !usesNativeVideoControls && (!isVideo || controlsVisible || status !== 'connected')" class="call-controls call-overlay" @click.stop>
      <view class="round-action control" :class="{ active: muted }" @click="toggleMute">
        <view class="action-icon" aria-hidden="true"><image class="call-semantic-icon" :class="{ off: muted }" src="/static/icons/mic.png" mode="aspectFit" /></view>
        <text class="action-label">{{ muted ? '取消静音' : '静音' }}</text>
      </view>
      <view v-if="isVideo" class="round-action control" @click="toggleCamera">
        <view class="action-icon" aria-hidden="true"><image class="call-semantic-icon" :class="{ off: !cameraEnabled }" src="/static/icons/video.png" mode="aspectFit" /></view>
        <text class="action-label">摄像头</text>
      </view>
      <view v-if="isVideo" class="round-action control" :class="{ active: speakerEnabled }" @click="toggleSpeaker">
        <view class="action-icon" aria-hidden="true"><image class="call-semantic-icon" src="/static/icons/volume.png" mode="aspectFit" /></view>
        <text class="action-label">{{ speakerEnabled ? '扬声器' : '听筒' }}</text>
      </view>
      <view class="round-action reject" @click="hangup">
        <view class="action-icon"><image class="call-action-icon hangup-icon" src="/static/icons/reference-phone-hangup-white.png" mode="aspectFit" /></view>
        <text class="action-label">挂断</text>
      </view>
      <view v-if="isVideo" class="round-action control" :class="{ active: moreActionsVisible }" @click="toggleMoreActions">
        <view class="action-icon" aria-hidden="true"><image class="call-semantic-icon" src="/static/icons/more-horizontal.png" mode="aspectFit" /></view>
        <text class="action-label">更多</text>
      </view>
      <view v-else class="round-action control" :class="{ active: speakerEnabled }" @click="toggleSpeaker">
        <view class="action-icon" aria-hidden="true"><image class="call-semantic-icon" src="/static/icons/volume.png" mode="aspectFit" /></view>
        <text class="action-label">{{ speakerEnabled ? '免提' : '听筒' }}</text>
      </view>
    </view>

    <view v-if="isVideo && !usesNativeVideoControls && moreActionsVisible && controlsVisible" class="more-actions call-overlay" @click.stop>
      <button class="more-action" @click="runMoreAction(switchCamera)">切换镜头</button>
      <button class="more-action" @click="runMoreAction(switchToAudio)">转为语音通话</button>
    </view>
    <DesktopCallDevices v-if="desktopMode && status === 'connected' && !isNativeTencent" :active="desktopActive" :controller="callStore" :camera-enabled="cameraEnabled" />
  </view>
  <view v-else class="invalid-call-page" :class="{ 'desktop-call': desktopMode }" role="status" aria-live="polite">
    <view class="invalid-call-card">
      <image class="invalid-call-logo" src="/static/images/linkx-logo.png" mode="widthFix" alt="LINKX" />
      <view class="invalid-call-icon" aria-hidden="true">
        <image src="/static/icons/reference-phone.png" mode="aspectFit" />
      </view>
      <text class="invalid-call-title">当前没有进行中的通话</text>
      <text class="invalid-call-detail">通话可能已经结束，你可以返回消息页继续使用 LINKX。</text>
      <button class="invalid-call-return" @click="returnToConversations">返回消息</button>
    </view>
  </view>
</template>

<script setup>
import { computed, nextTick, onMounted, onUnmounted, ref, watch } from 'vue'
import { onBackPress, onShow } from '@dcloudio/uni-app'
import { storeToRefs } from 'pinia'
import { useCallStore } from '../../store/call.js'
import MyAvatar from '../../components/MyAvatar/index.vue'
import DesktopCallDevices from '../../desktop/components/DesktopCallDevices.vue'
const props = defineProps({ desktopActive: {type:Boolean,default:true}, desktopMode: { type: Boolean, default: false } })
const desktopEmit = defineEmits(['close'])

// The renderjs module is App-only, but its template binding is still evaluated by H5.
// Keep a no-op H5 binding so a directly opened call route can render its fallback UI.
// #ifdef H5
const nativeMedia = { onCommand() {} }
// #endif

const callStore = useCallStore()
const localVideoPrimary = ref(false)
const remoteVideoReady = ref(false)
const controlsVisible = ref(true)
const moreActionsVisible = ref(false)
let controlsTimer = null
const isIOSNativeRuntime = computed(() => {
  // #ifdef APP-PLUS
  try { return String(uni.getSystemInfoSync().platform || '').toLowerCase() === 'ios' } catch {}
  // #endif
  return false
})
const {
  status, direction, peer, muted, cameraEnabled, cameraFacingMode, speakerEnabled, networkStatus, videoQuality, room,
  audioPlaybackBlocked, audioPlaybackError, hasRemoteAudio, microphoneError,
  nativeMediaCommand, nativeMediaConnected, nativeRemoteVideoReady, nativeVideoSurfaceReady,
  connectionError, accepting,
  isVideo, isNativeTencent, isIncoming, isActive, isMinimized, statusText,
} = storeToRefs(callStore)
const hasValidCallContext = computed(() => Boolean(
  (isActive.value || status.value === 'ended')
  && ['incoming', 'outgoing'].includes(direction.value)
  && peer.value?.userID
))
const hasMediaRoom = computed(() => Boolean(
  room.value || nativeMediaConnected.value || (isVideo.value && ['calling', 'connecting', 'connected', 'reconnecting'].includes(status.value))
))
const usesNativeVideoControls = computed(() => isVideo.value && isNativeTencent.value && hasMediaRoom.value)
const isOutgoingPending = computed(() => direction.value === 'outgoing' && ['connecting', 'calling', 'connection_failed'].includes(status.value))
const isDialAnimating = computed(() => ['ringing', 'calling', 'connecting'].includes(status.value))
const supportsCallMinimize = computed(() => {
  // #ifdef APP-PLUS
  try {
    const platform = String(uni.getSystemInfoSync().platform || '').toLowerCase()
    return isNativeTencent.value && (platform === 'android' || platform === 'ios')
  } catch {}
  // #endif
  return false
})
const invalidExitStarted = ref(false)
let invalidExitTimer = null

function isConversationListVisible() {
  const pages = getCurrentPages()
  const currentPage = pages[pages.length - 1]
  return currentPage?.route === 'pages/conversation/list/index'
}

function forceH5ConversationRoute() {
  // #ifdef H5
  if (isConversationListVisible()) return
  const targetHash = '#/pages/conversation/list/index'
  const targetURL = `${window.location.pathname}${window.location.search}${targetHash}`
  window.location.replace(targetURL)
  // #endif
}

function returnToConversations() {
  if(props.desktopMode) { desktopEmit('close'); return }
  if (hasValidCallContext.value) return
  if (invalidExitTimer) {
    clearTimeout(invalidExitTimer)
    invalidExitTimer = null
  }

  const target = '/pages/conversation/list/index'
  const hardFallback = () => {
    uni.reLaunch({
      url: target,
      fail: forceH5ConversationRoute,
    })
    setTimeout(showAppTabBarAfterNavigation, 80)
  }

  uni.switchTab({
    url: target,
    fail: hardFallback,
  })
  setTimeout(showAppTabBarAfterNavigation, 80)

  // H5 may report a successful tab switch without changing a directly entered hash.
  // #ifdef H5
  window.setTimeout(forceH5ConversationRoute, 700)
  // #endif
}

function leaveInvalidCallPage() {
  if (hasValidCallContext.value) return false
  if(props.desktopMode) return true
  if (!invalidExitStarted.value) {
    invalidExitStarted.value = true
    uni.showToast({ title: '当前没有进行中的通话', icon: 'none' })
    invalidExitTimer = setTimeout(returnToConversations, 900)
  }
  return true
}

onShow(() => {
  hideCallTabBar()
  leaveInvalidCallPage()
})

onMounted(async () => {
  if (leaveInvalidCallPage()) return
  await hideCallTabBar()
  await nextTick()
  const restoringFromMini = isMinimized.value
  if (isMinimized.value) {
    // A route opened while a stale mini state exists must not leave a blank
    // page behind the global native bubble.
    restoreCall()
  }
  if (isNativeTencent.value) {
    if (restoringFromMini) callStore.restoreNativeVideoLayer()
    else callStore.refreshNativeVideoLayer()
  }
  bindVideoElements()
})

watch([isNativeTencent, room], async () => {
  await nextTick()
  if (isNativeTencent.value) callStore.refreshNativeVideoLayer()
})

watch([isVideo, status, room], ([videoEnabled, nextStatus]) => {
  if (!videoEnabled || nextStatus !== 'connected') remoteVideoReady.value = false
  if (videoEnabled && nextStatus === 'connected') scheduleControlsHide()
  else showControlsWithoutTimer()
  nextTick(bindVideoElements)
})

watch([room, isVideo], () => {
  if (!isVideo.value || !room.value) return
  pollRemoteVideoReady()
})

watch(isMinimized, async (minimized) => {
  if (!supportsCallMinimize.value) return
  await nextTick()
  if (!minimized && isNativeTencent.value) callStore.restoreNativeVideoLayer()
})

onUnmounted(() => {
  if (invalidExitTimer) clearTimeout(invalidExitTimer)
  clearControlsTimer()
  remoteVideoReady.value = false
  callStore.bindVideoElements(null, null)
})

function hideCallTabBar() {
  // #ifdef APP-PLUS
  return new Promise((resolve) => {
    if (typeof uni.hideTabBar !== 'function') {
      resolve()
      return
    }
    uni.hideTabBar({ animation: false, complete: resolve })
  })
  // #endif
  // #ifndef APP-PLUS
  return Promise.resolve()
  // #endif
}

function showAppTabBarAfterNavigation() {
  // #ifdef APP-PLUS
  if (typeof uni.showTabBar === 'function') uni.showTabBar({ animation: false })
  // #endif
}

onBackPress(() => {
  if (status.value === 'idle' || status.value === 'ended') return false
  if (supportsCallMinimize.value) {
    if (isMinimized.value) {
      restoreCall()
      return true
    }
    if (status.value !== 'ringing' && minimizeCall()) return true
  }
  callStore.hangup()
  return true
})

function getVideoContainer(id) {
  const container = document.getElementById(id)
  return container instanceof HTMLElement ? container : null
}

function bindVideoElements(retries = 40) {
  if (isNativeTencent.value) return
  if (typeof document === 'undefined') return
  const localVideo = getVideoContainer('local-call-video')
  const remoteVideo = getVideoContainer('remote-call-video')
  if ((!localVideo || !remoteVideo) && retries > 0) {
    setTimeout(() => bindVideoElements(retries - 1), 100)
    return
  }
  callStore.bindVideoElements(localVideo, remoteVideo)
  pollRemoteVideoReady()
}

function pollRemoteVideoReady(retries = 80) {
  if (isNativeTencent.value) {
    remoteVideoReady.value = status.value === 'connected'
    return
  }
  if (typeof document === 'undefined' || !isVideo.value || !room.value) return
  const video = document.querySelector('#remote-call-video video')
  remoteVideoReady.value = Boolean(video?.readyState >= 2 && (video.srcObject?.getVideoTracks?.().length || 0) > 0)
  if (!remoteVideoReady.value && retries > 0) setTimeout(() => pollRemoteVideoReady(retries - 1), 100)
}

async function acceptIncoming() {
  const acceptPromise = callStore.acceptIncoming()
  await callStore.unlockAudioPlayback()
  await acceptPromise
  await nextTick()
  await callStore.unlockAudioPlayback()
}
function unlockAudioPlayback() { return callStore.unlockAudioPlayback() }
function retryConnection() { return callStore.retryConnection() }
function rejectIncoming() { return callStore.rejectIncoming() }
function hangup() { return callStore.hangup() }
async function requestDesktopClose() { if(!isActive.value) { desktopEmit('close'); return } const result = await uni.showModal({title:'结束通话',content:'确定结束当前通话？',confirmText:'结束通话'}); if(result.confirm) await hangup() }
watch(status, value => { if(props.desktopMode && value === 'ended') desktopEmit('close') })
function toggleMute() { callStore.toggleMute() }
function toggleSpeaker() { callStore.toggleSpeaker() }
function toggleCamera() { callStore.toggleCamera() }
function switchCamera() { callStore.switchCamera() }
function switchToAudio() { callStore.switchToAudio() }
function minimizeCall() { callStore.minimizeCall() }
function restoreCall() { callStore.restoreCall() }
function toggleVideoLayout() {
  if (status.value !== 'connected') return
  localVideoPrimary.value = !localVideoPrimary.value
  if (isNativeTencent.value) callStore.setVideoLayoutPrimary(localVideoPrimary.value)
  scheduleControlsHide()
}
function handleVideoSurfaceTap(isThumbnail) {
  if (isThumbnail) toggleVideoLayout()
  else showVideoControls()
}
function clearControlsTimer() {
  if (controlsTimer) clearTimeout(controlsTimer)
  controlsTimer = null
}
function showControlsWithoutTimer() {
  clearControlsTimer()
  controlsVisible.value = true
  moreActionsVisible.value = false
}
function scheduleControlsHide() {
  clearControlsTimer()
  controlsVisible.value = true
  if(props.desktopMode) return
  controlsTimer = setTimeout(() => {
    controlsTimer = null
    controlsVisible.value = false
    moreActionsVisible.value = false
  }, 3000)
}
function showVideoControls() {
  if (!isVideo.value || status.value !== 'connected') return
  scheduleControlsHide()
}
function toggleMoreActions() {
  moreActionsVisible.value = !moreActionsVisible.value
  if (moreActionsVisible.value) clearControlsTimer()
  else scheduleControlsHide()
}
async function runMoreAction(action) {
  await action()
  moreActionsVisible.value = false
  scheduleControlsHide()
}

function forwardNativeMediaEvent(event) {
  console.log('[Call] native media event:', event?.type || '', event?.data || {})
  callStore.handleNativeMediaEvent(event)
  if (event?.type === 'remote-video') remoteVideoReady.value = Boolean(event.data?.available)
}

defineExpose({ onNativeMediaEvent: forwardNativeMediaEvent, requestDesktopClose })
</script>

<!-- #ifdef APP-PLUS -->
<script>
import { useCallStore as useNativeMediaCallStore } from '../../store/call.js'

export default {
  methods: {
    // renderjs callMethod resolves Options API methods reliably on App WebViews.
    onNativeMediaEvent(event) {
      console.log('[Call] native media bridge:', event?.type || '', event?.data || {})
      useNativeMediaCallStore().handleNativeMediaEvent(event)
    },
  },
}
</script>

<script module="nativeMedia" lang="renderjs">
import {
  ConnectionQuality,
  Room,
  RoomEvent,
  Track,
  VideoPresets,
} from 'livekit-client'

export default {
  data() {
    return {
      mediaRoom: null,
      currentCommandID: 0,
      remoteAudioElements: [],
      facingMode: 'user',
      manuallyDisconnecting: false,
      disposed: false,
    }
  },
  beforeDestroy() {
    this.disposed = true
    this.restoreNativeVideoPageStack()
    this.disconnectRoom(false)
  },
  mounted() {
    this.disposed = false
    this.syncNativeVideoPageStack()
  },
  methods: {
    syncNativeVideoPageStack(retries = 20) {
      if (this.disposed) return
      const callPage = document.querySelector('.call-page.native-tencent-video')
      if (!callPage) {
        if (retries > 0) setTimeout(() => this.syncNativeVideoPageStack(retries - 1), 50)
        return
      }
      if (!callPage.classList.contains('native-video-stack-active')) {
        this.restoreNativeVideoPageStack()
        if (retries > 0) setTimeout(() => this.syncNativeVideoPageStack(retries - 1), 50)
        return
      }
      const pages = [...document.querySelectorAll('uni-page')]
      const currentPage = callPage.closest('uni-page') || pages[pages.length - 1]
      document.documentElement.classList.add('native-trtc-active')
      pages.forEach((page) => {
        page.classList.toggle('native-trtc-covered-page', page !== currentPage)
      })
    },

    restoreNativeVideoPageStack() {
      document.documentElement.classList.remove('native-trtc-active')
      document.querySelectorAll('.native-trtc-covered-page').forEach((page) => {
        page.classList.remove('native-trtc-covered-page')
      })
    },

    async onCommand(command) {
      if (this.disposed || !command?.id || command.id === this.currentCommandID) return
      this.currentCommandID = command.id
      const payload = command.payload || {}
      try {
        if (command.action === 'connect') await this.connectRoom(payload)
        else if (command.action === 'sync-page-stack') this.syncNativeVideoPageStack()
        else if (command.action === 'disconnect') {
          this.restoreNativeVideoPageStack()
          this.disconnectRoom()
        }
        else if (command.action === 'microphone') await this.setMicrophone(payload.enabled)
        else if (command.action === 'camera') await this.setCamera(payload.enabled)
        else if (command.action === 'hold') await this.setHeld(payload)
        else if (command.action === 'switch-camera') await this.switchCamera()
        else if (command.action === 'unlock-audio') await this.unlockAudio()
        else if (command.action === 'speaker') await this.unlockAudio()
      } catch (error) {
        this.emit('error', { message: this.describeError(error) })
      }
    },

    async connectRoom(payload) {
      this.disconnectRoom(false)
      if (!payload.serverURL || !payload.token) throw new Error('通话连接参数不完整')
      this.manuallyDisconnecting = false
      this.facingMode = payload.facingMode === 'environment' ? 'environment' : 'user'
      const room = new Room({
        adaptiveStream: true,
        dynacast: true,
        videoCaptureDefaults: {
          resolution: VideoPresets.h540.resolution,
          frameRate: 24,
          facingMode: this.facingMode,
        },
        publishDefaults: {
          simulcast: true,
          videoSimulcastLayers: [VideoPresets.h180, VideoPresets.h360],
        },
      })
      this.mediaRoom = room
      const commandID = this.currentCommandID
      let roomReadyEmitted = false
      let resolveRoomConnected = null
      const roomConnected = new Promise((resolve) => {
        resolveRoomConnected = resolve
      })
      const emitRoomReady = () => {
        if (roomReadyEmitted || this.currentCommandID !== commandID || !this.mediaRoom) return
        roomReadyEmitted = true
        this.emit('room-ready', {
          microphoneEnabled: false,
          cameraEnabled: false,
        })
        if (resolveRoomConnected) resolveRoomConnected()
        resolveRoomConnected = null
      }
      room.on(RoomEvent.Connected, emitRoomReady)
      room.on(RoomEvent.ParticipantConnected, () => this.emit('participant-connected'))
      room.on(RoomEvent.TrackSubscribed, (track) => this.attachRemoteTrack(track))
      room.on(RoomEvent.TrackUnsubscribed, (track) => this.detachRemoteTrack(track))
      room.on(RoomEvent.LocalTrackPublished, (publication) => {
        if (publication.track) this.attachLocalTrack(publication.track)
      })
      room.on(RoomEvent.ConnectionQualityChanged, (quality, participant) => {
        if (participant === room.localParticipant) this.emit('quality', { quality: String(quality || '') })
      })
      room.on(RoomEvent.Reconnecting, () => this.emit('reconnecting'))
      room.on(RoomEvent.Reconnected, () => this.emit('reconnected'))
      room.on(RoomEvent.Disconnected, () => {
        if (this.mediaRoom === room && !this.manuallyDisconnecting) this.emit('disconnected')
      })
      if (RoomEvent.AudioPlaybackStatusChanged) {
        room.on(RoomEvent.AudioPlaybackStatusChanged, () => {
          if (!room.canPlaybackAudio) this.emit('audio-playback-blocked', { message: '点击恢复通话声音' })
        })
      }

      const connectPromise = room.connect(payload.serverURL, payload.token, { autoSubscribe: true })
      // LiveKit can emit Connected before its connect promise settles in an
      // Android WebView. Continue media publication from either confirmation.
      await Promise.race([connectPromise, roomConnected])
      if (this.disposed || this.currentCommandID !== commandID || !this.mediaRoom) return
      // Keep the promise-resolution path as an idempotent fallback.
      emitRoomReady()
      // Start both devices independently. Android WebView can leave one SDK
      // publication promise pending, which must not prevent the other device.
      const microphonePromise = payload.microphoneEnabled !== false
        ? this.enableMicrophone(room)
        : Promise.resolve(false)
      const cameraPromise = payload.videoEnabled
        ? this.enableCamera(room)
        : Promise.resolve(false)
      const [microphoneResult, cameraResult] = await Promise.all([microphonePromise, cameraPromise])
      this.attachExistingTracks()
      await this.unlockAudio()
      this.emit('media-state', {
        microphoneEnabled: microphoneResult,
        cameraEnabled: cameraResult,
      })
      if (room.remoteParticipants.size > 0) this.emit('participant-connected')
    },

    async enableMicrophone(room) {
      try {
        await Promise.race([
          room.localParticipant.setMicrophoneEnabled(true),
          this.rejectAfter(8000, '麦克风启动超时'),
        ])
        return true
      } catch (error) {
        this.emit('media-error', { scope: 'microphone', message: this.describeError(error) })
        return false
      }
    },

    async enableCamera(room) {
      try {
        await Promise.race([
          room.localParticipant.setCameraEnabled(true, {
            resolution: VideoPresets.h540.resolution,
            frameRate: 24,
            facingMode: this.facingMode,
          }),
          this.rejectAfter(10000, '摄像头启动超时'),
        ])
        const publication = [...room.localParticipant.videoTrackPublications.values()]
          .find((item) => item.track && !item.isMuted)
        if (!publication?.track) throw new Error('摄像头未生成可发布的视频轨道')
        this.attachLocalTrack(publication.track)
        return true
      } catch (error) {
        this.emit('media-error', { scope: 'camera', message: this.describeError(error) })
        return false
      }
    },

    rejectAfter(milliseconds, message) {
      return new Promise((_, reject) => setTimeout(() => reject(new Error(message)), milliseconds))
    },

    async setMicrophone(enabled) {
      if (!this.mediaRoom) return
      await this.mediaRoom.localParticipant.setMicrophoneEnabled(Boolean(enabled))
      this.emit('media-state', { microphoneEnabled: Boolean(enabled) })
    },

    async setCamera(enabled) {
      if (!this.mediaRoom) return
      await this.mediaRoom.localParticipant.setCameraEnabled(Boolean(enabled), enabled ? {
        resolution: VideoPresets.h540.resolution,
        frameRate: 24,
        facingMode: this.facingMode,
      } : undefined)
      this.attachExistingTracks()
      this.emit('media-state', { cameraEnabled: Boolean(enabled), facingMode: this.facingMode })
    },

    async setHeld(payload = {}) {
      if (!this.mediaRoom) return
      const held = Boolean(payload.held)
      await this.mediaRoom.localParticipant.setMicrophoneEnabled(held ? false : payload.microphoneEnabled !== false)
      if (payload.cameraEnabled || held) {
        await this.mediaRoom.localParticipant.setCameraEnabled(held ? false : Boolean(payload.cameraEnabled), held ? undefined : {
          resolution: VideoPresets.h540.resolution,
          frameRate: 24,
          facingMode: this.facingMode,
        })
      }
      document.querySelectorAll('[data-livekit-remote-audio]').forEach((element) => { element.muted = held })
      this.attachExistingTracks()
      this.emit('media-state', {
        microphoneEnabled: !held && payload.microphoneEnabled !== false,
        cameraEnabled: !held && Boolean(payload.cameraEnabled),
      })
    },

    async switchCamera() {
      if (!this.mediaRoom || !navigator.mediaDevices?.enumerateDevices) return
      const devices = (await navigator.mediaDevices.enumerateDevices()).filter((device) => device.kind === 'videoinput')
      if (devices.length < 2) throw new Error('没有可切换的摄像头')
      const current = this.mediaRoom.getActiveDevice('videoinput')
      const index = devices.findIndex((device) => device.deviceId === current)
      const next = devices[(index + 1) % devices.length]
      const switched = await this.mediaRoom.switchActiveDevice('videoinput', next.deviceId)
      if (!switched) throw new Error('摄像头切换失败')
      this.facingMode = /(back|rear|environment|后置|背面)/i.test(next.label || '') ? 'environment' : 'user'
      this.attachExistingTracks()
      this.emit('media-state', { cameraEnabled: true, facingMode: this.facingMode })
    },

    attachExistingTracks() {
      if (this.disposed || !this.mediaRoom) return
      this.mediaRoom.localParticipant.videoTrackPublications.forEach((publication) => {
        if (publication.track) this.attachLocalTrack(publication.track)
      })
      this.mediaRoom.remoteParticipants.forEach((participant) => {
        participant.trackPublications.forEach((publication) => {
          if (publication.track) this.attachRemoteTrack(publication.track)
        })
      })
    },

    findVideoElement(id) {
      const container = document.getElementById(id)
      if (!container) return null
      if (container instanceof HTMLVideoElement) return container
      let element = container.querySelector('video')
      if (element) return element
      element = document.createElement('video')
      element.autoplay = true
      element.playsInline = true
      element.muted = id === 'local-call-video'
      element.setAttribute('playsinline', '')
      element.setAttribute('webkit-playsinline', '')
      element.dataset.livekitCallMedia = id
      container.appendChild(element)
      return element
    },

    attachLocalTrack(track, retries = 12) {
      if (this.disposed || track.kind !== Track.Kind.Video) return
      const element = this.findVideoElement('local-call-video')
      if (!element && retries > 0) {
        setTimeout(() => this.attachLocalTrack(track, retries - 1), 60)
        return
      }
      if (element) track.attach(element)
    },

    attachRemoteTrack(track, retries = 12) {
      if (this.disposed) return
      if (track.kind === Track.Kind.Video) {
        const element = this.findVideoElement('remote-call-video')
        if (!element && retries > 0) {
          setTimeout(() => this.attachRemoteTrack(track, retries - 1), 60)
          return
        }
        if (element) {
          track.attach(element)
          void element.play().catch(() => null)
          this.emit('remote-video', { available: true })
        }
        return
      }
      if (track.kind !== Track.Kind.Audio) return
      const element = track.attach()
      if (!element) return
      element.autoplay = true
      element.playsInline = true
      element.muted = false
      element.style.display = 'none'
      document.body.appendChild(element)
      this.remoteAudioElements.push(element)
      void element.play().catch(() => this.emit('audio-playback-blocked', { message: '点击恢复通话声音' }))
      this.emit('remote-audio', { available: true })
    },

    detachRemoteTrack(track) {
      const elements = track?.detach?.() || []
      elements.forEach((element) => {
        const index = this.remoteAudioElements.indexOf(element)
        if (index >= 0) this.remoteAudioElements.splice(index, 1)
        element.remove?.()
      })
      if (track?.kind === Track.Kind.Video) this.emit('remote-video', { available: false })
      if (track?.kind === Track.Kind.Audio) this.emit('remote-audio', { available: this.remoteAudioElements.length > 0 })
    },

    async unlockAudio() {
      if (typeof this.mediaRoom?.startAudio === 'function') await this.mediaRoom.startAudio()
      await Promise.all(this.remoteAudioElements.map((element) => element.play().catch(() => null)))
    },

    disconnectRoom(emitState = true) {
      this.manuallyDisconnecting = true
      if (this.mediaRoom) {
        try { this.mediaRoom.disconnect() } catch {}
      }
      this.mediaRoom = null
      this.remoteAudioElements.splice(0).forEach((element) => {
        try { element.pause() } catch {}
        element.remove?.()
      })
      document.querySelectorAll('[data-livekit-call-media]').forEach((element) => element.remove())
      if (emitState) {
        this.emit('remote-audio', { available: false })
        this.emit('remote-video', { available: false })
      }
    },

    describeError(error) {
      if (error?.name === 'NotAllowedError' || error?.name === 'PermissionDeniedError') return '麦克风或摄像头权限被拒绝'
      if (error?.name === 'NotFoundError') return '未检测到可用的麦克风或摄像头'
      if (error?.name === 'NotReadableError') return '麦克风或摄像头正被其他应用占用'
      return error?.message || '音视频连接失败'
    },

    emit(type, data = {}) {
      if (this.disposed) return false
      const owner = this.$ownerInstance
      if (!owner || typeof owner.callMethod !== 'function') return false
      try {
        owner.callMethod('onNativeMediaEvent', { type, data })
        return true
      } catch {
        return false
      }
    },
  },
}
</script>
<!-- #endif -->

<style scoped>
.invalid-call-page {
  position: fixed;
  inset: 0;
  z-index: 9999;
  display: flex;
  align-items: center;
  justify-content: center;
  min-height: 100vh;
  min-height: 100dvh;
  padding: calc(32px + env(safe-area-inset-top)) 24px calc(32px + env(safe-area-inset-bottom));
  color: #17233d;
  text-align: center;
  box-sizing: border-box;
  background: radial-gradient(circle at 50% 16%, rgba(21, 88, 255, .16), transparent 32%), linear-gradient(180deg, #f8fbff 0%, #eef4ff 100%);
}
.invalid-call-card {
  display: flex;
  flex-direction: column;
  align-items: center;
  width: 100%;
  max-width: 360px;
  padding: 34px 28px 30px;
  border: 1px solid rgba(21, 88, 255, .10);
  border-radius: 28px;
  background: rgba(255, 255, 255, .92);
  box-shadow: 0 24px 70px rgba(42, 73, 137, .14);
  box-sizing: border-box;
}
.invalid-call-logo { width: 122px; }
.invalid-call-icon {
  display: flex;
  align-items: center;
  justify-content: center;
  width: 68px;
  height: 68px;
  margin-top: 28px;
  border-radius: 22px;
  background: #eaf1ff;
}
.invalid-call-icon image { width: 30px; height: 30px; }
.invalid-call-title { margin-top: 22px; font-size: 20px; font-weight: 600; line-height: 1.35; }
.invalid-call-detail { margin-top: 10px; color: #77849b; font-size: 14px; line-height: 1.65; }
.invalid-call-return {
  width: 100%;
  height: 48px;
  margin-top: 26px;
  border: 0;
  border-radius: 14px;
  color: #fff;
  font-size: 16px;
  font-weight: 600;
  line-height: 48px;
  background: #1558ff;
  box-shadow: 0 10px 24px rgba(21, 88, 255, .24);
}
.invalid-call-return::after { border: 0; }
.call-page {
  position: fixed;
  inset: 0;
  z-index: 9999;
  display: flex;
  flex-direction: column;
  align-items: center;
  height: 100vh;
  height: 100dvh;
  padding-top: env(safe-area-inset-top);
  color: #fff;
  overflow: hidden;
  box-sizing: border-box;
  background: radial-gradient(circle at 50% 18%,rgba(59,130,246,.20),transparent 34%),linear-gradient(180deg,#0b1528 0,#091222 52%,#040812 100%) !important;
}
.call-minimize-button { position:absolute; top:calc(14px + env(safe-area-inset-top)); left:16px; z-index:30; display:flex; align-items:center; min-width:132px; height:52px; padding:0 14px 0 10px; border:1px solid rgba(255,255,255,.24); border-radius:18px; color:#fff; font-family:var(--linkx-font-sans); background:linear-gradient(145deg,rgba(20,42,78,.88),rgba(7,19,40,.78)); box-shadow:0 14px 34px rgba(0,0,0,.34),inset 0 1px 0 rgba(255,255,255,.18); box-sizing:border-box; backdrop-filter:blur(18px); -webkit-backdrop-filter:blur(18px); transition:transform .16s ease,background .16s ease,box-shadow .16s ease; }
.call-minimize-button:active { transform:scale(.96); background:linear-gradient(145deg,rgba(28,58,106,.94),rgba(10,27,57,.9)); box-shadow:0 7px 18px rgba(0,0,0,.28),inset 0 1px 0 rgba(255,255,255,.14); }
.call-minimize-icon { position:relative; flex:0 0 34px; width:34px; height:34px; margin-right:10px; border-radius:12px; background:linear-gradient(145deg,#2f75ff,#1558ff); box-shadow:0 7px 16px rgba(21,88,255,.36),inset 0 1px 0 rgba(255,255,255,.3); }
.call-minimize-window { position:absolute; top:8px; left:8px; width:18px; height:13px; border:1.5px solid rgba(255,255,255,.96); border-radius:4px; box-sizing:border-box; }
.call-minimize-chevron { position:absolute; left:13px; bottom:7px; width:8px; height:8px; border-right:1.8px solid #fff; border-bottom:1.8px solid #fff; transform:rotate(45deg); box-sizing:border-box; }
.call-minimize-copy { display:flex; min-width:0; flex-direction:column; align-items:flex-start; }
.call-minimize-label { font-size:13px; font-weight:600; line-height:17px; letter-spacing:.01em; }
.call-minimize-hint { color:rgba(255,255,255,.62); font-size:9px; font-weight:500; line-height:12px; letter-spacing:.04em; }
.call-page.native-tencent-video { background: radial-gradient(circle at 50% 18%,rgba(59,130,246,.20),transparent 34%),linear-gradient(180deg,#0b1528 0,#091222 52%,#040812 100%) !important; }
.call-page.native-tencent-video.native-video-visible { background: transparent !important; }
.call-page.ios-native-tencent-video.native-video-visible { background: radial-gradient(circle at 50% 18%,rgba(59,130,246,.20),transparent 34%),linear-gradient(180deg,#0b1528 0,#091222 52%,#040812 100%) !important; }
.call-page.native-tencent-video::after {
  position: absolute;
  inset: 0;
  z-index: 0;
  background: radial-gradient(circle at 50% 18%,rgba(59,130,246,.20),transparent 34%),linear-gradient(180deg,#0b1528 0,#091222 52%,#040812 100%);
  opacity: 1;
  content: '';
  pointer-events: none;
  transition: opacity .28s ease-out;
}
.call-page.native-tencent-video.native-video-visible::after { opacity: 0; }
.call-page.native-tencent-video.native-video-visible::before { opacity: 0; }
:global(uni-page.native-trtc-covered-page) { visibility: hidden !important; }
:global(html.native-trtc-active),
:global(html.native-trtc-active body),
:global(html.native-trtc-active uni-app),
:global(html.native-trtc-active uni-page),
:global(html.native-trtc-active uni-page-wrapper),
:global(html.native-trtc-active uni-page-body) {
  background: transparent !important;
  background-color: transparent !important;
}
:global(html.native-trtc-active:has(.call-page.ios-native-tencent-video)),
:global(html.native-trtc-active:has(.call-page.ios-native-tencent-video) body),
:global(html.native-trtc-active:has(.call-page.ios-native-tencent-video) uni-app),
:global(html.native-trtc-active:has(.call-page.ios-native-tencent-video) uni-page),
:global(html.native-trtc-active:has(.call-page.ios-native-tencent-video) uni-page-wrapper),
:global(html.native-trtc-active:has(.call-page.ios-native-tencent-video) uni-page-body) {
  background: #050b16 !important;
  background-color: #050b16 !important;
}
:global(html.native-trtc-active uni-page:not(:has(.call-page.native-tencent-video))) { visibility: hidden !important; }
:global(html:has(.call-page.native-tencent-video) uni-page:not(:has(.call-page.native-tencent-video))) { visibility: hidden !important; }
:global(uni-page-body:has(.call-page.native-tencent-video) > :not(.call-page)) { visibility: hidden !important; }
.video-stage { position: absolute; inset: 0; width: 100%; height: 100%; overflow: hidden; }
.native-trtc-video-layer { position: absolute; inset: 0; z-index: 1; width: 100%; height: 100%; }
.native-video-swap-target { position: absolute; z-index: 9; top: calc(20px + env(safe-area-inset-top)); right: 16px; width: 112px; height: 160px; background: rgba(0,0,0,.01); pointer-events: auto; touch-action: manipulation; }
.remote-video,
.local-video { position: absolute; box-sizing: border-box; overflow: hidden; object-fit: cover; background: #040f2f; }
.remote-video :deep(video),
.local-video :deep(video) { width: 100%; height: 100%; display: block; border-radius: inherit; object-fit: cover; background: #040f2f; }
.video-primary { top: 0; right: 0; bottom: 0; left: 0; z-index: 1; width: 100%; height: 100%; border: 0; border-radius: 0; box-shadow: none; }
.video-thumbnail { top: calc(20px + env(safe-area-inset-top)); right: 16px; bottom: auto; left: auto; z-index: 3; width: 112px; height: 160px; border: 1px solid rgba(255,255,255,.24); border-radius: 8px; box-shadow: 0 18px 46px rgba(0,0,0,.3); }
.local-video.mirrored { transform: scaleX(-1); }
.audio-stage { position: relative; margin-top: clamp(92px, 18vh, 156px); margin-top: clamp(92px, 18dvh, 156px); }
.audio-stage::before { position: absolute; inset: -36px; border: 1px solid rgba(137,166,255,.18); border-radius: 50%; box-shadow: 0 0 0 24px rgba(67,111,255,.07),0 0 0 52px rgba(67,111,255,.035); content: ''; animation: call-orbit 5s ease-in-out infinite; }
.call-avatar-shell { position: relative; z-index: 2; border-radius: 50%; animation: avatar-idle 4s ease-in-out infinite; }
.audio-stage.is-dialing .call-avatar-shell { animation: avatar-dial 1.8s ease-in-out infinite; }
.dial-ripples { position: absolute; inset: 0; z-index: 1; border-radius: 50%; pointer-events: none; }
.dial-ripple { position: absolute; inset: -2px; border: 2px solid rgba(125,157,255,.34); border-radius: 50%; opacity: 0; animation: dial-ripple 2.4s cubic-bezier(.18,.62,.3,1) infinite; }
.dial-ripple.ripple-two { animation-delay: .8s; }
.dial-ripple.ripple-three { animation-delay: 1.6s; }
.call-info { position: relative; z-index: 2; display: flex; flex-direction: column; align-items: center; margin-top: 48px; padding: 0 24px; text-align: center; }
.video-stage + .call-info { z-index: 5; margin-top: 54px; }
.video-stage + .call-info.is-dialing { margin-top: clamp(120px, 18vh, 160px); margin-top: clamp(120px, 18dvh, 160px); }
.peer-name { max-width: 82vw; overflow: hidden; font-size: 24px; font-weight: 600; letter-spacing: -.4px; text-overflow: ellipsis; white-space: nowrap; text-shadow: 0 2px 10px rgba(0,0,0,.4); }
.call-status { margin-top: 10px; font-size: 15px; color: rgba(255,255,255,.82); }
.network-tip { margin-top: 8px; color: #f0d68a; font-size: 13px; }
.audio-unlock-banner,
.media-health-banner {
  position: relative;
  z-index: 7;
  display: flex;
  align-items: center;
  color: #fff;
  box-sizing: border-box;
  backdrop-filter: blur(20px) saturate(1.08);
  -webkit-backdrop-filter: blur(20px) saturate(1.08);
}
.audio-unlock-banner {
  width: calc(100% - 40px);
  max-width: 360px;
  min-height: 54px;
  margin: 18px auto 0;
  padding: 10px 12px;
  border: 1px solid rgba(147,174,255,.24);
  border-radius: 18px;
  background: linear-gradient(145deg,rgba(11,28,67,.86),rgba(4,14,40,.78));
  box-shadow: 0 14px 36px rgba(0,0,0,.18);
  cursor: pointer;
}
.audio-unlock-banner:active { transform: translateY(1px); }
.audio-alert-icon { width: 24px; height: 24px; margin-right: 10px; display: block; filter: brightness(0) invert(1); }
.audio-unlock-copy { display: flex; flex: 1; min-width: 0; flex-direction: column; }
.audio-unlock-title { color: var(--im-primary); font-size: 14px; font-weight: 550; letter-spacing: .03em; }
.audio-unlock-detail { margin-top: 3px; color: rgba(255,255,255,.68); font-size: 11px; line-height: 1.35; }
.audio-unlock-action { min-width: 44px; margin-left: 8px; color: var(--im-primary); font-size: 13px; text-align: center; }
.media-health-banner {
  justify-content: center;
  gap: 9px;
  width: max-content;
  max-width: calc(100% - 48px);
  min-height: 34px;
  margin: 12px auto 0;
  padding: 7px 14px;
  border: 0;
  border-radius: 999px;
  color: rgba(236,242,255,.78);
  background: rgba(4,14,40,.58);
  box-shadow: inset 0 0 0 1px rgba(159,182,255,.16),0 8px 24px rgba(0,0,0,.12);
  font-size: 12px;
}
.media-health-banner.has-error { color: #ffd9dc; background: rgba(102,19,28,.68); box-shadow: inset 0 0 0 1px rgba(255,139,147,.28),0 8px 24px rgba(0,0,0,.12); }
.connection-recovery {
  position: relative;
  z-index: 7;
  display: flex;
  width: calc(100% - 40px);
  max-width: 360px;
  margin: 14px auto 0;
  padding: 12px;
  align-items: center;
  gap: 12px;
  border: 1px solid rgba(255,139,147,.28);
  border-radius: 18px;
  background: rgba(64,16,30,.78);
  box-sizing: border-box;
  backdrop-filter: blur(18px);
  -webkit-backdrop-filter: blur(18px);
}
.connection-recovery-copy { flex: 1; min-width: 0; color: #ffe4e7; font-size: 13px; line-height: 1.45; }
.connection-retry-button {
  flex: none;
  min-width: 88px;
  height: 38px;
  margin: 0;
  padding: 0 14px;
  border: 0;
  border-radius: 12px;
  color: #fff;
  background: rgba(58,103,224,.92);
  font-size: 13px;
  line-height: 38px;
}
.connection-retry-button::after { display: none; }
.connection-retry-button[disabled] { opacity: .55; }
.call-overlay { transition: opacity .2s ease, transform .2s ease; }
.more-actions {
  position: absolute;
  z-index: 8;
  right: 16px;
  bottom: calc(130px + env(safe-area-inset-bottom));
  left: 16px;
  display: grid;
  gap: 8px;
  padding: 10px;
  border: 1px solid rgba(158,180,255,.2);
  border-radius: 18px;
  background: rgba(4,14,40,.82);
  box-shadow: 0 18px 48px rgba(0,0,0,.28);
  backdrop-filter: blur(20px);
  -webkit-backdrop-filter: blur(20px);
}
.more-action {
  min-height: 44px;
  margin: 0;
  border: 0;
  border-radius: 12px;
  color: #fff;
  background: rgba(255,255,255,.08);
  font-size: 14px;
  line-height: 44px;
}
.more-action::after { display: none; }
.media-health-pulse { width: 8px; height: 8px; border-radius: 50%; background: var(--im-primary); box-shadow: 0 0 0 5px rgba(0,245,84,.12); animation: media-pulse 1.2s ease-in-out infinite; }
@keyframes media-pulse { 50% { opacity: .35; transform: scale(.82); } }
.incoming-actions,
.call-controls { position: absolute; z-index: 6; right: 16px; bottom: calc(28px + env(safe-area-inset-bottom)); left: 16px; display: flex; justify-content: space-around; align-items: flex-end; flex-wrap: wrap; gap: 18px 10px; }
.outgoing-cancel { position:absolute; z-index:8; bottom:calc(32px + env(safe-area-inset-bottom)); left:50%; display:flex; min-width:96px; align-items:center; flex-direction:column; transform:translateX(-50%); }
.outgoing-cancel .action-icon { width:64px; height:64px; background:linear-gradient(145deg,#f43f5e,#dc2626); box-shadow:0 16px 36px rgba(225,29,72,.42),0 0 0 4px rgba(244,63,94,.14); }
.outgoing-cancel .action-label { margin-top:8px; color:#fff; font-size:14px; font-weight:600; text-shadow:0 1px 4px rgba(0,0,0,.34); }
.call-controls { justify-content: center; }
.call-page.is-video-call .call-controls { justify-content:space-between; gap:18px 2px; }
.call-page.is-video-call .call-controls .round-action { min-width:56px; }
.round-action { display: flex; flex-direction: column; align-items: center; min-width: 68px; min-height: 84px; }
.action-icon { display:flex; align-items:center; justify-content:center; width:56px; height:56px; border:1px solid rgba(255,255,255,.10)!important; border-radius:50%; color:#fff!important; background:rgba(255,255,255,.15)!important; box-shadow:0 12px 32px rgba(0,0,0,.22); backdrop-filter:blur(18px); -webkit-backdrop-filter:blur(18px); transition:transform .16s ease,background .16s ease; box-sizing:border-box; font-size:28px; }
.round-action:active .action-icon { transform: scale(.9); }
.round-action.disabled { pointer-events: none; opacity: .6; }
.action-label { margin-top: 8px; color: rgba(255,255,255,.92); font-size: 12px; white-space: nowrap; }
.reject .action-icon { border-color:rgba(255,45,85,.30)!important; background:#ff2d55!important; box-shadow:0 14px 34px rgba(225,29,72,.34); }
.accept .action-icon { border-color:rgba(52,211,153,.28)!important; background:#10b981!important; box-shadow:0 14px 34px rgba(5,150,105,.28); }
.control.active .action-icon { color: #fff!important; border-color: rgba(137,166,255,.50)!important; background: rgba(42,80,190,.68)!important; box-shadow: inset 0 0 0 1px rgba(255,255,255,.08),0 12px 32px rgba(0,0,0,.22); }
.call-semantic-icon { width: 25px; height: 25px; display: block; filter: brightness(0) invert(1); }
.call-action-icon { width: 27px; height: 27px; display: block; filter: brightness(0) invert(1); }
.hangup-icon { transform: rotate(135deg); }
.call-semantic-icon.off { opacity: .55; }
.control.active .call-semantic-icon { filter: brightness(0) invert(1); }
.call-page.is-audio-call .call-controls { right:auto; bottom:calc(52px + max(env(safe-area-inset-bottom), 18px)); left:50%; width:max-content; display:grid; grid-template-columns:72px 72px; grid-template-rows:auto auto; column-gap:64px; row-gap:18px; align-items:start; justify-items:center; transform:translateX(-50%); }
.call-page.is-audio-call .call-controls .round-action { min-width:72px; min-height:80px; }
.call-page.is-audio-call .call-controls .action-icon { width:60px; height:60px; }
.call-page.is-audio-call .call-controls .round-action:nth-child(1) { grid-column:1; grid-row:1; }
.call-page.is-audio-call .call-controls .round-action:nth-child(2) { grid-column:1 / 3; grid-row:2; min-height:72px; }
.call-page.is-audio-call .call-controls .round-action:nth-child(3) { grid-column:2; grid-row:1; }
.call-page.is-audio-call .call-controls .reject .action-icon { width:68px; height:68px; box-shadow:0 16px 36px rgba(225,29,72,.46),0 0 0 4px rgba(244,63,94,.16); }
.call-page.is-audio-call .call-controls .action-label { margin-top:8px; color:#e2e8f0; font-size:14px; font-weight:500; }
.call-page.is-audio-call .call-controls .reject .action-label { display:none; }
.call-page.is-audio-call .call-controls .control.active .action-icon { border-color:#fff!important; color:#0f172a!important; background:#fff!important; box-shadow:0 12px 28px rgba(0,0,0,.22); }
.call-page.is-audio-call .call-controls .control.active .call-semantic-icon { filter:none; }
@media (orientation: landscape) and (max-height: 500px) {
  .audio-stage { margin-top: 44px; transform: scale(.72); }
  .call-info { margin-top: 12px; }
  .video-stage + .call-info { margin-top: 18px; }
  .video-stage + .call-info.is-dialing { margin-top: 46px; }
  .peer-name { font-size: 20px; }
  .incoming-actions,
  .call-controls { right: 12px; bottom: calc(10px + env(safe-area-inset-bottom)); left: 12px; gap: 10px 6px; }
  .round-action { min-width: 62px; min-height: 72px; }
  .action-icon { width: 52px; height: 52px; border-radius: 18px; }
  .action-label { margin-top: 4px; font-size: 11px; }
  .call-page.is-audio-call .call-controls { bottom:calc(22px + max(env(safe-area-inset-bottom), 10px)); grid-template-columns:64px 64px; column-gap:42px; row-gap:6px; }
  .call-page.is-audio-call .call-controls .round-action { min-width:64px; min-height:66px; }
  .call-page.is-audio-call .call-controls .action-icon { width:52px; height:52px; }
  .call-page.is-audio-call .call-controls .reject .action-icon { width:58px; height:58px; }
  .video-thumbnail { top: calc(10px + env(safe-area-inset-top)); width: 96px; height: 132px; }
  .more-actions { top: calc(10px + env(safe-area-inset-top)); right: 132px; bottom: auto; left: auto; width: 190px; }
}
@keyframes call-orbit { 50% { transform: scale(1.05); opacity: .7; } }
@keyframes avatar-idle { 50% { transform: translateY(-2px); } }
@keyframes avatar-dial { 50% { transform: scale(1.035); filter: brightness(1.06); } }
@keyframes dial-ripple {
  0% { opacity: 0; transform: scale(.92); }
  16% { opacity: .72; }
  100% { opacity: 0; transform: scale(2.05); }
}

/* LINKX call identity */
.call-brand { position: absolute; top: calc(max(env(safe-area-inset-top), 18px) + 28px); left: 50%; z-index: 20; width: 142px; opacity: .9; filter: brightness(0) invert(1); transform: translateX(-50%); pointer-events: none; }
.call-page::before { position: absolute; inset: 0; z-index: 0; background: radial-gradient(circle at 50% 18%, rgba(69,126,255,.22), transparent 32%), linear-gradient(155deg, rgba(10,45,156,.18), transparent 58%); content: ''; pointer-events: none; }
.call-page > .video-stage { position: absolute; }
@media (orientation: landscape) and (max-height: 500px) { .call-brand { top: 10px; left: 18px; width: 110px; opacity: 1; transform: none; } }
/* Embedded PC calls use the workspace bounds, never the mobile viewport. */
.call-page.desktop-call { position:relative; inset:auto; flex:1; width:100%; height:100%; min-width:0; min-height:0; max-width:none; margin:0; overflow:hidden; background:#0c1728; }
.desktop-call .call-brand { left:28px; top:24px; width:110px; max-width:110px; transform:none; }
.desktop-call .call-info { position:absolute; top:calc(17% + 166px); left:50%; width:80%; margin:0; padding:0; transform:translateX(-50%); text-align:center; }
.desktop-call .call-info.is-dialing { margin:0; }
.desktop-call .peer-name { max-width:100%; font-size:26px; line-height:1.4; }
.desktop-call .call-status { font-size:14px; margin-top:8px; }
.desktop-call .audio-stage { position:absolute; top:17%; left:50%; width:150px; height:150px; margin:0; transform:translateX(-50%); display:flex; align-items:center; justify-content:center; }
.desktop-call .call-avatar-shell { width:110px; height:110px; }
.desktop-call .call-avatar-shell :deep(.my-avatar) { width:110px!important; height:110px!important; }
.call-page.desktop-call .call-controls { position:absolute; left:50%; right:auto; bottom:30px; top:auto; transform:translateX(-50%); width:max-content; min-width:420px; max-width:calc(100% - 32px); padding:16px 22px; border-radius:12px; background:#1d2c42; display:flex; flex-wrap:nowrap; gap:24px; align-items:center; justify-content:center; }
.call-page.desktop-call .call-controls .round-action { flex:none; width:58px; min-width:58px; min-height:76px; margin:0; }
.call-page.desktop-call .call-controls .action-icon,
.call-page.desktop-call .call-controls .reject .action-icon { width:44px; height:44px; min-width:44px; min-height:44px; margin:0 auto 7px; }
.call-page.desktop-call .call-controls .action-label { font-size:12px; white-space:nowrap; }
.call-page.desktop-call .call-controls .reject .action-label { display:block; }
.desktop-call .call-action-icon, .desktop-call .call-semantic-icon { width:22px; height:22px; }
.desktop-call .incoming-actions { bottom:42px; gap:70px; }
.desktop-call .audio-unlock-banner, .desktop-call .media-health-banner, .desktop-call .connection-recovery { position:absolute; bottom:150px; top:auto; max-width:min(480px, calc(100% - 48px)); margin:0; left:50%; transform:translateX(-50%); font-size:13px; }
.desktop-call .video-stage { inset:0 0 120px; height:auto; }
.desktop-call.is-video-call .call-info { top:24px; left:160px; right:230px; transform:none; width:auto; max-width:none; align-items:flex-start; text-align:left; }
.desktop-call.is-video-call .peer-name { font-size:18px; }
.desktop-call.is-video-call .call-status { font-size:13px; }
.desktop-call .video-thumbnail { right:24px; top:72px; width:180px; height:120px; border-radius:8px; }
.desktop-call .more-actions { bottom:140px; right:24px; left:auto; background:#fff; border:1px solid #e5eaf1; border-radius:8px; min-width:180px; }
.desktop-call .more-action { font-size:13px; min-height:38px; color:#14213a; }
.invalid-call-page.desktop-call { height:100%; min-height:0; flex:1; background:#f7f9fc; }
.desktop-call :deep(button) { cursor:pointer; }
@media (max-height: 580px) {
  .desktop-call .audio-stage { top:64px; width:90px; height:90px; }
  .desktop-call .call-avatar-shell { width:72px; height:72px; }
  .desktop-call .call-avatar-shell :deep(.my-avatar) { width:72px!important; height:72px!important; }
  .desktop-call.is-audio-call .call-info { top:166px; }
  .desktop-call.is-audio-call .peer-name { font-size:20px; }
}
</style>
