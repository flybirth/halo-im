<template>
  <view class="watch-page" :class="{ 'desktop-live-watch': desktopMode }">
    <NavBar v-if="!desktopMode" title="LINKX 直播" back-label="返回" />
    <view class="watch-content">
      <text class="watch-brand">LINKX LIVE</text>
      <view class="watch-heading">
        <view class="watch-heading-copy">
          <text class="watch-title">{{ title || '直播' }}</text>
          <text class="watch-id" @click="copyLiveId">{{ streamId || '—' }} · 点击复制</text>
        </view>
        <text class="watch-status" :class="'status-' + statusTone">{{ statusLabel }}</text>
      </view>
      <view id="live-player-shell" class="player-shell">
        <template v-if="useLebPlayer">
        <view id="live-player" class="player"></view>
        <view v-show="cameraOn" id="live-cohost-local" class="cohost-local"></view>
        <view v-if="playing && liveStatus === 'live'" class="live-badge"><view class="live-badge-dot"></view>LIVE</view>
        <view v-if="needsPlaybackGesture" class="player-overlay">
          <text class="overlay-title">需要您点击后才能出声</text>
          <text class="overlay-copy">浏览器限制了自动播放带声音的直播。</text>
          <button class="retry-button" @click="resumePlayback">点击播放</button>
        </view>
        <view v-else-if="loading" class="player-overlay">
          <view class="overlay-pulse"></view>
          <text class="overlay-title">正在连接直播</text>
          <text class="overlay-copy">主播出画大约 1～2 秒</text>
        </view>
        <view v-else-if="error" class="player-overlay error">
          <text class="overlay-title">暂时无法播放</text>
          <text class="overlay-copy">{{ error }}</text>
          <button class="retry-button" :disabled="refreshing" @click="retry">{{ refreshing ? '重试中…' : '重新连接' }}</button>
        </view>
        <view v-else-if="ended" class="player-overlay">
          <text class="overlay-title">直播已结束</text>
          <text class="overlay-copy">可以返回直播中心看其他场次</text>
          <button class="center-button" @click="openLiveCenter">返回直播中心</button>
        </view>
        <view v-else-if="!playing" class="player-overlay">
          <text class="overlay-title">{{ waitingTitle }}</text>
          <text class="overlay-copy">{{ waitingCopy }}</text>
          <button class="retry-button" :disabled="refreshing" @click="retry">刷新状态</button>
        </view>
        <button v-if="playing || fullscreenActive" class="fullscreen-button" @click="toggleFullscreen">{{ fullscreenActive ? '退出全屏' : '全屏' }}</button>
        </template>
        <!-- #ifdef APP-PLUS -->
        <view
          v-show="!useLebPlayer"
          id="live-app-render"
          class="player app-player"
          :prop="appPlaybackUrl"
          :change:prop="appLive.play"
        ></view>
        <!-- #endif -->
      </view>
      <!-- #ifdef APP-PLUS -->
      <view v-if="!useLebPlayer && loading" class="state">正在连接直播…</view>
      <view v-else-if="!useLebPlayer && error" class="state error"><text>{{ error }}</text><button class="retry-button" :disabled="refreshing" @click="retry">{{ refreshing ? '重试中…' : '重新连接' }}</button></view>
      <view v-else-if="!useLebPlayer && ended" class="state"><text>直播已结束</text><button class="center-button" @click="openLiveCenter">返回直播中心</button></view>
      <view v-else-if="!useLebPlayer && !playing" class="state"><text>直播尚未开始</text><text class="state-subtitle">主播开始后会自动连接，也可以稍后重试。</text><button class="retry-button" :disabled="refreshing" @click="retry">刷新状态</button></view>
      <!-- #endif -->
      <view class="watch-side">
        <view v-if="!isDesktop" class="viewer-info">
          <view class="viewer-info-icon">▶</view>
          <view>
            <text class="viewer-info-title">手机端可看、可聊</text>
            <text class="viewer-info-copy">连麦和投屏请用电脑浏览器打开同一场直播。</text>
          </view>
        </view>
        <view v-if="isDesktop && canCohost && crewReady" class="mic-panel">
          <view class="mic-heading">
            <text class="chat-title">连麦与投屏</text>
            <text class="cohost-chip" :class="'chip-' + (micJoined ? 'active' : cohostStatus)">{{ cohostChipLabel }}</text>
          </view>
          <text class="mic-hint">{{ interactionHint }}</text>
          <view class="mic-actions">
            <button class="mic-button" :disabled="micBusy" @click="toggleMic">{{ cohostActionLabel }}</button>
            <button v-if="cohostStatus === 'approved'" class="action-secondary" :disabled="micBusy" @click="leaveMic">取消连麦</button>
            <template v-if="micJoined">
              <button class="action-secondary" :disabled="micBusy" @click="toggleMicMute">{{ micMuted ? '开启麦克风' : '关闭麦克风' }}</button>
              <button class="action-secondary" :disabled="cameraBusy || screenStatus === 'pending'" @click="toggleGuestCamera">{{ cameraButtonLabel }}</button>
              <button class="action-secondary" :disabled="screenBusy || !pictureAllowed" @click="toggleGuestScreen">{{ screenBusy ? '处理中…' : screenSharing ? '停止投屏' : '开始投屏' }}</button>
            </template>
          </view>
          <text v-if="micJoined" class="mic-hint">要上画面先申请。控场同意后，才能开摄像头或投屏。同一时间只有一个人。</text>
          <text v-if="micJoined && (screenStatus === 'approved' || screenSharing)" class="mic-hint">分享内容窗口或其他标签页，不要选择直播观看页。</text>
          <view v-show="screenSharing" id="live-guest-screen" class="guest-screen-preview"></view>
        </view>
        <DesktopDiscussion v-if="desktopMode && streamId" class="desktop-watch-discussion" title="直播讨论" :messages="chatMessages" :context-key="desktopOwner + ':' + streamId" :active="desktopActive" :disabled="liveStatus !== 'live'" :loading="chatLoading" :send="sendDesktopDiscussion" />
        <view v-if="streamId && !desktopMode" class="chat-card">
          <view class="chat-heading">
            <view>
              <text class="chat-title">直播互动</text>
              <text class="chat-subtitle">{{ liveStatus === 'live' ? '边看边聊，和主播实时交流' : '本场互动记录' }}</text>
            </view>
            <text class="chat-count">{{ chatMessages.length }}</text>
          </view>
          <scroll-view scroll-y class="chat-list" :scroll-into-view="chatScrollTarget">
            <view v-if="!chatMessages.length" class="chat-empty">{{ chatEmptyText }}</view>
            <view v-for="item in chatMessages" :id="`live-chat-${item.id}`" :key="item.id" class="chat-row" :class="{ mine: item.self }">
              <view class="chat-avatar">{{ item.userName.slice(0, 1) }}</view>
              <view class="chat-bubble"><text class="chat-author">{{ item.self ? '我' : item.userName }}</text><text class="chat-text">{{ item.text }}</text><text class="chat-time">{{ item.time }}</text></view>
            </view>
            <view id="live-chat-bottom" style="height:1px"></view>
          </scroll-view>
          <view v-if="liveStatus === 'live'" class="chat-composer">
            <input v-model="chatDraft" class="chat-input" maxlength="500" confirm-type="send" placeholder="说点什么…" @confirm="sendChat" />
            <button class="chat-send" :disabled="chatSending || !chatDraft.trim()" @click="sendChat">{{ chatSending ? '发送中…' : '发送' }}</button>
          </view>
        </view>
      </view>
      <view v-if="streamId" class="watch-actions">
        <button class="action-primary" :disabled="!streamId" @click="shareLive">分享给好友/群</button>
        <button class="action-secondary" @click="copyLiveId">复制直播 ID</button>
      </view>
    </view>
  </view>
</template>

<script setup>
import { onLoad, onUnload } from '@dcloudio/uni-app'
import { computed, nextTick, onMounted, onUnmounted, ref } from 'vue'
import NavBar from '@/components/NavBar/index.vue'
import * as originalLiveApi from '@/api/live.js'
import { createDesktopMediaBusiness } from '@/desktop/services/desktopMediaBusiness.js'
import { createDesktopMediaApi } from '@/desktop/services/desktopMediaApi.js'
import DesktopDiscussion from '@/desktop/components/DesktopDiscussion.vue'
import { createDesktopDiscussionSender } from '@/desktop/services/desktopDiscussion.js'
import { isLiveDesktop } from '@/utils/liveDevice.js'
import { captureLiveScreen, screenShareProfile, stopCapture } from '@/utils/liveCapture.js'
import { shareLiveSession } from '@/utils/liveShare.js'
import { humanizeLiveError } from '@/utils/liveError.js'
import { getIMUserID, getAuthSessionID } from '@/utils/storage.js'
import { isNativeAppRuntime } from '@/services/native-trtc.js'
import realtime from '@/services/system-realtime.js'
// #ifdef H5
import TRTC from 'trtc-sdk-v5'
import { LEBPlayer } from 'trtc-sdk-v5/plugins/lebplayer'
// #endif

const props = defineProps({ desktopActive: {type:Boolean,default:true}, desktopMode: { type: Boolean, default: false }, desktopOptions: { type: Object, default: () => ({}) } })
const desktopEmit = defineEmits(['close', 'navigate', 'invite'])
const desktopOwner = `${getIMUserID()}|${getAuthSessionID()}`
const {get:desktopGet,post:desktopPost,dispose:disposeDesktopBusiness} = createDesktopMediaBusiness(()=>!disposed && desktopOwner === `${getIMUserID()}|${getAuthSessionID()}`)
const { getLiveChat, getLiveStatus, joinLive, joinLiveAsCohost, heartbeatLiveCohost, leaveLiveCohost, sendLiveChat, getLiveInteraction, actLiveInteraction } = createDesktopMediaApi({legacy:originalLiveApi,desktop:()=>props.desktopMode,current:()=>!disposed && desktopOwner === `${getIMUserID()}|${getAuthSessionID()}`,get:desktopGet,post:desktopPost})
const streamId = ref('')
const title = ref('')
const playbackUrl = ref('')
const liveStatus = ref('')
const audienceOpensAt = ref('')
const crewReady = computed(() => liveStatus.value === 'live' || liveStatus.value === 'preparing')
const waitingTitle = computed(() => liveStatus.value === 'preparing' ? '主播正在准备' : '直播尚未开始')
const waitingCopy = computed(() => {
  if (liveStatus.value !== 'preparing') return '主播开始后会自动连接'
  const when = audienceOpensAt.value ? `观众 ${audienceOpensAt.value} 开始看。` : '观众到点才看得到。'
  return isDesktop.value ? `${when}这台电脑可以先连麦、上画面。` : `${when}到点后会自动播放。`
})
const loading = ref(true)
const playing = ref(false)
const ended = ref(false)
const error = ref('')
const refreshing = ref(false)
const isDesktop = ref(false)
const micJoined = ref(false)
const micBusy = ref(false)
const canCohost = ref(false)
const cohostStatus = ref('none'); const screenStatus = ref('none'); const micMuted = ref(false)
const screenSharing = ref(false); const screenBusy = ref(false); const cameraOn = ref(false); const cameraBusy = ref(false)
const pictureAllowed = computed(() => ['approved', 'active'].includes(screenStatus.value))
const cameraButtonLabel = computed(() => {
  if (cameraBusy.value) return '处理中…'
  if (cameraOn.value) return '关闭摄像头'
  if (screenStatus.value === 'pending') return '等待控场同意'
  if (!pictureAllowed.value) return '申请上画面'
  return '打开摄像头'
})
let screenCapture = null; let interactionSyncing = false
const interactionHint = computed(() => micJoined.value ? '连麦中。说话就行。要让观众看到你，再申请上画面。' : ({ pending: '申请已发送，等待主播同意，不会开启麦克风。', approved: '主播已同意。点击确认后才会申请麦克风权限。', rejected: '主播暂未同意，可稍后重新申请。', revoked: '主播已将你移出连麦。', expired: '申请或连麦已超时，请重新申请。', active: '账号已在连麦中，可退出后重新申请。' })[cohostStatus.value] || '申请 → 主播审核 → 确认开麦。连麦后走实时通话，围观仍是快直播。全场最多 10 人发言。')
const needsPlaybackGesture = ref(false)
const fullscreenActive = ref(false)
const chatMessages = ref([])
const chatDraft = ref('')
const chatLoading = ref(false)
const chatSending = ref(false)
const chatScrollTarget = ref('')
const appPlaybackUrl = ref('')
const nativeApp = isNativeAppRuntime()
// H5 uses Tencent LEB (WebRTC). The Android shell WebView cannot run that
// player, so it plays the same CDN stream through the native video element.
const useLebPlayer = !nativeApp
let player = null
let appHlsUrl = ''
let appFlvUrl = ''
let appTriedFlv = false
let micRtc = null
const remoteMainVideoIds = new Set()
let interactionSyncQueued = false
let timer = null
let currentPlaybackUrl = ''
let currentPlaybackSourceKey = ''
let disposed = false
const FALLBACK_POLL_MS = 15000
let playbackFailures = 0
let nextPlaybackAttemptAt = 0
const playbackResumes = new Map()
let chatLastId = 0
let micHeartbeatTimer = null
let chatSyncing = false
let hostCreatorId = ''
let hostRtcUserId = ''
let attachedRemoteUserId = ''
let attachedRemoteStreamType = ''
let restartLebAfterCohost = false
let liveRealtimeUnsubscribe = null
let liveRealtimeResyncUnsubscribe = null
let liveRealtimeReadyUnsubscribe = null
let liveRealtimeSubscribed = false

const statusLabel = computed(() => {
  if (liveStatus.value === 'live') return '直播中'
  if (ended.value || liveStatus.value === 'stopped') return '已结束'
  return '等待开始'
})
const statusTone = computed(() => {
  if (liveStatus.value === 'live') return 'live'
  if (ended.value || liveStatus.value === 'stopped') return 'stopped'
  return 'wait'
})
const chatEmptyText = computed(() => {
  if (chatLoading.value && !chatMessages.value.length) return '正在加载聊天…'
  if (ended.value || liveStatus.value === 'stopped') return '直播已结束'
  if (liveStatus.value === 'live') return '还没有消息，来打个招呼吧'
  return '还没有消息'
})
const cohostActionLabel = computed(() => {
  if (micBusy.value) return '处理中…'
  if (micJoined.value || cohostStatus.value === 'active') return '退出连麦'
  if (cohostStatus.value === 'pending') return '撤回申请'
  if (cohostStatus.value === 'approved') return '确认开麦加入'
  return '申请连麦'
})
const cohostChipLabel = computed(() => ({
  pending: '等待审核',
  approved: '待确认开麦',
  active: '连麦中',
  rejected: '未通过',
  revoked: '已移出',
  expired: '已超时',
}[micJoined.value ? 'active' : cohostStatus.value] || '可申请'))

async function stopPlayer() {
  const previous = player
  player = null
  playing.value = false
  currentPlaybackUrl = ''
  currentPlaybackSourceKey = ''
  needsPlaybackGesture.value = false
  playbackResumes.clear()
  appPlaybackUrl.value = ''
  appHlsUrl = ''
  appFlvUrl = ''
  appTriedFlv = false
  if (!previous) return
  try { await previous.stopPlugin?.('LEBPlayer') } catch {}
  try { previous.destroy?.() } catch {}
}

function playbackErrorMessage(reason) {
  const message = String(reason?.message || '')
  if (/auth_failed|errCode:\s*103/i.test(message)) {
    return '快直播播放鉴权失败，请重新连接；若仍失败，请联系管理员检查播放域名配置。'
  }
  return '直播连接暂时中断，请重新连接。'
}

// The server refreshes txSecret/txTime on every status poll. Those query
// values authenticate the same stream and must not cause a player restart.
function playbackSourceKey(value) {
  const raw = String(value || '').trim()
  if (!raw) return ''
  try {
    const url = new URL(raw)
    return `${url.protocol}//${url.host}${url.pathname}`
  } catch {
    return raw.split('?')[0]
  }
}

async function startAppPlayback(hlsUrl, flvUrl) {
  appHlsUrl = String(hlsUrl || '').trim()
  appFlvUrl = String(flvUrl || '').trim()
  // The App <video> component plays HLS. It does not play HTTP-FLV, which
  // previously failed immediately and showed the same reconnect message.
  const preferred = appHlsUrl || appFlvUrl
  if (!preferred) throw new Error('直播播放地址不可用')
  const nextKey = playbackSourceKey(preferred)
  if (appPlaybackUrl.value && currentPlaybackSourceKey === nextKey) {
    playing.value = true
    return
  }
  if (playbackFailures >= 3 || Date.now() < nextPlaybackAttemptAt) return
  error.value = ''
  currentPlaybackUrl = preferred
  currentPlaybackSourceKey = nextKey
  appTriedFlv = playbackSourceKey(preferred) === playbackSourceKey(appFlvUrl) && !!appFlvUrl
  appPlaybackUrl.value = preferred
  playing.value = true
  playbackFailures = 0
  nextPlaybackAttemptAt = 0
}

function onAppPlay() {
  if (disposed) return
  playing.value = true
  loading.value = false
  error.value = ''
  playbackFailures = 0
}

function onAppPlayerError(event) {
  if (disposed) return
  const detail = String(event?.detail?.errMsg || event?.detail?.errCode || event || '')
  if (detail === 'autoplay') return
  console.warn('[Live] app player error:', detail || event)
  void failPlayback(new Error(detail || '直播播放失败'))
}

async function failPlayback(reason) {
  playbackFailures += 1
  const authFailed = /auth_failed|errCode:\s*103/i.test(String(reason?.message || ''))
  await stopPlayer()
  // A mix update can drop the same fast-live URL for a moment. Pull it again
  // before asking the viewer to reconnect by hand.
  if (!authFailed && playbackFailures < 3 && liveStatus.value === 'live' && !disposed && !micJoined.value) {
    nextPlaybackAttemptAt = 0
    error.value = ''
    loading.value = true
    setTimeout(() => {
      if (!disposed && !micJoined.value && liveStatus.value === 'live' && !player) void refresh()
    }, 400)
    return
  }
  nextPlaybackAttemptAt = Date.now() + 10000
  error.value = playbackErrorMessage(reason)
  loading.value = false
}

async function resumePlayback() {
  // Call every resume synchronously within the user gesture (especially iOS).
  const activePlayer = player
  const resumes = [...playbackResumes.entries()]
  const results = await Promise.allSettled(resumes.map(([, resume]) => {
    try { return resume() } catch (reason) { return Promise.reject(reason) }
  }))
  if (disposed || player !== activePlayer) return
  results.forEach((result, index) => {
    if (result.status === 'fulfilled') playbackResumes.delete(resumes[index][0])
  })
  needsPlaybackGesture.value = playbackResumes.size > 0
}

function clearPlayerView() {
  if (typeof document === 'undefined') return
  const view = document.getElementById('live-player')
  if (view) view.innerHTML = ''
}

async function stopLebPlayer() {
  const previous = player
  player = null
  currentPlaybackUrl = ''
  currentPlaybackSourceKey = ''
  needsPlaybackGesture.value = false
  playbackResumes.clear()
  if (previous) {
    try { await previous.stopPlugin?.('LEBPlayer') } catch {}
    try { previous.destroy?.() } catch {}
  }
  clearPlayerView()
}

async function stopCohostRemoteVideo(client = micRtc) {
  if (client && attachedRemoteUserId) {
    try { await client.stopRemoteVideo({ userId: attachedRemoteUserId, streamType: attachedRemoteStreamType }) } catch {}
  }
  attachedRemoteUserId = ''
  attachedRemoteStreamType = ''
}

async function attachCohostRemoteVideo(state) {
  const client = micRtc
  // Remote-available callbacks can arrive during enterRoom, while the LEB
  // player still owns this container. Its teardown would erase an early RTC
  // attachment, leaving the cached subscription with no rendered host video.
  if (disposed || !client || !micJoined.value) return
  const view = document.getElementById('live-player')
  if (!view) return
  const hostId = String(state?.host_rtc_user_id || hostRtcUserId || '')
  const presenterUserId = String(state?.screen_presenter_id || '')
  const selfUserId = String(getIMUserID() || '')
  const presenter = (state?.participants || []).find((person) => person.user_id === presenterUserId)
  let targetId = hostId
  let streamType = TRTC.TYPE.STREAM_TYPE_MAIN
  if (presenterUserId && presenterUserId !== selfUserId) {
    const presenterRtc = presenter?.rtc_user_id ? String(presenter.rtc_user_id) : ''
    // A published main stream is that person's camera. It wins over their screen
    // share, matching the CDN mix. An approved slot with nothing published stays
    // on the host, so cohosts do not subscribe to a sub stream that is not there.
    if (presenterRtc && remoteMainVideoIds.has(presenterRtc)) {
      targetId = presenterRtc
      streamType = TRTC.TYPE.STREAM_TYPE_MAIN
    } else if (presenterUserId === hostCreatorId) {
      targetId = hostId
      streamType = TRTC.TYPE.STREAM_TYPE_SUB
    } else if (presenterRtc && presenter?.screen_status === 'active') {
      targetId = presenterRtc
      streamType = TRTC.TYPE.STREAM_TYPE_SUB
    }
  }
  if (!targetId) return
  if (attachedRemoteUserId === targetId && attachedRemoteStreamType === streamType) {
    playing.value = true
    return
  }
  if (attachedRemoteUserId) {
    try { await client.stopRemoteVideo({ userId: attachedRemoteUserId, streamType: attachedRemoteStreamType }) } catch {}
    attachedRemoteUserId = ''
    attachedRemoteStreamType = ''
  }
  hostRtcUserId = hostId
  await nextTick()
  if (disposed || micRtc !== client || !micJoined.value) return
  try {
    await client.startRemoteVideo({ userId: targetId, streamType, view, option: { fillMode: 'contain' } })
    if (disposed || micRtc !== client || !micJoined.value) {
      try { await client.stopRemoteVideo({ userId: targetId, streamType }) } catch {}
      return
    }
    attachedRemoteUserId = targetId
    attachedRemoteStreamType = streamType
    playing.value = true
  } catch {
    // Host may not have published yet; the next interaction poll retries.
  }
}
async function stopGuestScreen(notify = true) {
  screenSharing.value = false
  stopCapture(screenCapture); screenCapture = null
  try { await micRtc?.stopScreenShare() } catch {}
  if (!notify) return
  try {
    const response = await actLiveInteraction(streamId.value, 'screen_stop')
    const state = response?.data || response || {}
    if (!disposed) screenStatus.value = state.screen_status || 'approved'
  } catch {}
}
async function leaveMic(notify = true) {
  const previous = micRtc
  const wasJoined = micJoined.value
  micRtc = null; micJoined.value = false
  if (micHeartbeatTimer) clearInterval(micHeartbeatTimer)
  micHeartbeatTimer = null
  screenSharing.value = false; cameraOn.value = false; remoteMainVideoIds.clear(); stopCapture(screenCapture); screenCapture = null
  await stopCohostRemoteVideo(previous)
  if (previous) {
    try { await previous.stopScreenShare?.() } catch {}
    try { await previous.stopLocalVideo?.() } catch {}
    try { await previous.stopLocalAudio?.() } catch {}
    try { await previous.exitRoom?.() } catch {}
    try { previous.destroy?.() } catch {}
  }
  clearPlayerView()
  if (notify && streamId.value && cohostStatus.value !== 'none') { try { await leaveLiveCohost(streamId.value) } catch {} }
  cohostStatus.value = 'none'; screenStatus.value = 'none'; micMuted.value = false
  if (!disposed && wasJoined && liveStatus.value === 'live' && !nativeApp) {
    restartLebAfterCohost = true
    if (!refreshing.value) {
      restartLebAfterCohost = false
      void refresh()
    }
  }
}
function noteCohostMainVideo(userId, streamType, available) {
  const main = streamType === TRTC.TYPE.STREAM_TYPE_MAIN || streamType === 'main'
  if (!main) return
  const id = String(userId || '')
  if (!id) return
  if (available) remoteMainVideoIds.add(id)
  else remoteMainVideoIds.delete(id)
}
async function syncInteraction() {
  if (disposed || !isDesktop.value || !crewReady.value) return
  if (interactionSyncing) { interactionSyncQueued = true; return }
  interactionSyncing = true
  try {
    const response = await getLiveInteraction(streamId.value)
    if (disposed) return
    const state = response?.data || response || {}
    const nextStatus = state.cohost_status || 'none'
    if (!['live', 'starting'].includes(state.status) || (micJoined.value && nextStatus !== 'active')) {
      const wasJoined = micJoined.value
      await leaveMic(false)
      if (wasJoined) uni.showToast({ title: ['live', 'starting'].includes(state.status) ? '连麦已结束，已关闭麦克风和投屏' : '直播已结束', icon: 'none' })
    }
    if (disposed) return
    cohostStatus.value = nextStatus; screenStatus.value = state.screen_status || 'none'
    const pictureRevoked = !['approved', 'active'].includes(screenStatus.value)
    const hadCamera = cameraOn.value
    const hadScreen = screenSharing.value
    if (hadCamera && pictureRevoked) {
      try { await micRtc?.stopLocalVideo?.() } catch {}
      cameraOn.value = false
    }
    if (hadScreen && screenStatus.value !== 'active') await stopGuestScreen(false)
    if (pictureRevoked && (hadCamera || hadScreen)) uni.showToast({ title: '控场已请你下画面', icon: 'none' })
    if (micRtc) {
      // Listen only to the broadcaster and currently approved active guests.
      const allowed = [state.host_rtc_user_id, ...(state.participants || []).filter((p) => p.status === 'active').map((p) => p.rtc_user_id)].filter(Boolean)
      await micRtc.muteRemoteAudio('*', true)
      for (const id of allowed) await micRtc?.muteRemoteAudio(id, false)
      await attachCohostRemoteVideo(state)
    }
  } catch {} finally {
    interactionSyncing = false
    if (interactionSyncQueued) { interactionSyncQueued = false; void syncInteraction() }
  }
}

function handleLiveRealtimeEvent(event) {
  if (disposed || event?.channel !== `live:${streamId.value}`) return
  const type = String(event?.type || '')
  const payload = event?.payload || {}
  if (type === 'live.chat.message' && payload.message) {
    appendChatMessage(payload.message)
    void scrollChatLatest()
    return
  }
  if (['live.started', 'live.ready', 'live.stopped', 'live.host.expired', 'live.permission_revoked'].includes(type)) {
    if (['live.stopped', 'live.host.expired', 'live.permission_revoked'].includes(type)) stopLiveRealtime()
    void refresh()
    return
  }
  if (type === 'live.interaction.changed') {
    const action = String(payload.action || '')
    if (action === 'screen_start' || action === 'screen_stop') void reopenForScreen(action)
    const ids = Array.isArray(payload.notify_user_ids) ? payload.notify_user_ids.map(String) : []
    if (isDesktop.value && canCohost.value && ids.includes(String(getIMUserID() || ''))) void syncInteraction()
  }
}

async function subscribeLiveRealtime() {
  if (!streamId.value || liveRealtimeSubscribed) return
  try {
    liveRealtimeResyncUnsubscribe = realtime.on('resync_required', (event) => {
      if (event?.channel !== `live:${streamId.value}`) return
      void refresh()
      void syncChat()
      if (shouldPollInteraction()) void syncInteraction()
    })
    liveRealtimeReadyUnsubscribe = realtime.on('ready', () => {
      void refresh()
      void syncChat()
      if (shouldPollInteraction()) void syncInteraction()
    })
    liveRealtimeUnsubscribe = await realtime.subscribe(`live:${streamId.value}`, handleLiveRealtimeEvent)
    liveRealtimeSubscribed = true
  } catch (error) {
    liveRealtimeResyncUnsubscribe?.()
    liveRealtimeResyncUnsubscribe = null
    liveRealtimeReadyUnsubscribe?.()
    liveRealtimeReadyUnsubscribe = null
    liveRealtimeSubscribed = false
    console.warn('[Live] realtime subscription failed; HTTP fallback remains enabled:', error)
  }
}

function stopLiveRealtime() {
  if (liveRealtimeUnsubscribe) liveRealtimeUnsubscribe()
  if (liveRealtimeResyncUnsubscribe) liveRealtimeResyncUnsubscribe()
  if (liveRealtimeReadyUnsubscribe) liveRealtimeReadyUnsubscribe()
  liveRealtimeUnsubscribe = null
  liveRealtimeResyncUnsubscribe = null
  liveRealtimeReadyUnsubscribe = null
  liveRealtimeSubscribed = false
}
async function toggleMic() {
  if (micBusy.value || !isDesktop.value || !canCohost.value || !crewReady.value) return
  micBusy.value = true
  try {
    if (micJoined.value || ['pending', 'active'].includes(cohostStatus.value)) {
      await leaveMic(); return
    }
    if (cohostStatus.value !== 'approved') {
      await actLiveInteraction(streamId.value, 'request')
      cohostStatus.value = 'pending'
      void syncInteraction()
      uni.showToast({ title: '连麦申请已发送，请等待主播同意', icon: 'none' })
      return
    }
    const response = await joinLiveAsCohost(streamId.value)
    const credentials = (response?.data || response || {}).tencent_credentials
    if (!credentials || disposed) { if (disposed) await leaveLiveCohost(streamId.value); return }
    const guest = TRTC.create()
    micRtc = guest
    guest.on(TRTC.EVENT.SCREEN_SHARE_STOPPED, () => { if (screenSharing.value) void stopGuestScreen() })
    guest.on(TRTC.EVENT.REMOTE_AUDIO_AVAILABLE, () => void syncInteraction())
    guest.on(TRTC.EVENT.REMOTE_VIDEO_AVAILABLE, (event) => {
      noteCohostMainVideo(event?.userId, event?.streamType, true)
      if (!disposed && micRtc === guest && micJoined.value) void syncInteraction()
    })
    guest.on(TRTC.EVENT.REMOTE_VIDEO_UNAVAILABLE, (event) => {
      noteCohostMainVideo(event?.userId, event?.streamType, false)
      if (!disposed && micRtc === guest && micJoined.value) void syncInteraction()
    })
    await guest.enterRoom({
      sdkAppId: Number(credentials.sdkAppID), userId: String(credentials.userID),
      userSig: String(credentials.userSig), roomId: Number(credentials.roomID),
      scene: TRTC.TYPE.SCENE_LIVE, role: TRTC.TYPE.ROLE_ANCHOR,
      autoReceiveAudio: false, autoReceiveVideo: false,
    })
    if (disposed || micRtc !== guest) return
    await guest.startLocalAudio({ publish: true, mute: false })
    if (disposed || micRtc !== guest) return
    await stopLebPlayer()
    micJoined.value = true; cohostStatus.value = 'active'
    playing.value = true
    if (disposed || micRtc !== guest) return
    await syncInteraction()
    micHeartbeatTimer = setInterval(() => {
      void heartbeatLiveCohost(streamId.value).catch(async () => { await syncInteraction() })
    }, 30000)
    uni.showToast({ title: '已加入连麦', icon: 'success' })
  } catch (e) {
    await leaveMic()
    uni.showToast({ title: humanizeLiveError(e, '连麦失败，请稍后重试'), icon: 'none' })
  } finally { micBusy.value = false }
}
async function toggleMicMute() {
  if (!micRtc || micBusy.value || !micJoined.value) return
  micBusy.value = true
  try { await micRtc.updateLocalAudio({ mute: !micMuted.value }); micMuted.value = !micMuted.value }
  catch (e) { uni.showToast({ title: humanizeLiveError(e, '麦克风切换失败'), icon: 'none' }) }
  finally { micBusy.value = false }
}
async function toggleGuestCamera() {
  if (!micJoined.value || !micRtc || cameraBusy.value || screenStatus.value === 'pending') return
  if (!['approved', 'active'].includes(screenStatus.value)) {
    cameraBusy.value = true
    try {
      await actLiveInteraction(streamId.value, 'screen_request')
      screenStatus.value = 'pending'
      uni.showToast({ title: '已向控场申请上画面', icon: 'none' })
      void syncInteraction()
    } catch (e) {
      uni.showToast({ title: humanizeLiveError(e, '申请失败，请稍后再试'), icon: 'none' })
    } finally { cameraBusy.value = false }
    return
  }
  cameraBusy.value = true
  const guest = micRtc
  try {
    if (cameraOn.value) {
      await guest.stopLocalVideo()
      cameraOn.value = false
      return
    }
    cameraOn.value = true
    await nextTick()
    const view = document.getElementById('live-cohost-local')
    if (!view || disposed || micRtc !== guest) throw new Error('摄像头预览还没准备好')
    await guest.startLocalVideo({ view, publish: true, option: { useFrontCamera: true, fillMode: 'cover', profile: '480p' } })
  } catch (e) {
    try { await guest.stopLocalVideo?.() } catch {}
    cameraOn.value = false
    uni.showToast({ title: humanizeLiveError(e, '摄像头打开失败'), icon: 'none' })
  } finally { cameraBusy.value = false }
}
async function toggleGuestScreen() {
  if (!micJoined.value || !micRtc || screenBusy.value || screenStatus.value === 'pending') return
  screenBusy.value = true
  try {
    if (screenSharing.value) { await stopGuestScreen(); return }
    if (screenStatus.value !== 'approved') {
      await actLiveInteraction(streamId.value, 'screen_request'); screenStatus.value = 'pending'; return
    }
    screenCapture = await captureLiveScreen()
    const guest = micRtc
    // Publish the screen before telling the host. The host mixes this sub
    // stream once it can see it; announcing first leaves the audience on the
    // host picture.
    screenSharing.value = true
    await nextTick()
    const view = document.getElementById('live-guest-screen')
    if (!view || disposed || micRtc !== guest || !micJoined.value) throw new Error('投屏预览还没准备好')
    await guest.startScreenShare({ view, publish: true, option: { videoTrack: screenCapture.getVideoTracks()[0], profile: screenShareProfile(screenCapture), fillMode: 'contain' } })
    if (disposed || micRtc !== guest || !micJoined.value) throw new Error('投屏已取消')
    await actLiveInteraction(streamId.value, 'screen_start')
    screenStatus.value = 'active'
  } catch (e) {
    await stopGuestScreen()
    uni.showToast({ title: humanizeLiveError(e, '投屏失败，请稍后重新申请'), icon: 'none' })
  } finally { screenBusy.value = false }
}

let screenLayout = ''
let screenRepull = 0
let forceNewPlayback = false
async function reopenForScreen(action) {
  if (disposed || micJoined.value) return
  if (action !== 'screen_start' && action !== 'screen_stop') return
  screenLayout = action === 'screen_start' ? 'screen' : 'camera'
  const token = ++screenRepull
  forceNewPlayback = true
  if (!refreshing.value) await refresh()
  if (disposed || token !== screenRepull || action !== 'screen_start') return
  setTimeout(() => {
    if (disposed || token !== screenRepull || screenLayout !== 'screen' || micJoined.value) return
    forceNewPlayback = true
    void refresh()
  }, 1500)
}

async function refresh() {
  if (disposed || refreshing.value) return
  refreshing.value = true
  let startingPlayer = null
  if (useLebPlayer && (typeof document === 'undefined' || typeof TRTC === 'undefined')) {
    loading.value = false
    error.value = '当前版本请使用浏览器观看直播'
    refreshing.value = false
    return
  }
  try {
    const response = await getLiveStatus(streamId.value)
    if (disposed) return
    const live = response?.data || response || {}
    title.value = String(live.title || '')
    liveStatus.value = String(live.status || '')
    audienceOpensAt.value = String(live.audience_opens_at || '')
    playbackUrl.value = String(live.playback_url || '')
    hostCreatorId = String(live.creator_id || hostCreatorId)
    const hlsUrl = String(live.playback_hls_url || '')
    const flvUrl = String(live.playback_flv_url || '')
    const nativePlaybackUrl = hlsUrl || flvUrl
    if (live.status === 'preparing') {
      canCohost.value = Boolean(live.can_cohost)
      forceNewPlayback = false
      await stopPlayer()
      currentPlaybackUrl = ''
      loading.value = false
      ended.value = false
      error.value = ''
      playbackFailures = 0
      return
    }
    if (live.status !== 'live' || (useLebPlayer && !playbackUrl.value) || (!useLebPlayer && !nativePlaybackUrl)) {
      forceNewPlayback = false
      await stopPlayer()
      currentPlaybackUrl = ''
      if (live.status !== 'live') await leaveMic()
      loading.value = false
      ended.value = live.status === 'stopped'
      error.value = ''
      playbackFailures = 0
      if (live.status === 'stopped') stopWatchPolls()
      return
    }
    ended.value = false
    if (forceNewPlayback) {
      forceNewPlayback = false
      currentPlaybackSourceKey = ''
      currentPlaybackUrl = ''
      appPlaybackUrl.value = ''
      if (player) await stopPlayer()
    }
    if (!useLebPlayer) {
      await startAppPlayback(hlsUrl, flvUrl)
      loading.value = false
      return
    }
    if (micJoined.value && micRtc) {
      loading.value = false
      playing.value = true
      error.value = ''
      return
    }
    const nextPlaybackSourceKey = playbackSourceKey(playbackUrl.value)
    if (player && currentPlaybackSourceKey && currentPlaybackSourceKey !== nextPlaybackSourceKey) {
      await stopPlayer()
      currentPlaybackUrl = ''
      currentPlaybackSourceKey = ''
    }
    if (!/^webrtc:\/\//i.test(playbackUrl.value)) {
      throw new Error('直播播放地址不是快直播协议')
    }
    if (!player) {
      // Retry transient failures twice, then preserve the error for manual retry.
      if (playbackFailures >= 3 || Date.now() < nextPlaybackAttemptAt) return
      loading.value = true
      error.value = ''
      const view = document.getElementById('live-player')
      const viewerResponse = await joinLive(streamId.value)
      if (disposed) return
      const viewerSession = viewerResponse?.data || viewerResponse || {}
      canCohost.value = Boolean(viewerSession.can_cohost)
      const viewerCredentials = viewerSession.tencent_credentials || {}
      if (!viewerCredentials.sdkAppID || !viewerCredentials.userID) throw new Error('直播播放器配置缺失')
      startingPlayer = TRTC.create({ plugins: [LEBPlayer] })
      player = startingPlayer
      await startingPlayer.startPlugin('LEBPlayer', {
        view,
        url: playbackUrl.value,
        muted: micJoined.value,
        fillMode: 'contain',
        loggerConfig: {
          sdkAppId: Number(viewerCredentials.sdkAppID),
          userId: String(viewerCredentials.userID),
        },
        callback: {
          onAutoPlayFailed: ({ type, resume } = {}) => {
            if (disposed || player !== startingPlayer || typeof resume !== 'function') return
            playbackResumes.set(type || 'media', resume)
            needsPlaybackGesture.value = true
            loading.value = false
          },
          onError: (reason) => {
            if (!disposed && player === startingPlayer) void failPlayback(reason)
          },
        },
      })
      if (disposed || player !== startingPlayer) return
      playing.value = true
      currentPlaybackUrl = playbackUrl.value
      currentPlaybackSourceKey = nextPlaybackSourceKey
      playbackFailures = 0
      nextPlaybackAttemptAt = 0
      error.value = ''
    }
    loading.value = false
  } catch (e) {
    if (disposed) return
    loading.value = false
    if (startingPlayer && player === startingPlayer) await failPlayback(e)
    else if (!startingPlayer && !playing.value) error.value = '暂时无法获取直播状态，请重新连接。'
  } finally {
    refreshing.value = false
    if (forceNewPlayback && !disposed && liveStatus.value === 'live') void refresh()
    if (restartLebAfterCohost && !disposed && !micJoined.value && liveStatus.value === 'live' && !player && useLebPlayer) {
      restartLebAfterCohost = false
      void refresh()
    }
  }
}

async function retry() {
  if (disposed || refreshing.value) return
  await stopPlayer()
  playbackFailures = 0
  nextPlaybackAttemptAt = 0
  error.value = ''
  loading.value = true
  ended.value = false
  await refresh()
}

function chatTime(value) {
  const date = value ? new Date(String(value).replace(' ', 'T')) : new Date()
  if (Number.isNaN(date.getTime())) return ''
  return date.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })
}

async function scrollChatLatest() {
  chatScrollTarget.value = ''
  await nextTick()
  chatScrollTarget.value = 'live-chat-bottom'
}

function appendChatMessage(message) {
  const id = Number(message?.id || 0)
  if (!id || chatMessages.value.some((item) => item.id === id)) return
  const userId = String(message?.user_id || '')
  chatMessages.value.push({
    id,
    userName: String(message?.user_name || userId || '用户'),
    text: String(message?.content || ''),
    time: chatTime(message?.created_at),
    self: userId !== '' && userId === String(getIMUserID() || ''),
  })
  chatLastId = Math.max(chatLastId, id)
  if (props.desktopMode && chatMessages.value.length > 500) chatMessages.value.splice(0, chatMessages.value.length - 500)
}

async function syncChat(reset = false) {
  if (disposed || !streamId.value || chatSyncing) return
  chatSyncing = true
  if (reset) {
    chatMessages.value = []
    chatLastId = 0
    chatLoading.value = true
  }
  try {
    const response = await getLiveChat(streamId.value, chatLastId)
    if (disposed) return
    const data = response?.data || response || {}
    const messages = Array.isArray(data) ? data : (Array.isArray(data.messages) ? data.messages : [])
    messages.forEach(appendChatMessage)
    if (messages.length) await scrollChatLatest()
  } catch {
    // Chat is supplementary; playback remains usable when the poll is unavailable.
  } finally {
    chatLoading.value = false
    chatSyncing = false
  }
}

async function sendChat() {
  const content = String(chatDraft.value || '').trim()
  if (!content || chatSending.value || !streamId.value || liveStatus.value !== 'live') return
  chatSending.value = true
  chatDraft.value = ''
  try {
    const response = await sendLiveChat(streamId.value, content)
    const message = response?.data || response || {}
    appendChatMessage(message)
    await scrollChatLatest()
  } catch (error) {
    chatDraft.value = content
    uni.showToast({ title: humanizeLiveError(error, '消息发送失败，请稍后重试'), icon: 'none' })
  } finally { chatSending.value = false }
}
async function sendDesktopDiscussion(content) {
  const key = streamId.value, owner = getIMUserID()
  const current = () => Boolean(key) && key === streamId.value && !disposed && liveStatus.value === 'live' && desktopOwner === `${getIMUserID()}|${getAuthSessionID()}`
  return createDesktopDiscussionSender({ request:text=>sendLiveChat(key,text), current, owner, append:appendChatMessage })(content)
}

function livePageHidden() {
  return typeof document !== 'undefined' && document.hidden
}
function shouldPollInteraction() {
  return isDesktop.value && crewReady.value && ['pending', 'approved', 'active'].includes(cohostStatus.value)
}
function stopWatchPolls() {
  if (timer) clearInterval(timer)
  timer = null
}
let presenceTouching = false
async function touchPresence() {
  if (disposed || !streamId.value || refreshing.value || presenceTouching) return
  presenceTouching = true
  try {
    const response = await getLiveStatus(streamId.value)
    if (disposed) return
    const live = response?.data || response || {}
    const nextStatus = String(live.status || '')
    const nextKey = playbackSourceKey(live.playback_url)
    const currentKey = playbackSourceKey(playbackUrl.value)
    if (nextStatus !== liveStatus.value || (nextKey && currentKey && nextKey !== currentKey)) {
      void refresh()
      return
    }
    if (live.title) title.value = String(live.title)
  } catch {}
  finally { presenceTouching = false }
}
function watchTick() {
  if (disposed || livePageHidden()) return
  if (realtime.isConnected() && liveRealtimeSubscribed) {
    void touchPresence()
    if (shouldPollInteraction()) void syncInteraction()
    return
  }
  void refresh()
  if (liveStatus.value === 'live') void syncChat()
  if (shouldPollInteraction()) void syncInteraction()
}
function handleVisibilityChange() {
  if (disposed || livePageHidden() || ended.value || liveStatus.value === 'stopped') return
  watchTick()
}
function startWatchPolls() {
  stopWatchPolls()
  void refresh()
  timer = setInterval(watchTick, FALLBACK_POLL_MS)
}

function initializeWatch(options = {}) {
  if (disposed || (props.desktopMode && desktopOwner !== `${getIMUserID()}|${getAuthSessionID()}`)) return
  streamId.value = String(options?.stream_id || '').trim()
  // 连麦只在桌面浏览器开放，移动端不申请摄像头或麦克风权限。
  isDesktop.value = props.desktopMode || isLiveDesktop()
  if (typeof document !== 'undefined') {
    document.addEventListener('fullscreenchange', handleFullscreenChange)
    document.addEventListener('visibilitychange', handleVisibilityChange)
  }
  if (!streamId.value) {
    error.value = '缺少直播地址'
    loading.value = false
    return
  }
  void syncChat(true)
  void subscribeLiveRealtime()
  startWatchPolls()
}
onLoad(options => { if(!props.desktopMode) initializeWatch(options) })
onMounted(() => { if(props.desktopMode) initializeWatch(props.desktopOptions) })

function cleanupWatch() {
  if(disposed) return
  disposeDesktopBusiness()
  disposed = true
  stopWatchPolls()
  stopLiveRealtime()
  if (typeof document !== 'undefined') {
    document.removeEventListener('fullscreenchange', handleFullscreenChange)
    document.removeEventListener('visibilitychange', handleVisibilityChange)
  }
  void leaveMic()
  void stopPlayer()
}
onUnload(cleanupWatch)
onUnmounted(() => { if(props.desktopMode) cleanupWatch() })
async function requestDesktopClose() { if(micBusy.value || screenBusy.value || cameraBusy.value) return; if(micJoined.value) { const answer = await uni.showModal({title:'离开直播', content:'离开将结束你的连麦和屏幕共享。',confirmText:'离开'}); if(!answer.confirm) return } await leaveMic(); cleanupWatch(); desktopEmit('close') }
defineExpose({ requestDesktopClose })

function shareLive() {
  if (!streamId.value) return
  if (props.desktopMode) { desktopEmit('invite', {stream_id:streamId.value, title:title.value || 'LINKX 直播'}); return }
  void shareLiveSession({ stream_id: streamId.value, title: title.value || 'LINKX 直播' })
}

function copyLiveId() {
  if (!streamId.value) return
  uni.setClipboardData({ data: streamId.value, success: () => uni.showToast({ title: '直播 ID 已复制', icon: 'success' }) })
}

function handleFullscreenChange() {
  if (typeof document === 'undefined') return
  fullscreenActive.value = Boolean(document.fullscreenElement || document.webkitFullscreenElement)
}

async function toggleFullscreen() {
  if (typeof document === 'undefined') return
  const shell = document.getElementById('live-player-shell')
  if (!shell) return
  try {
    if (document.fullscreenElement || document.webkitFullscreenElement) {
      if (document.exitFullscreen) await document.exitFullscreen()
      else await document.webkitExitFullscreen?.()
      return
    }
    if (shell.requestFullscreen) await shell.requestFullscreen()
    else if (shell.webkitRequestFullscreen) await shell.webkitRequestFullscreen()
    else uni.showToast({ title: '当前浏览器不支持全屏播放', icon: 'none' })
  } catch {
    uni.showToast({ title: '全屏播放暂不可用，请重试', icon: 'none' })
  }
}

function openLiveCenter() {
  if(props.desktopMode) { void requestDesktopClose(); return }
  uni.navigateTo({ url: '/pages/live/index' })
}
</script>

<style scoped>
.watch-page{min-height:100vh;min-height:100dvh;color:var(--linkx-ink);background:var(--linkx-bg)}
.watch-content{max-width:980px;margin:0 auto;padding:16px 16px 32px;display:flex;flex-direction:column;gap:12px}
.watch-brand{display:block;color:var(--linkx-blue);font-family:var(--linkx-font-display);font-size:11px;letter-spacing:.2em}
.watch-heading{display:flex;align-items:flex-start;justify-content:space-between;gap:12px}
.watch-heading-copy{min-width:0;flex:1}
.watch-title{display:block;font-size:22px;font-weight:600;line-height:1.25;word-break:break-word}
.watch-id{display:block;margin-top:6px;color:var(--linkx-muted);font-family:var(--linkx-font-display);font-size:11px;letter-spacing:.02em;cursor:pointer}
.watch-status{flex:none;margin-top:4px;padding:6px 10px;border-radius:999px;color:var(--linkx-blue);background:var(--linkx-blue-soft);font-size:11px;font-weight:600}
.watch-status.status-live{color:#0f7a4a;background:#e8f8f0}
.watch-status.status-stopped,.watch-status.status-wait{color:var(--linkx-muted);background:#eef2f7}
.player-shell{position:relative;width:100%;overflow:hidden;border-radius:20px;background:#071428;box-shadow:var(--im-shadow-card)}
.player{width:100%;aspect-ratio:16/9;height:auto;min-height:0}
.app-player{width:100%}
.player :deep(video){width:100%;height:100%;object-fit:contain}
.player-overlay{position:absolute;inset:0;z-index:1;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:8px;padding:20px;color:#dbeafe;background:rgba(7,20,40,.58);text-align:center;pointer-events:auto}
.player-overlay.error{color:#fecaca}
.overlay-title{font-size:16px;font-weight:600}
.overlay-copy{max-width:280px;color:#93c5fd;font-size:12px;line-height:18px}
.overlay-pulse{width:14px;height:14px;border-radius:50%;background:#4ade80;box-shadow:0 0 0 0 rgba(74,222,128,.55);animation:live-pulse 1.6s ease-out infinite}
.live-badge{position:absolute;left:14px;top:14px;z-index:2;display:flex;align-items:center;gap:6px;padding:5px 9px;border-radius:999px;color:#fff;background:rgba(7,20,40,.72);font-family:var(--linkx-font-display);font-size:10px;letter-spacing:.12em;backdrop-filter:blur(10px)}
.live-badge-dot{width:7px;height:7px;border-radius:50%;background:#4ade80;animation:live-pulse 1.6s ease-out infinite}
@keyframes live-pulse{0%{box-shadow:0 0 0 0 rgba(74,222,128,.5)}70%{box-shadow:0 0 0 8px rgba(74,222,128,0)}100%{box-shadow:0 0 0 0 rgba(74,222,128,0)}}
.cohost-local{position:absolute;right:14px;bottom:58px;z-index:2;width:148px;height:84px;overflow:hidden;border:1px solid rgba(255,255,255,.18);border-radius:12px;background:#0b1220;box-shadow:0 10px 28px rgba(0,0,0,.4)}
.cohost-local :deep(video){width:100%;height:100%;object-fit:cover}
.fullscreen-button{position:absolute;right:14px;bottom:14px;z-index:2;min-height:34px;margin:0;padding:0 12px;border:1px solid rgba(255,255,255,.22);border-radius:10px;color:#fff;background:rgba(7,20,40,.72);font-size:12px;backdrop-filter:blur(10px)}
.player-shell:fullscreen,.player-shell:-webkit-full-screen{width:100vw;height:100vh;border-radius:0;background:#000}
.player-shell:fullscreen .player,.player-shell:-webkit-full-screen .player{height:100%;min-height:0;aspect-ratio:auto}
.player-shell:fullscreen .player :deep(video),.player-shell:-webkit-full-screen .player :deep(video){object-fit:cover}
.player-shell:fullscreen .cohost-local,.player-shell:-webkit-full-screen .cohost-local{right:24px;bottom:72px}
.state{display:flex;flex-direction:column;align-items:center;gap:7px;padding:16px;color:var(--linkx-muted);font-size:13px;text-align:center}
.state.error{color:var(--linkx-danger)}
.state-subtitle{color:var(--linkx-muted);font-size:11px}
.retry-button,.center-button{min-height:36px;margin:6px 0 0;padding:0 14px;border:0;border-radius:10px;color:var(--linkx-blue);background:#fff;font-size:12px}
.retry-button[disabled]{opacity:.55}
.viewer-info{display:flex;align-items:center;gap:10px;padding:12px 14px;border:1px solid var(--linkx-line);border-radius:16px;background:var(--linkx-paper)}
.viewer-info-icon{width:28px;height:28px;flex:none;display:flex;align-items:center;justify-content:center;border-radius:9px;color:var(--linkx-blue);background:var(--linkx-blue-soft);font-size:12px}
.viewer-info-title,.viewer-info-copy{display:block}
.viewer-info-title{color:var(--linkx-ink);font-size:12px;font-weight:600}
.viewer-info-copy{margin-top:3px;color:var(--linkx-muted);font-size:11px;line-height:16px}
.mic-panel{display:flex;flex-direction:column;gap:10px;padding:14px;border:1px solid var(--linkx-line);border-radius:16px;background:var(--linkx-paper);box-shadow:var(--im-shadow-soft)}
.mic-heading{display:flex;align-items:center;justify-content:space-between;gap:8px}
.cohost-chip{padding:4px 8px;border-radius:999px;color:var(--linkx-blue);background:var(--linkx-blue-soft);font-size:10px;font-weight:600}
.chip-pending{color:#b45309;background:var(--linkx-warning-soft)}
.chip-approved,.chip-active{color:#0f7a4a;background:#e8f8f0}
.chip-rejected,.chip-revoked,.chip-expired{color:var(--linkx-muted);background:#eef2f7}
.mic-actions{display:flex;flex-wrap:wrap;gap:8px}
.mic-button,.action-secondary,.action-primary{min-height:38px;margin:0;padding:0 14px;border:0;border-radius:11px;font-size:12px}
.mic-button,.action-primary{color:#fff;background:var(--linkx-blue)}
.action-secondary{color:var(--linkx-blue);background:var(--linkx-blue-soft)}
.mic-button[disabled],.action-primary[disabled]{opacity:.55}
.mic-hint{min-width:0;color:var(--linkx-muted);font-size:12px;line-height:18px}
.guest-screen-preview{width:100%;height:120px;overflow:hidden;border-radius:10px;background:#071428}
.watch-actions{display:grid;grid-template-columns:1.2fr 1fr;gap:8px}
.watch-actions button{min-width:0;min-height:40px;margin:0;font-size:13px}
.chat-card{display:flex;flex-direction:column;min-height:0;padding:14px;border:1px solid var(--linkx-line);border-radius:16px;background:var(--linkx-paper);box-shadow:var(--im-shadow-soft)}
.chat-heading{display:flex;align-items:flex-start;justify-content:space-between;gap:10px}
.chat-title{display:block;color:var(--linkx-ink);font-size:14px;font-weight:600}
.chat-subtitle{display:block;margin-top:3px;color:var(--linkx-muted);font-size:11px}
.chat-count{min-width:24px;padding:4px 7px;border-radius:999px;color:var(--linkx-blue);background:var(--linkx-blue-soft);font-size:11px;text-align:center}
.chat-list{height:220px;margin-top:10px;padding:2px}
.chat-empty{padding:64px 12px;color:var(--linkx-muted-soft);font-size:12px;text-align:center;line-height:18px}
.chat-row{display:flex;align-items:flex-start;gap:8px;margin:8px 0}
.chat-row.mine{flex-direction:row-reverse}
.chat-avatar{width:28px;height:28px;flex:none;display:flex;align-items:center;justify-content:center;border-radius:10px;color:var(--linkx-blue);background:var(--linkx-blue-soft);font-size:12px;font-weight:600}
.chat-bubble{max-width:78%;padding:7px 9px;border-radius:12px 12px 12px 4px;background:var(--linkx-paper-soft)}
.chat-row.mine .chat-bubble{border-radius:12px 12px 4px 12px;background:var(--linkx-blue-soft)}
.chat-author,.chat-text,.chat-time{display:block}
.chat-author{color:var(--linkx-muted);font-size:10px}
.chat-text{margin-top:3px;color:var(--linkx-ink);font-size:12px;line-height:18px;word-break:break-word}
.chat-time{margin-top:3px;color:var(--linkx-muted-soft);font-size:9px}
.chat-composer{display:flex;gap:8px;margin-top:10px}
.chat-input{min-width:0;flex:1;height:38px;padding:0 11px;border:1px solid var(--linkx-line-strong);border-radius:11px;color:var(--linkx-ink);background:var(--linkx-paper-soft);font-size:12px}
.chat-send{min-width:62px;height:38px;margin:0;padding:0;border:0;border-radius:11px;color:#fff;background:var(--linkx-blue);font-size:12px}
.chat-send[disabled]{opacity:.5}
@media (max-width:640px){
  .watch-content{padding:12px 12px 28px}
  .watch-actions{grid-template-columns:1fr}
  .mic-panel{display:none}
  .player{min-height:0;height:auto;aspect-ratio:16/9}
}
@media (min-width:960px){
  .watch-content{width:min(1440px,calc(100% - 48px));max-width:none;margin:0 auto;padding:20px 0 48px;display:grid;grid-template-columns:minmax(0,1fr) 400px;grid-template-rows:auto auto minmax(0,1fr) auto;grid-template-areas:"brand brand" "heading heading" "player side" "actions actions";column-gap:22px;row-gap:14px;align-items:stretch}
  .watch-brand{grid-area:brand}
  .watch-heading{grid-area:heading}
  .player-shell{grid-area:player;min-height:0}
  .state{grid-area:player;align-self:end}
  .watch-side{grid-area:side;display:flex;flex-direction:column;gap:12px;min-height:420px;max-height:min(64vh,680px)}
  .player{height:min(64vh,680px);min-height:420px}
  .chat-card{flex:1;min-height:0}
  .chat-list{flex:1;height:0;min-height:160px}
  .watch-actions{grid-area:actions;max-width:none;width:100%;grid-template-columns:200px 160px;justify-content:start}
}
@media (min-width:1280px){
  .watch-content{grid-template-columns:minmax(0,1fr) 440px;column-gap:28px}
  .player{height:min(66vh,720px)}
  .watch-side{max-height:min(66vh,720px)}
}
.watch-page.desktop-live-watch{height:100%;min-height:0;flex:1;overflow:hidden;background:#f7f9fc;font-family:var(--linkx-font-sans)}.desktop-live-watch .watch-content{height:100%;width:100%;max-width:none;padding:20px;box-sizing:border-box;display:grid;grid-template-columns:minmax(0,1fr) 330px;grid-template-rows:54px minmax(0,1fr) 44px;gap:14px 20px;overflow:hidden}.desktop-live-watch .watch-brand{display:none}.desktop-live-watch .watch-heading{grid-column:1;grid-row:1;align-items:center}.desktop-live-watch .watch-title{font-size:18px}.desktop-live-watch .watch-id{font-size:12px;color:#65758b}.desktop-live-watch .player-shell{grid-column:1;grid-row:2;margin:0;min-height:0;height:100%;aspect-ratio:auto;border-radius:10px;background:#0d192c}.desktop-live-watch .player{height:100%;min-height:0;aspect-ratio:auto}.desktop-live-watch .watch-side{grid-column:2;grid-row:1 / 4;display:flex;flex-direction:column;min-height:0;gap:14px}.desktop-live-watch .mic-panel{padding:14px;border-radius:8px;border:1px solid #e5eaf1;box-shadow:none}.desktop-live-watch .chat-card{display:flex;flex-direction:column;flex:1;min-height:220px;padding:14px;border:1px solid #e5eaf1;border-radius:8px;box-shadow:none;background:#fff}.desktop-live-watch .chat-list{flex:1;min-height:0;height:0;margin-top:12px}.desktop-live-watch .chat-text{font-size:13px;line-height:1.7}.desktop-live-watch .chat-avatar{width:28px;height:28px;flex:none}.desktop-live-watch .chat-bubble{padding:9px 11px}.desktop-live-watch .watch-actions{grid-column:1;grid-row:3;display:flex;justify-content:flex-end;gap:10px;margin:0;padding:0}.desktop-live-watch .watch-actions button{flex:none;min-height:36px;height:36px;padding:0 14px;line-height:36px;font-size:13px;border-radius:7px}.desktop-live-watch .overlay-title{font-size:18px}.desktop-live-watch .overlay-copy{font-size:13px}.desktop-live-watch .mic-hint{font-size:12px;line-height:1.7}.desktop-live-watch .mic-actions{gap:8px}.desktop-live-watch .mic-actions button{min-height:32px;height:auto;padding:6px 10px;line-height:1.5;font-size:12px;border-radius:6px}.desktop-live-watch .guest-screen-preview{max-height:100px}@media(max-width:1050px){.desktop-live-watch .watch-content{grid-template-columns:minmax(0,1fr) 280px;padding:12px;gap:12px}}
</style>
<style scoped>
.desktop-live-watch .watch-content { grid-template-areas: none; margin: 0; min-width: 0; }
.desktop-live-watch .watch-heading,
.desktop-live-watch .watch-heading-copy { min-width: 0; }
.desktop-live-watch .watch-title { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.desktop-live-watch .watch-id { overflow-wrap: anywhere; }
.desktop-live-watch .watch-status { flex: none; white-space: nowrap; }
.desktop-live-watch .watch-side { min-width: 0; max-height: none; overflow-y: auto; }
.desktop-live-watch .state { grid-column: 1; grid-row: 2; align-self: center; z-index: 1; }
.desktop-live-watch .watch-actions { min-width: 0; }
.desktop-live-watch .watch-actions button { white-space: nowrap; }
.desktop-watch-discussion{flex:1;min-height:220px}
</style>

<script module="appLive" lang="renderjs">
export default {
  methods: {
    play(url, _old, owner) {
      const root = document.getElementById('live-app-render')
      if (!root) return
      let video = root.querySelector('video')
      if (!url) {
        if (video) {
          video.pause()
          video.removeAttribute('src')
          video.load()
        }
        return
      }
      if (!video) {
        video = document.createElement('video')
        video.setAttribute('playsinline', 'true')
        video.setAttribute('webkit-playsinline', 'true')
        video.controls = true
        video.autoplay = true
        video.style.width = '100%'
        video.style.height = '100%'
        video.style.background = '#071428'
        video.addEventListener('playing', () => owner && owner.callMethod('onAppPlay'))
        video.addEventListener('error', () => {
          const code = video.error ? video.error.code : 0
          owner && owner.callMethod('onAppPlayerError', { detail: { errMsg: 'html5-' + code } })
        })
        root.appendChild(video)
      }
      if (video.getAttribute('data-src') === url) return
      video.setAttribute('data-src', url)
      video.src = url
      const started = video.play()
      if (started && typeof started.catch === 'function') started.catch(() => {})
    },
  },
}
</script>
