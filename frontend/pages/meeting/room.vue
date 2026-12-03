<template>
  <!-- Keep a real host in the page on Android. App-Plus can evaluate
       renderjs bindings before a v-if branch is mounted and otherwise try
       to call setAttribute on its comment placeholder during quick-meeting
       navigation. The web layer is display-hidden on Android while the
       native meeting surface remains the only visible UI. -->
  <view v-show="!androidNative && !(iosNative && !webVideoMeetingActive)" class="meeting-room" :class="{ 'desktop-meeting': desktopMode, 'web-meeting': !isNativeAppRuntime(), 'with-discussion': discussionVisible, 'platform-ios': iosNative, 'native-video-layer': iosVideoLayerActive, 'native-meeting-mode': iosNative && !webVideoMeetingActive }" :web-trtc-command="webTRTCCommand" :change:web-trtc-command="trtcRender.onCommand" @click="resumeWebPlayback">
    <view class="meeting-header" :class="{ 'desktop-meeting-heading': desktopMode }">
      <view class="header-back" @click="leave"><text>‹</text></view>
      <view class="header-copy"><text class="eyebrow">LINKX MEETING</text><text class="meeting-title">{{ title || '会议' }}</text><text class="meeting-meta">会议号 {{ code }} · {{ stateText }}</text></view>
      <view class="header-count"><text>{{ members.length }}</text><text>人</text><text class="header-rename" @click.stop="renameSelf">改备注</text></view>
    </view>
    <view class="meeting-stage" :class="{ 'has-screen': screenShare.active && !nativeSelfScreenShare, 'self-screen': nativeSelfScreenShare, 'native-video-active': isNativeAppRuntime() && (camera || screenShare.active) }">
      <view v-if="screenShare.active && !nativeSelfScreenShare" ref="screenStageEl" class="screen-share-stage" :class="{ 'screen-fullscreen': screenFullscreen }"><view id="meeting-screen-video" ref="screenVideoEl" class="screen-video"></view><view v-if="!screenVideoReady" class="screen-placeholder"><text class="screen-icon">▣</text><text>{{ screenShare.user_id === uid ? '正在共享屏幕' : '有人正在共享屏幕' }}</text><text class="screen-owner">{{ screenShare.user_id === uid ? '我' : screenShare.user_id }}</text></view><view class="screen-badge"><text>共享屏幕</text><text>{{ screenShare.user_id === uid ? '我' : screenShare.user_id }}</text></view><view class="screen-actions"><button class="screen-action" @click.stop="toggleScreenFullscreen">{{ screenFullscreen ? '退出全屏' : '全屏' }}</button><button v-if="isNativeAppRuntime()" class="screen-action" @click.stop="toggleScreenLandscape">{{ screenLandscape ? '竖屏' : '横屏' }}</button></view></view>
      <view v-if="nativeSelfScreenShare" class="screen-self-status"><text>正在共享屏幕</text><text>切换到其他 App 可共享其他内容</text></view>
      <view v-if="!screenShare.active && !members.length" class="stage-empty"><view class="empty-icon">◉</view><text>等待其他成员加入</text><text class="empty-hint">点击“邀请”分享会议给好友或群组</text></view>
      <scroll-view scroll-y class="member-grid" :class="{ 'screen-grid-hidden': screenShare.active && !nativeSelfScreenShare }" @scroll="syncNativeMeetingVideoLayout"><view v-for="member in members" :key="member.id" class="member-tile" :class="{ speaking: member.speaking, 'video-enabled': member.video }"><view v-if="member.video" :id="videoViewId(member.id)" class="member-video"></view><image v-else-if="member.avatar" class="member-avatar member-avatar-image" :src="member.avatar" mode="aspectFill"></image><view v-else class="member-avatar">{{ (member.name || member.id || '?').slice(0, 1).toUpperCase() }}</view><view class="member-name"><text>{{ member.name || member.id }}</text><text v-if="member.id === uid">（我）</text></view><view class="member-status"><text>{{ member.muted ? '麦克风已关' : '麦克风已开' }}</text></view></view></scroll-view>
    </view>
    <view class="meeting-status"><view class="status-dot" :class="state"></view><text>{{ stateText }}</text><text class="elapsed">{{ elapsedText }}</text><text v-if="remainingMs > 0" class="countdown" :class="{ warning: remainingWarning }">剩余 {{ remainingText }}</text></view>
    <DesktopDiscussion v-if="desktopMode" class="desktop-meeting-discussion" :messages="discussionMessages" :context-key="desktopOwner + ':' + meetingId" :active="desktopActive" :disabled="state !== 'connected'" :send="sendDesktopDiscussion" />
    <view v-if="discussionVisible && !desktopMode" class="discussion-panel" @click.stop><view class="discussion-header"><text>会议讨论</text><text class="discussion-count">{{ discussionMessages.length }}</text><text class="discussion-close" @click="discussionVisible = false">×</text></view><scroll-view scroll-y class="discussion-list" :scroll-into-view="discussionScrollTarget"><view v-if="!discussionMessages.length" class="discussion-empty">暂无讨论，开始聊两句吧</view><view v-for="item in discussionMessages" :key="item.id" class="discussion-message" :class="{ mine: item.self }"><view class="discussion-avatar">{{ (item.userName || item.userId || '?').slice(0, 1).toUpperCase() }}</view><view class="discussion-bubble"><text class="discussion-author">{{ item.self ? '我' : (item.userName || item.userId) }}</text><text class="discussion-text">{{ item.text }}</text><text class="discussion-time">{{ item.time }}</text></view></view><view id="meeting-discussion-bottom" style="height: 1px"></view></scroll-view><view class="discussion-composer"><image class="discussion-at" src="/static/meeting-icons/at.png" mode="aspectFit" /><input v-model="discussionDraft" class="discussion-input" maxlength="500" confirm-type="send" placeholder="说点什么…" @confirm="sendDiscussionMessage" /><view class="discussion-send" :class="{ disabled: !discussionDraft.trim() }" @click="sendDiscussionMessage"><image class="discussion-send-icon" src="/static/meeting-icons/send.png" mode="aspectFit" /></view></view></view>
    <view v-if="host && manage" class="member-panel"><view class="panel-heading"><text>成员管理</text><text>{{ members.length }} 人</text></view><scroll-view scroll-y class="member-list"><view v-for="member in members" :key="member.id" class="panel-member"><image v-if="member.avatar" class="panel-avatar panel-avatar-image" :src="member.avatar" mode="aspectFill"></image><view v-else class="panel-avatar">{{ (member.name || member.id || '?').slice(0, 1).toUpperCase() }}</view><view class="panel-member-copy"><text>{{ member.name || member.id }}{{ member.id === uid ? '（我）' : '' }}</text><text v-if="member.id === uid" class="host-tag">主持人</text></view><view class="panel-member-actions"><button v-if="member.id === uid" class="rename-btn" @click="renameSelf">改备注</button><button v-if="member.id !== uid" class="remove-btn" @click="kick(member)">移除</button></view></view></scroll-view></view>
    <view v-if="moreVisible" class="more-panel">
      <view class="more-item" @click="toggleScreenShare"><image class="more-png" src="/static/meeting-icons/share.png" mode="aspectFit" /><text>{{ screenShare.active && screenShare.user_id === uid ? '停止共享' : '共享屏幕' }}</text></view>
      <view class="more-item" @click="openInviteChooser"><image class="more-png" src="/static/meeting-icons/invite.png" mode="aspectFit" /><text>邀请</text></view>
      <view class="more-item" @click="toggleSpeaker"><image class="more-png" :src="speaker ? '/static/meeting-icons/speaker.png' : '/static/meeting-icons/speaker-off.png'" mode="aspectFit" /><text>{{ speaker ? '扬声器' : '听筒' }}</text></view>
      <view class="more-item" @click="switchCamera"><image class="more-png" src="/static/meeting-icons/flip.png" mode="aspectFit" /><text>翻转摄像头</text></view>
      <view v-if="host" class="more-item" @click="muteAll"><image class="more-png" src="/static/meeting-icons/mute-all.png" mode="aspectFit" /><text>{{ muteAllActive ? '取消全员静音' : '全员静音' }}</text></view>
      <view class="more-item" @click="minimizeMeeting"><image class="more-png" src="/static/meeting-icons/door.png" mode="aspectFit" /><text>缩小会议</text></view>
    </view>
    <view v-if="desktopMode" class="desktop-meeting-actions"><button :disabled="desktopBusy" @click="desktopControl(toggleScreenShare)">{{ screenShare.active && screenShare.user_id === uid ? '停止共享' : '共享屏幕' }}</button><button @click="openInviteChooser">邀请参会</button><button v-if="host" :disabled="desktopBusy" @click="desktopControl(muteAll)">{{ muteAllActive ? '允许自行开麦' : '全员静音' }}</button><button v-if="host && screenShare.active && screenShare.user_id !== uid" :disabled="desktopBusy" @click="desktopControl(forceStopScreenShare)">停止成员共享</button></view>
    <div v-if="desktopMode" class="meeting-controls desktop-native-controls"><button :disabled="desktopBusy || state !== 'connected'" :aria-pressed="!muted" @click="desktopControl(toggleMute)">{{ muted ? '开启麦克风' : '关闭麦克风' }}</button><button :disabled="desktopBusy || state !== 'connected'" :aria-pressed="camera" @click="desktopControl(toggleCamera)">{{ camera ? '关闭摄像头' : '开启摄像头' }}</button><button :aria-pressed="manage" @click="manage = !manage">参会成员 · {{ members.length }}</button><button class="desktop-leave" :disabled="desktopBusy" @click="desktopControl(leave)">离开会议</button></div>
    <aside v-if="desktopMode && manage" class="desktop-members"><header><h3>参会成员 · {{ members.length }}</h3><button @click="manage = false">关闭</button></header><ul><li v-for="member in members" :key="member.id"><div><strong>{{ member.name || member.id }}{{ member.id === uid ? '（我）' : '' }}</strong><small>{{ member.role === 'host' ? '主持人 · ' : '' }}{{ member.muted ? '已静音' : '麦克风已开' }}</small></div><button v-if="member.id === uid" :disabled="desktopBusy" @click="desktopControl(renameSelf)">改名</button><button v-else-if="host" :disabled="desktopBusy" @click="desktopKick(member)">移除</button></li></ul></aside>
    <view v-if="!desktopMode" class="meeting-controls">
      <view class="control-item" :class="{ off: muted }" @click="toggleMute"><image class="control-png" :src="muted ? '/static/meeting-icons/mic-off.png' : '/static/meeting-icons/mic.png'" mode="aspectFit" /><text>{{ muted ? '取消静音' : '静音' }}</text></view>
      <view class="control-item" :class="{ off: !camera }" @click="toggleCamera"><image class="control-png" :src="camera ? '/static/meeting-icons/cam.png' : '/static/meeting-icons/cam-off.png'" mode="aspectFit" /><text>{{ camera ? '关闭视频' : '开启视频' }}</text></view>
      <view class="control-item" :class="{ active: manage }" @click="manage = !manage; moreVisible = false"><image class="control-png" src="/static/meeting-icons/members.png" mode="aspectFit" /><text>成员</text></view>
      <view class="control-item" :class="{ active: discussionVisible }" @click="discussionVisible = true; moreVisible = false; manage = false"><image class="control-png" src="/static/meeting-icons/chat.png" mode="aspectFit" /><text>讨论</text></view>
      <view class="control-item" :class="{ active: moreVisible }" @click="moreVisible = !moreVisible; manage = false"><image class="control-png" src="/static/meeting-icons/more.png" mode="aspectFit" /><text>更多</text></view>
      <view class="control-item leave-control" @click="leave"><image class="control-png hangup-png" src="/static/meeting-icons/hangup.png" mode="aspectFit" /><text>结束</text></view>
    </view>
    <view v-if="passwordGateVisible" class="password-gate" @click.stop>
      <view class="password-gate-card">
        <text class="password-gate-title">请输入会议密码</text>
        <text class="password-gate-hint">{{ passwordGateHint || '验证通过后才会连接会议' }}</text>
        <input v-model="passwordGateInput" class="password-gate-input" password maxlength="64" placeholder="会议密码" confirm-type="done" @confirm="submitPasswordGate" />
        <view class="password-gate-actions">
          <button class="password-gate-cancel" @click="cancelPasswordGate">取消</button>
          <button class="password-gate-join" @click="submitPasswordGate">加入会议</button>
        </view>
      </view>
    </view>
  </view>
</template>

<!-- #ifdef APP-PLUS -->
<script module="trtcRender" lang="renderjs">
import TRTC from 'trtc-sdk-v5'

export default {
  data() {
    return {
      rtc: null,
      currentCommand: 0,
      disposed: false,
      localVideoStarted: false,
      screenPublisherUserId: '',
      streamMain: TRTC.TYPE.STREAM_TYPE_MAIN,
      streamSub: TRTC.TYPE.STREAM_TYPE_SUB,
    }
  },
  mounted() { this.disposed = false },
  beforeDestroy() { this.disposed = true; this.disconnect() },
  methods: {
    emit(type, data = {}) {
      if (this.disposed) return
      try { this.$ownerInstance?.callMethod('onWebTRTCEvent', { type, data }) } catch {}
    },
    isScreenPublisher(userId) {
      const id = String(userId || '')
      return Boolean(id && (id === this.screenPublisherUserId || id.startsWith('screen_')))
    },
    isOwnScreenPublisher(userId) {
      return Boolean(this.screenPublisherUserId && String(userId || '') === this.screenPublisherUserId)
    },
    async waitForElement(id, retries = 80) {
      for (let index = 0; index < retries; index += 1) {
        if (this.disposed) return null
        const element = document.getElementById(id)
        if (element) return element
        await new Promise((resolve) => setTimeout(resolve, 50))
      }
      return null
    },
    async waitForRemoteVideoTrack(userId, streamType, timeout = 1400) {
      const startedAt = Date.now()
      while (!this.disposed && Date.now() - startedAt < timeout) {
        try {
          const track = this.rtc?.getVideoTrack?.({ userId, streamType })
          if (track && track.readyState !== 'ended') return track
        } catch {}
        await new Promise((resolve) => setTimeout(resolve, 100))
      }
      throw new Error(`远端${streamType === this.streamSub ? '共享屏幕' : '视频'}轨道未收到`)
    },
    async playRemote(event) {
      const userId = String(event?.userId || '')
      const rawStreamType = event?.streamType || this.streamMain
      const streamType = rawStreamType === this.streamSub || rawStreamType === 'sub' || rawStreamType === 'auxiliary' ? this.streamSub : this.streamMain
      if (!userId || !this.rtc) return
      if (streamType === this.streamSub && this.isOwnScreenPublisher(userId)) return
      if (streamType !== this.streamSub && this.isScreenPublisher(userId)) return
      this.emit('remote-video-available', { userId, streamType })
      const viewId = streamType === this.streamSub ? 'meeting-screen-video' : `meeting-video-${userId.replace(/[^a-zA-Z0-9_-]/g, '_')}`
      const view = await this.waitForElement(viewId)
      if (!view || this.disposed) return
      let lastError
      for (let attempt = 0; attempt < 3; attempt += 1) {
        try {
          await this.rtc.startRemoteVideo({ userId, streamType, view, option: { fillMode: streamType === this.streamSub ? 'contain' : 'cover' } })
          // TRTC resolves startRemoteVideo() even when userId is not currently
          // published.  Confirm that a real MediaStreamTrack arrived before
          // reporting success; this is especially important for the two
          // possible screen-share publisher IDs (H5 and native iOS).
          if (streamType === this.streamSub) await this.waitForRemoteVideoTrack(userId, streamType)
          view.querySelectorAll?.('video')?.forEach((video) => { video.autoplay = true; video.playsInline = true; video.controls = false; video.muted = true; void video.play().catch(() => {}) })
          this.emit('remote-video-started', { userId, streamType })
          return
        } catch (error) {
          lastError = error
          if (attempt < 2) await new Promise((resolve) => setTimeout(resolve, 250 * (attempt + 1)))
        }
      }
      this.emit('remote-video-error', { message: lastError?.message || '远端视频播放失败', userId, streamType })
    },
    async enter(payload = {}, requestId = '') {
      if (!payload?.sdkAppID || !payload?.userID || !payload?.userSig || !payload?.roomID) throw new Error('腾讯 TRTC 凭证不完整')
      this.disconnect()
      this.rtc = TRTC.create()
      this.screenPublisherUserId = String(payload.screenPublisherUserId || '')
      this.rtc.on(TRTC.EVENT.REMOTE_USER_ENTER, ({ userId }) => { if (!this.isScreenPublisher(userId)) this.emit('remote-user-enter', { userId }) })
      this.rtc.on(TRTC.EVENT.REMOTE_USER_EXIT, ({ userId }) => { if (!this.isScreenPublisher(userId)) this.emit('remote-user-exit', { userId }) })
      this.rtc.on(TRTC.EVENT.REMOTE_AUDIO_AVAILABLE, ({ userId }) => { if (!this.isScreenPublisher(userId)) this.emit('remote-audio-available', { userId }) })
      this.rtc.on(TRTC.EVENT.REMOTE_AUDIO_UNAVAILABLE, ({ userId }) => { if (!this.isScreenPublisher(userId)) this.emit('remote-audio-unavailable', { userId }) })
      this.rtc.on(TRTC.EVENT.REMOTE_VIDEO_AVAILABLE, (event) => { void this.playRemote(event) })
      this.rtc.on(TRTC.EVENT.REMOTE_VIDEO_UNAVAILABLE, ({ userId, streamType }) => this.emit('remote-video-unavailable', { userId, streamType }))
      this.rtc.on(TRTC.EVENT.AUTOPLAY_FAILED, (event) => this.emit('autoplay-failed', event || {}))
      this.rtc.on(TRTC.EVENT.ERROR, (error) => this.emit('error', { message: error?.message || 'TRTC Web 错误' }))
      this.rtc.on(TRTC.EVENT.KICKED_OUT, () => this.emit('kicked-out', {}))
      await this.rtc.enterRoom({ sdkAppId: Number(payload.sdkAppID), userId: String(payload.userID), userSig: String(payload.userSig), roomId: Number(payload.roomID), scene: TRTC.TYPE.SCENE_RTC, autoReceiveAudio: true, autoReceiveVideo: true })
      await this.rtc.startLocalAudio({ publish: true, mute: Boolean(payload.muted) })
      this.emit('ready', { requestId })
    },
    async onCommand(command = {}) {
      if (this.disposed || !command?.serial || command.serial === this.currentCommand) return
      this.currentCommand = command.serial
      const requestId = String(command.requestId || '')
      try {
        if (command.action === 'enter') await this.enter(command.payload || {}, requestId)
        else if (!this.rtc) throw new Error('Web TRTC 尚未入房')
        else if (command.action === 'camera') {
          const enabled = Boolean(command.payload?.enabled)
          if (enabled) {
            const view = await this.waitForElement(String(command.payload?.viewId || ''))
            if (!view) throw new Error('本机视频容器未就绪')
            await this.rtc.startLocalVideo({ view, publish: true, option: { useFrontCamera: command.payload?.useFrontCamera !== false, fillMode: 'cover', mirror: 'view' } })
            this.localVideoStarted = true
          } else if (this.localVideoStarted) {
            await this.rtc.stopLocalVideo()
            this.localVideoStarted = false
          }
          this.emit('command-complete', { requestId, action: command.action, enabled })
        } else if (command.action === 'mute') {
          await this.rtc.updateLocalAudio({ mute: Boolean(command.payload?.muted) })
          this.emit('command-complete', { requestId, action: command.action })
        } else if (command.action === 'switch-camera') {
          if (!this.localVideoStarted) throw new Error('本机摄像头尚未开启')
          await this.rtc.updateLocalVideo({ option: { useFrontCamera: command.payload?.useFrontCamera !== false } })
          this.emit('command-complete', { requestId, action: command.action })
        } else if (command.action === 'remote-screen') {
          const userIds = Array.isArray(command.payload?.userIds)
            ? command.payload.userIds.map((id) => String(id || '')).filter((id) => id && !this.isOwnScreenPublisher(id))
            : []
          if (!userIds.length) throw new Error('共享屏幕发布者未确定')
          let started = false
          let lastError
          const view = await this.waitForElement('meeting-screen-video')
          if (!view) throw new Error('共享屏幕容器未就绪')
          for (const userId of userIds) {
            for (let attempt = 0; attempt < 3; attempt += 1) {
              try {
                await this.rtc.startRemoteVideo({ userId, streamType: this.streamSub, view, option: { fillMode: 'contain' } })
                await this.waitForRemoteVideoTrack(userId, this.streamSub, 1100)
                view.querySelectorAll?.('video')?.forEach((video) => { video.autoplay = true; video.playsInline = true; video.controls = false; video.muted = true; void video.play().catch(() => {}) })
                this.emit('remote-video-started', { userId, streamType: this.streamSub })
                started = true
                break
              } catch (error) {
                lastError = error
                if (attempt < 2) await new Promise((resolve) => setTimeout(resolve, 250 * (attempt + 1)))
              }
            }
            if (started) break
          }
          if (!started) throw lastError || new Error('远端共享屏幕尚未发布')
          this.emit('command-complete', { requestId, action: command.action, userId: userIds.find((id) => id) || '' })
        } else if (command.action === 'stop') {
          this.disconnect()
          this.emit('command-complete', { requestId, action: command.action })
        }
      } catch (error) {
        this.emit('command-error', { requestId, action: command.action, message: error?.message || 'Web TRTC 操作失败' })
      }
    },
    disconnect() {
      if (!this.rtc) return
      try { this.rtc.exitRoom() } catch {}
      try { this.rtc.destroy() } catch {}
      this.rtc = null
      this.localVideoStarted = false
      this.screenPublisherUserId = ''
    },
  },
}
</script>
<!-- #endif -->

<script setup>
import { computed, nextTick, onMounted, onUnmounted, ref, watch } from 'vue'
import { onLoad, onReady, onShow, onUnload } from '@dcloudio/uni-app'
import * as originalMeetingApi from '@/api/meeting.js'
import { isMeetingPasswordError, meetingJoinNeedsPassword } from '@/api/meeting.js'
import { createDesktopMediaBusiness } from '@/desktop/services/desktopMediaBusiness.js'
import { createDesktopMediaApi } from '@/desktop/services/desktopMediaApi.js'
import DesktopDiscussion from '@/desktop/components/DesktopDiscussion.vue'
import { createDesktopDiscussionSender } from '@/desktop/services/desktopDiscussion.js'
import { getIMUserID, getAuthSessionID } from '@/utils/storage.js'
import { getUserInfo as getMeetingUserInfo } from '@/api/user.js'
import { createCustomMessage, getOneConversation, sendMessage as sdkSendMessage } from '@/composables/useIMSDK.js'
import { SessionType, CustomType } from '@/config/constants.js'
import { isNativeAppRuntime, isAndroidAppRuntime, isIOSAppRuntime, getNativeTRTCEngine, bindNativeTRTCEvents, enterNativeTRTCRoom, mountNativeTRTCVideo, releaseNativeTRTCEngine, setNativeTRTCControlsVisible, setNativeTRTCVideoVisible, setNativeTRTCScreenFullscreen, setNativeTRTCRemoteScreen, setNativeMeetingStageFrame, setNativeMeetingMemberFrames, updateNativeMeetingMember as updateNativeMeetingMemberBridge, removeNativeMeetingMember, clearNativeMeetingMembers, setNativeMeetingMemberOrder, setNativeMeetingMemberVideo, muteAllNativeRemoteAudio, requestNativeTRTCScreenCapture, stopNativeTRTCScreenCapture, releaseNativeTRTCScreenPublisher, stopNativeRemoteScreen, clearNativeRemoteScreen, openNativeMeetingUI, closeNativeMeetingUI, setNativeMeetingVisible, setNativeMeetingStatus, setNativeMeetingTiming, setNativeMeetingButtonState, setNativeMeetingMoreState, appendNativeMeetingDiscussion, clearNativeMeetingDiscussion, clearNativeMeetingDiscussionInput } from '@/services/native-trtc.js'
import { markMeetingMinimized, consumeMeetingSkipCleanup, isMeetingSessionMinimized, getMinimizedMeeting, clearMeetingMinimized } from '@/services/meeting-session.js'
import { showNativeMeetingMini, hideNativeMeetingMini } from '@/services/meeting-mini.js'
import { registerMeetingWebTRTCHandler, clearMeetingWebTRTCHandler } from '@/services/meeting-web-trtc-bridge.js'
import { loadWebTRTC } from '@/services/tencent-trtc-web.js'
import realtime from '@/services/system-realtime.js'
// #ifdef H5
import { Room, RoomEvent, Track, createLocalScreenTracks } from 'livekit-client'
// The renderjs module is App-only, but the template binding is still evaluated by H5.
// Keep a no-op H5 binding so the meeting route can render normally in a browser.
const trtcRender = { onCommand() {} }
// #endif

const uid = getIMUserID(); const code = ref(''); const meetingId = ref(''); const title = ref(''); const limit = ref(20); const role = ref('participant'); const members = ref([]); const muted = ref(true); const muteAllActive = ref(false); const camera = ref(false); const speaker = ref(true); const manage = ref(false); const moreVisible = ref(false); const discussionVisible = ref(true); const discussionDraft = ref(''); const discussionMessages = ref([]); const discussionLastId = ref(0); const discussionSending = ref(false); const state = ref('connecting'); const elapsed = ref(0); const remainingMs = ref(0); const serverOffsetMs = ref(0); const deadlineMs = ref(0); const fiveMinuteWarned = ref(false); const screenShare = ref({ active: false, user_id: '', publisher_user_ids: [], event_id: 0 }); const screenVideoReady = ref(false); const screenVideoSource = ref(null); const screenVideoEl = ref(null); const screenStageEl = ref(null); const screenFullscreen = ref(false); const screenLandscape = ref(false); const lastMuteAllEvent = ref(0); const hasJoinedOnce = ref(false)
const props = defineProps({ desktopActive: {type:Boolean,default:true}, desktopMode: { type: Boolean, default: false }, desktopOptions: { type: Object, default: () => ({}) } })
const desktopEmit = defineEmits(['close', 'invite'])
const desktopOwner = `${getIMUserID()}|${getAuthSessionID()}`
const desktopBusy = ref(false)
async function desktopControl(action) { if(desktopBusy.value || !desktopCurrent()) return; desktopBusy.value=true; try { await action() } finally { desktopBusy.value=false } }
async function desktopKick(member) { if(!host.value || desktopBusy.value || !desktopCurrent()) return; const answer = await uni.showModal({title:'移除参会成员',content:`确定将 ${member.name || member.id} 移出会议？`,confirmText:'移除'}); if(answer.confirm && desktopCurrent()) await desktopControl(()=>kick(member)) }
const desktopCurrent = () => !meetingDisposed && (!props.desktopMode || desktopOwner === `${getIMUserID()}|${getAuthSessionID()}`)
const {get:desktopGet,post:desktopPost,dispose:disposeDesktopBusiness} = createDesktopMediaBusiness(desktopCurrent)
const { ensureJoinableMeeting, joinMeeting, getMeetingParticipants, getMeetingStatus, getMeetingDiscussion, sendMeetingDiscussion, leaveMeeting, endMeeting, kickMeetingParticipant, muteAllMeetingParticipants, startMeetingScreenShare, stopMeetingScreenShare, forceStopMeetingScreenShare, renameMeetingParticipant } = createDesktopMediaApi({legacy:originalMeetingApi,desktop:()=>props.desktopMode,current:desktopCurrent,get:desktopGet,post:desktopPost,userId:()=>uid})
const nativeMeetingMemberIDs = new Set()
const meetingPassword = ref('')
const passwordGateVisible = ref(false)
const passwordGateInput = ref('')
const passwordGateHint = ref('')
let passwordGateResolver = null
function collectMeetingPassword(hint = '') {
  passwordGateHint.value = hint
  passwordGateInput.value = ''
  passwordGateVisible.value = true
  state.value = 'need-password'
  return new Promise((resolve) => { passwordGateResolver = resolve })
}
function submitPasswordGate() {
  const value = String(passwordGateInput.value || '').trim()
  if (!value) { uni.showToast({ title: '请输入会议密码', icon: 'none' }); return }
  passwordGateVisible.value = false
  const resolve = passwordGateResolver
  passwordGateResolver = null
  resolve?.(value)
}
function cancelPasswordGate() {
  passwordGateVisible.value = false
  const resolve = passwordGateResolver
  passwordGateResolver = null
  resolve?.(null)
}
async function joinMeetingWithPassword(requestedDisplayName) {
  for (;;) {
    if (!desktopCurrent()) return null
    const previewResponse = await ensureJoinableMeeting(code.value)
    const preview = previewResponse?.data || previewResponse || {}
    if (!desktopCurrent()) return null
    if (meetingJoinNeedsPassword(preview, uid) && !String(meetingPassword.value || '').trim()) {
      const entered = await collectMeetingPassword()
      if (!desktopCurrent()) return null
      if (!entered) throw new Error('已取消加入')
      meetingPassword.value = entered
    }
    try {
      return await joinMeeting({ meeting_code: code.value, password: meetingPassword.value, display_name: requestedDisplayName }, { silent: true })
    } catch (error) {
      if (!isMeetingPasswordError(error)) throw error
      meetingPassword.value = ''
      uni.showToast({ title: error?.message || '会议密码错误', icon: 'none' })
      const entered = await collectMeetingPassword('会议密码错误，请重新输入')
      if (!desktopCurrent()) return null
      if (!entered) throw new Error('已取消加入')
      meetingPassword.value = entered
    }
  }
}
const iosNative = isIOSAppRuntime()
const androidNative = isAndroidAppRuntime()
// Native app meetings use the platform TRTC implementation.  Android already
// renders the complete meeting surface natively; iOS uses the same native
// media path while the Vue layer remains responsible for business controls
// and meeting state during this migration.
const preferWebVideoMeeting = !isNativeAppRuntime()
const webVideoMeetingActive = ref(false)
const nativeSelfScreenShare = computed(() => isNativeAppRuntime() && !webVideoMeetingActive.value && screenShare.value.active && screenShare.value.user_id === uid)
const iosVideoLayerActive = computed(() => iosNative && !webVideoMeetingActive.value && (camera.value || members.value.some((member) => member.video) || screenShare.value.active))
const webTRTCCommand = ref({ serial: 0, action: 'idle', requestId: '', payload: {} })
let timer = null; let discussionTimer = null; let discussionSyncing = false; let discussionSyncQueued = false; let discussionHistoryLoaded = false; let discussionSyncToken = 0; let mediaRoom = null; let localScreenTracks = []
let realtimeUnsubscribe = null
let realtimeEventUnsubscribe = null
let realtimeTerminalUnsubscribe = null
let meetingMediaData = null
let mediaReconnectTimer = null
let mediaReconnectAttempts = 0
let meetingDisposed = false
let screenStopPromise = null
let meetingCleanupPromise = null
let meetingCleanupDone = false
// ReplayKit/TRTC can report the native start callback more than once while the
// broadcast extension is attaching. Keep the server-side state transition
// idempotent on the client so one tap produces one request.
let nativeScreenStatePublishing = false
let nativeScreenStatePublished = false
let nativeScreenShareRequestToken = 0
const nativeScreenSharePending = ref(false)
let nativeMeetingEventHandler = null
let inviteChooserOpening = false
let inviteChooserRouteActive = false
const meetingAvatarLocalPaths = new Map()
const meetingAvatarDownloads = new Map()
const meetingAvatarProfiles = new Map()
const meetingAvatarProfileRequests = new Map()
const meetingAvatarProfileMisses = new Set()

function meetingAvatarURL(member = {}) {
  return String(member?.avatar || member?.faceURL || member?.face_url || '').trim()
}

async function resolveMeetingMemberAvatar(userID, provided = '', previous = '') {
  const direct = String(provided || previous || '').trim()
  if (direct) {
    const key = String(userID)
    meetingAvatarProfiles.set(key, direct)
    meetingAvatarProfileMisses.delete(key)
    return direct
  }
  const key = String(userID)
  const cached = String(meetingAvatarProfiles.get(key) || '').trim()
  if (cached) return cached
  if (meetingAvatarProfileMisses.has(key)) return ''
  if (meetingAvatarProfileRequests.has(key)) return meetingAvatarProfileRequests.get(key)
  const request = getMeetingUserInfo(key).then((response) => {
    const avatar = String(response?.data?.avatar || response?.data?.faceURL || '').trim()
    if (avatar) meetingAvatarProfiles.set(key, avatar)
    else meetingAvatarProfileMisses.add(key)
    return avatar
  }).catch(() => {
    meetingAvatarProfileMisses.add(key)
    return ''
  }).finally(() => meetingAvatarProfileRequests.delete(key))
  meetingAvatarProfileRequests.set(key, request)
  try {
    return await request
  } catch { return '' }
}

function isLocalMeetingAvatarPath(value) {
  return /^(?:file:\/\/|\/|_doc\/|_documents\/|_downloads\/)/i.test(String(value || ''))
}

function normalizeNativeMeetingAvatarPath(value) {
  let path = String(value || '')
  if (!path) return ''
  // #ifdef APP-PLUS
  if (typeof plus !== 'undefined' && plus.io && /^\/?_(?:doc|documents|downloads)\//i.test(path)) {
    try { path = plus.io.convertLocalFileSystemURL(path.replace(/^\//, '')) || path } catch {}
  }
  // #endif
  return path
}

function nativeMeetingMemberPayload(member = {}) {
  const source = meetingAvatarURL(member)
  const localPath = normalizeNativeMeetingAvatarPath(member?.avatarLocalPath || meetingAvatarLocalPaths.get(source) || (isLocalMeetingAvatarPath(source) ? source : '') || '')
  return localPath ? { ...member, avatarLocalPath: localPath } : member
}

function updateNativeMeetingMember(member = {}) {
  if (!member?.id) return false
  const result = updateNativeMeetingMemberBridge(nativeMeetingMemberPayload(member))
  if (!isNativeAppRuntime()) return result
  const source = meetingAvatarURL(member)
  if (!source || isLocalMeetingAvatarPath(source) || meetingAvatarLocalPaths.has(source) || meetingAvatarDownloads.has(source)) return result
  const request = new Promise((resolve) => {
    uni.downloadFile({
      url: source,
      success: (response) => {
        const statusCode = Number(response?.statusCode || 0)
        const path = String(response?.tempFilePath || '')
        if (statusCode >= 200 && statusCode < 300 && path) {
          meetingAvatarLocalPaths.set(source, normalizeNativeMeetingAvatarPath(path))
          members.value.filter((item) => meetingAvatarURL(item) === source).forEach((current) => {
            updateNativeMeetingMemberBridge(nativeMeetingMemberPayload(current))
          })
        }
        resolve(path)
      },
      fail: () => resolve(''),
    })
  })
  meetingAvatarDownloads.set(source, request)
  void request.finally(() => meetingAvatarDownloads.delete(source))
  return result
}
let meetingPageReady = false
let resolveMeetingPageReady = null
const meetingPageReadyPromise = new Promise((resolve) => { resolveMeetingPageReady = resolve })
let iosScreenCredentials = null
let webTRTC = null
let webTRTCApi = null
let webFrontCamera = true
let webLocalAudioStarted = false
const webRemoteVideoStreams = new Map()
const webRemoteVideoSubscriptions = new Map()
const pendingWebTRTCCommands = new Map()
let webTRTCCommandSerial = 0
let screenSubscriptionPending = false
let screenSubscriptionTimer = null
let screenSubscriptionAttempts = 0
function sendWebTRTCCommand(action, payload = {}, timeout = 15000) {
  if (!iosNative || !webVideoMeetingActive.value && action !== 'enter') return Promise.reject(new Error('Web TRTC 桥接不可用'))
  const requestId = `${Date.now()}-${++webTRTCCommandSerial}`
  webTRTCCommand.value = { serial: webTRTCCommandSerial, action, requestId, payload }
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => { pendingWebTRTCCommands.delete(requestId); reject(new Error('Web TRTC 操作超时')) }, timeout)
    pendingWebTRTCCommands.set(requestId, { resolve, reject, timer })
  })
}
function onWebTRTCEvent(event = {}) {
  const type = String(event?.type || '')
  const detail = event?.data || {}
  if (type === 'ready') {
    const pending = pendingWebTRTCCommands.get(String(detail.requestId || ''))
    if (pending) { clearTimeout(pending.timer); pendingWebTRTCCommands.delete(String(detail.requestId)); pending.resolve(detail) }
    state.value = 'connected'
    return
  }
  if (type === 'command-complete' || type === 'command-error') {
    const requestId = String(detail.requestId || '')
    const pending = pendingWebTRTCCommands.get(requestId)
    if (pending) { clearTimeout(pending.timer); pendingWebTRTCCommands.delete(requestId); if (type === 'command-error') pending.reject(new Error(String(detail.message || 'Web TRTC 操作失败'))); else pending.resolve(detail) }
    return
  }
  const id = String(detail.userId || '')
  const screenPublisher = id.startsWith('screen_')
  if (type === 'remote-user-enter' && id && !screenPublisher) addMember(id)
  if (type === 'remote-user-exit' && id && !screenPublisher) { members.value = members.value.filter((member) => member.id !== id); webRemoteVideoStreams.delete(`${id}_${webTRTCApi?.TYPE?.STREAM_TYPE_MAIN || 'main'}`) }
  if (type === 'remote-audio-available' && id) { const member = members.value.find((item) => item.id === id); if (member) member.muted = false }
  if (type === 'remote-audio-unavailable' && id) { const member = members.value.find((item) => item.id === id); if (member) member.muted = true }
  if (type === 'remote-video-available' && id) {
    if (detail.streamType === 'sub' && id === String(iosScreenCredentials?.userID || '')) return
    if (detail.streamType === 'sub') {
      const ownPublisher = id === String(iosScreenCredentials?.userID || '')
      const owner = ownPublisher ? uid : (id.startsWith('screen_') ? screenShare.value.user_id : id)
      const publisherIds = Array.from(new Set([id, ...(screenShare.value.publisher_user_ids || [])].filter(Boolean)))
      screenShare.value = { ...screenShare.value, active: true, user_id: owner, publisher_user_ids: publisherIds }
    }
    else if (!screenPublisher) { addMember(id); const member = members.value.find((item) => item.id === id); if (member) member.video = true }
  }
  if (type === 'remote-video-started' && detail.streamType === 'sub') { screenVideoReady.value = true; screenSubscriptionAttempts = 0 }
  if (type === 'remote-video-error') {
    // A screen sub-stream can fail to attach while the WebView is mounting its
    // container.  Keep the meeting connected and leave the screen placeholder
    // visible; this is not a meeting-level connection failure.
    if (detail.streamType === 'sub') { screenVideoReady.value = false; scheduleScreenSubscription() }
    console.warn('[Meeting] Web TRTC remote video error:', detail)
    return
  }
  if (type === 'remote-video-unavailable' && id) {
    if (detail.streamType === 'sub') { screenVideoReady.value = false; applyScreenState({ active: false }) }
    else { const member = members.value.find((item) => item.id === id); if (member) member.video = false }
  }
  if (type === 'autoplay-failed') { console.warn('[Meeting] Web TRTC autoplay failed:', detail); uni.showToast({ title: '视频已连接，请点击页面播放', icon: 'none', duration: 2200 }) }
  if (type === 'kicked-out') {
    state.value = 'ended'
    void cleanupMeetingResources().finally(() => { uni.showToast({ title: '已被移出会议', icon: 'none' }) })
  }
  if (type === 'error') {
    console.warn('[Meeting] Web TRTC error:', detail)
    // Do not replace an already connected meeting with “连接失败” because a
    // screen-share sub-stream reported a transient WebView/TRTC error.
    if (screenShare.value.active && webVideoMeetingActive.value) return
    state.value = 'error'
  }
}
defineExpose({ onWebTRTCEvent, requestDesktopClose: leave })
registerMeetingWebTRTCHandler(onWebTRTCEvent)
const host = computed(() => role.value === 'host'); const stateText = computed(() => ({ connected: '已连接', connecting: '正在连接', reconnecting: '正在重连', error: '连接失败', ended: '会议已结束', 'need-password': '请输入会议密码' }[state.value] || '会议中')); const elapsedText = computed(() => `${String(Math.floor(elapsed.value / 60000)).padStart(2, '0')}:${String(Math.floor(elapsed.value / 1000) % 60).padStart(2, '0')}`)
function syncNativeMeetingStatus(status = stateText.value) { if (isNativeAppRuntime() && !webVideoMeetingActive.value) { setNativeMeetingStatus(status, members.value.length); setNativeMeetingTiming(elapsedText.value, remainingMs.value > 0 ? remainingText.value : '') } }
function syncNativeMeetingButtons() { if (!iosNative || webVideoMeetingActive.value) return; setNativeMeetingButtonState('mute', !muted.value); setNativeMeetingButtonState('camera', camera.value); setNativeMeetingButtonState('members', manage.value); setNativeMeetingButtonState('discussion', discussionVisible.value); setNativeMeetingButtonState('more', moreVisible.value); setNativeMeetingButtonState('leave', false); setNativeMeetingMoreState(screenShare.value.active && screenShare.value.user_id === uid, speaker.value, host.value && screenShare.value.active && screenShare.value.user_id !== uid, muteAllActive.value) }
const remainingText = computed(() => { const value = Math.max(0, Math.floor(remainingMs.value / 1000)); return `${String(Math.floor(value / 3600)).padStart(2, '0')}:${String(Math.floor(value / 60) % 60).padStart(2, '0')}:${String(value % 60).padStart(2, '0')}` })
const meetingStartedAt = ref('')
const meetingExpiresAt = ref('')
const timingActive = ref(false)
const scheduledStartMs = ref(0)
let clockPollAt = 0

function formatMeetingDateTime(value) {
  if (!value) return ''
  const raw = typeof value === 'number' ? value : Date.parse(String(value).replace(' ', 'T'))
  const date = new Date(raw)
  if (Number.isNaN(date.getTime())) return String(value)
  const pad = (n) => String(n).padStart(2, '0')
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())} ${pad(date.getHours())}:${pad(date.getMinutes())}`
}

function buildMeetingInviteText() {
  const topic = title.value || 'LINKX 会议'
  const start = formatMeetingDateTime(meetingStartedAt.value)
  const end = formatMeetingDateTime(meetingExpiresAt.value || (deadlineMs.value ? deadlineMs.value : ''))
  const time = start && end ? `${start} - ${end}` : (start || end || elapsedText.value)
  return `邀请你加入 LINKX 会议\n会议主题：${topic}\n会议时间：${time}\n会议号：${code.value}`
}
const remainingWarning = computed(() => remainingMs.value > 0 && remainingMs.value <= 10 * 60 * 1000)

function videoViewId(id) { return `meeting-video-${String(id || '').replace(/[^a-zA-Z0-9_-]/g, '_')}` }
function resumeWebPlayback() {
  if (typeof document === 'undefined') return
  document.querySelectorAll('.member-video video, .screen-video video').forEach((video) => { video.autoplay = true; video.playsInline = true; video.controls = false; video.muted = true; void video.play().catch(() => {}) })
}
async function subscribeRemoteCameraVideo(id, streamType, element, startRemoteVideo, resumeContainerPlayback) {
  const key = `${id}_${streamType}`
  const active = webRemoteVideoSubscriptions.get(key)
  if (active) return active
  const task = (async () => {
    let lastError
    for (let attempt = 0; attempt < 3; attempt += 1) {
      try {
        await Promise.race([
          startRemoteVideo({ userId: id, streamType, view: element, option: { fillMode: 'cover' } }),
          new Promise((_, reject) => setTimeout(() => reject(new Error('远端视频订阅超时')), 8000)),
        ])
        await waitForWebRemoteVideoTrack(id, streamType, 2200)
        resumeContainerPlayback(element, true)
        return
      } catch (error) {
        lastError = error
        try { await webTRTC?.stopRemoteVideo({ userId: id, streamType }) } catch {}
        if (attempt < 2) await new Promise(resolve => setTimeout(resolve, 160 * (attempt + 1)))
      }
    }
    throw lastError || new Error('远端视频订阅失败')
  })()
  webRemoteVideoSubscriptions.set(key, task)
  try { return await task } finally { if (webRemoteVideoSubscriptions.get(key) === task) webRemoteVideoSubscriptions.delete(key) }
}
function withMeetingMediaTimeout(task, timeout = 12000, message = '视频设备响应超时，请重试') {
  const pending = Promise.resolve(task)
  pending.catch(() => {})
  return Promise.race([
    pending,
    new Promise((_, reject) => setTimeout(() => reject(new Error(message)), timeout)),
  ])
}
function releaseWebTRTC() {
  if (screenSubscriptionTimer) { clearTimeout(screenSubscriptionTimer); screenSubscriptionTimer = null }
  screenSubscriptionPending = false
  screenSubscriptionAttempts = 0
  if (iosNative && webVideoMeetingActive.value) {
    void sendWebTRTCCommand('stop').catch(() => {})
    stopNativeTRTCScreenCapture()
    releaseNativeTRTCScreenPublisher()
    webVideoMeetingActive.value = false
  }
  iosScreenCredentials = null
  if (!webTRTC) return
  try { void webTRTC.exitRoom().finally(() => webTRTC?.destroy()) } catch {}
  webTRTC = null
  webTRTCApi = null
  webLocalAudioStarted = false
  webRemoteVideoStreams.clear()
  webRemoteVideoSubscriptions.clear()
}
// Kept as a compatibility shim for the existing onLoad branch. A failed H5
// media join must reach the outer initialization catch instead of presenting a
// fake meeting UI with only a local member and no media connection.
function scheduleTencentWebReconnect() {
  throw new Error('腾讯媒体连接失败，未进入会议')
}
function addMember(id, name = id, memberRole = 'participant', avatar = '') { if (!id) return; const key = String(id); if (members.value.some((member) => member.id === key)) return; const member = { id: key, name: String(name || id), avatar: String(avatar || ''), role: memberRole, video: false, muted: key === uid ? muted.value : true, speaking: false }; members.value.push(member); if (isNativeAppRuntime() && !webVideoMeetingActive.value) updateNativeMeetingMember(member); syncNativeMeetingStatus() }
function reconcileNativeMeetingMembers(nextMembers = []) {
  if (!isNativeAppRuntime() || webVideoMeetingActive.value) return
  const rows = Array.isArray(nextMembers) ? nextMembers : []
  const nextIDs = new Set(rows.map((member) => String(member?.id || '')).filter(Boolean))
  nativeMeetingMemberIDs.forEach((id) => { if (!nextIDs.has(id)) removeNativeMeetingMember(id) })
  nativeMeetingMemberIDs.clear()
  nextIDs.forEach((id) => nativeMeetingMemberIDs.add(id))
  rows.forEach((member) => updateNativeMeetingMember(member))
}
watch(members, (nextMembers) => { reconcileNativeMeetingMembers(nextMembers) }, { deep: true })
const discussionScrollTarget = ref('')
async function scrollDiscussionToLatest() {
  // Reset the same anchor so subsequent messages and a reopened panel scroll
  // again, but only after Vue has inserted the new rows.
  discussionScrollTarget.value = ''
  await nextTick()
  if (!discussionVisible.value || !discussionMessages.value.length) return
  discussionScrollTarget.value = 'meeting-discussion-bottom'
}
watch([discussionVisible, () => discussionMessages.value.length], scrollDiscussionToLatest, { flush: 'post' })
// The room can finish connecting before the discussion panel is opened. Load
// history when the panel actually becomes visible as well, so a transient
// first sync failure is retried without requiring the user to send a message.
watch(discussionVisible, (visible) => {
  if (visible && meetingId.value && !meetingDisposed && !discussionHistoryLoaded) void syncDiscussion(true)
})
function discussionTime(value) { const date = value ? new Date(String(value).replace(' ', 'T')) : new Date(); if (Number.isNaN(date.getTime())) return ''; return date.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' }) }
function upsertLocalMember(id, patch = {}) { const key = String(id || ''); if (!key) return null; const index = members.value.findIndex((member) => member.id === key); const previous = index >= 0 ? members.value[index] : null; const member = { id: key, name: String(patch.name ?? previous?.name ?? key), avatar: String(patch.avatar ?? previous?.avatar ?? ''), role: patch.role ?? previous?.role ?? (key === uid ? role.value : 'participant'), video: Boolean(patch.video ?? previous?.video ?? false), muted: key === uid ? Boolean(patch.muted ?? muted.value) : Boolean(patch.muted ?? previous?.muted ?? true), speaking: Boolean(patch.speaking ?? previous?.speaking ?? false) }; if (index >= 0) members.value.splice(index, 1, member); else members.value.push(member); if (isNativeAppRuntime() && !webVideoMeetingActive.value) { updateNativeMeetingMember(member); setNativeMeetingMemberOrder(members.value); syncNativeMeetingStatus(); syncNativeMeetingButtons() } return member }
async function renameSelf() { const me = members.value.find((member) => member.id === uid); const result = await new Promise((resolve) => uni.showModal({ title: '修改会议备注', editable: true, content: me?.name || '', placeholderText: '请输入会议内显示名称', confirmText: '保存', cancelText: '取消', success: resolve })); if (!result?.confirm) return; const displayName = String(result.content || '').trim(); if (!displayName) { uni.showToast({ title: '备注不能为空', icon: 'none' }); return } try { const response = await renameMeetingParticipant(meetingId.value, displayName); const saved = String(response?.data?.display_name || response?.display_name || displayName).trim() || displayName; upsertLocalMember(uid, { ...me, name: saved, role: me?.role || role.value, muted: muted.value, video: me?.video ?? camera.value }); if (isNativeAppRuntime() && !webVideoMeetingActive.value) members.value.forEach((member) => updateNativeMeetingMember(member)); void refresh(); uni.showToast({ title: '会议备注已更新', icon: 'success' }) } catch (error) { uni.showToast({ title: error?.message || '修改会议备注失败', icon: 'none' }) } }
function normalizeDiscussionMessage(message = {}) { const text = String(message.content ?? message.text ?? message.message_content ?? message.body ?? '').trim(); if (!text) return null; const userId = String(message.user_id ?? message.userId ?? message.sender_id ?? ''); const rawId = message.id ?? message.messageId ?? message.message_id; const messageId = String(rawId ?? `local-${userId || 'user'}-${Date.now()}`); const name = message.user_name ?? message.userName ?? message.nickname ?? userId ?? '参会者'; return { id: messageId, userId, userName: String(name || '参会者'), text, self: userId === String(uid), time: discussionTime(message.created_at ?? message.createdAt ?? message.created_time) } }
function replaceNativeDiscussionMessages() { if (!isNativeAppRuntime()) return; clearNativeMeetingDiscussion(); discussionMessages.value.forEach((item) => appendNativeMeetingDiscussion(item.id, item.userName, item.text, item.self, item.time)) }
function appendDiscussionMessage(message = {}) {
  const item = normalizeDiscussionMessage(message)
  if (!item) return false
  if (discussionMessages.value.some((row) => String(row.id) === String(item.id))) return false
  const duplicateIndex = discussionMessages.value.findIndex((row) => {
    if (row.text !== item.text) return false
    if (row.self !== item.self) return false
    if (row.userId && item.userId && row.userId !== item.userId && !(row.self && item.self)) return false
    return String(row.id).startsWith('local-') || String(item.id).startsWith('local-')
  })
  const last = discussionMessages.value[discussionMessages.value.length - 1]
  const echoIndex = duplicateIndex >= 0
    ? duplicateIndex
    : (last && last.text === item.text && last.self && item.self && (String(last.id).startsWith('local-') || String(item.id).startsWith('local-')) ? discussionMessages.value.length - 1 : -1)
  if (echoIndex >= 0) {
    discussionMessages.value.splice(echoIndex, 1, item)
    if (/^\d+$/.test(item.id)) discussionLastId.value = Math.max(discussionLastId.value, Number(item.id))
    return true
  }
  discussionMessages.value.push(item)
  if (props.desktopMode && discussionMessages.value.length > 500) discussionMessages.value.splice(0, discussionMessages.value.length - 500)
  if (isNativeAppRuntime()) appendNativeMeetingDiscussion(item.id, item.userName, item.text, item.self, item.time)
  if (/^\d+$/.test(item.id)) discussionLastId.value = Math.max(discussionLastId.value, Number(item.id))
  return true
}
function decodeDiscussionValue(value) {
  let current = value
  for (let index = 0; index < 3 && typeof current === 'string'; index += 1) {
    try { current = JSON.parse(current) } catch { return {} }
  }
  return current
}
function discussionEventMessage(event = {}) {
  let current = decodeDiscussionValue(event?.payload ?? event?.data ?? event)
  for (let index = 0; index < 4; index += 1) {
    if (!current || typeof current !== 'object' || Array.isArray(current)) return {}
    const next = current.message ?? current.discussion ?? current.item ?? current.data?.message ?? current.data
    if (next === undefined || next === current) return current
    current = decodeDiscussionValue(next)
  }
  return current && typeof current === 'object' && !Array.isArray(current) ? current : {}
}
async function syncDiscussion(reset = false) {
  if (!meetingId.value) return
  if (discussionSyncing) {
    // Opening the panel while the initial room sync is still in flight used
    // to drop the request. Queue it so the panel always gets a retry after
    // that request settles instead of waiting for a new outgoing message.
    if (reset) discussionSyncQueued = true
    return
  }
  const syncToken = discussionSyncToken
  if (reset) {
    discussionMessages.value = []
    discussionLastId.value = 0
    discussionHistoryLoaded = false
    if (isNativeAppRuntime()) clearNativeMeetingDiscussion()
  }
  discussionSyncing = true
  try {
    const response = await getMeetingDiscussion(meetingId.value, reset ? 0 : discussionLastId.value)
    if (syncToken !== discussionSyncToken || meetingDisposed) return
    const payload = response?.data || response || {}
    const body = payload?.data && typeof payload.data === 'object' ? payload.data : payload
    const rows = Array.isArray(body) ? body : (body.messages || body.items || body.records || body.discussions || body.list || [])
    rows.forEach(appendDiscussionMessage)
    if (reset) discussionHistoryLoaded = true
  } catch (error) {
    console.warn('[Meeting] discussion sync failed:', error)
  } finally {
    if (syncToken === discussionSyncToken) discussionSyncing = false
    if (discussionSyncQueued && discussionVisible.value && !meetingDisposed) {
      discussionSyncQueued = false
      void syncDiscussion(!discussionHistoryLoaded)
    }
  }
}
async function sendDiscussionMessage() {
  const text = discussionDraft.value.trim()
  if (!text || !meetingId.value || discussionSending.value) return
  discussionSending.value = true
  const optimistic = {
    id: `local-${uid}-${Date.now()}`,
    user_id: uid,
    user_name: members.value.find((member) => member.id === uid)?.name || '我',
    content: text,
    created_at: new Date().toISOString(),
  }
  appendDiscussionMessage(optimistic)
  discussionDraft.value = ''
  try { if (isNativeAppRuntime() && !iosNative) clearNativeMeetingDiscussionInput() } catch {}
  const sendOnce = () => sendMeetingDiscussion(meetingId.value, text)
  try {
    let response = null
    try {
      response = await sendOnce()
    } catch (error) {
      if (String(error?.statusCode || error?.message || '').includes('522')) response = await sendOnce()
      else throw error
    }
    const payload = response?.data || response || {}
    const sent = payload?.message || payload?.discussion || payload?.item || payload
    appendDiscussionMessage({ ...optimistic, ...sent, user_id: sent?.user_id || uid, content: sent?.content || text })
  } catch (error) {
    console.warn('[Meeting] discussion send failed:', error)
    uni.showToast({ title: error?.message || '讨论发送失败', icon: 'none' })
  } finally {
    discussionSending.value = false
  }
}
async function sendDesktopDiscussion(content) {
  const key = meetingId.value
  const current = () => Boolean(key) && key === meetingId.value && desktopCurrent() && !['ended','error'].includes(state.value)
  return createDesktopDiscussionSender({ request: text => sendMeetingDiscussion(key,text), current, owner:uid, append:appendDiscussionMessage })(content)
}
function screenPublisherCandidates() {
  const owner = String(screenShare.value.user_id || '')
  const configured = Array.isArray(screenShare.value.publisher_user_ids) ? screenShare.value.publisher_user_ids : []
  const current = String(iosScreenCredentials?.userID || '')
  return Array.from(new Set([...configured, current, owner]
    .map((id) => String(id || ''))
    .filter((id) => id && id !== String(uid) && id !== current)))
}
async function waitForWebElement(id, retries = 80) {
  for (let index = 0; index < retries; index += 1) {
    const element = typeof document !== 'undefined' ? document.getElementById(id) : null
    if (element) return element
    await new Promise((resolve) => setTimeout(resolve, 50))
  }
  return null
}
async function waitForWebRemoteVideoTrack(userId, streamType, timeout = 1400) {
  const startedAt = Date.now()
  while (webTRTC && Date.now() - startedAt < timeout) {
    try {
      const track = webTRTC.getVideoTrack?.({ userId, streamType })
      if (track && track.readyState !== 'ended') return track
    } catch {}
    await new Promise((resolve) => setTimeout(resolve, 100))
  }
  throw new Error(`远端${streamType === webTRTCApi?.TYPE?.STREAM_TYPE_SUB ? '共享屏幕' : '视频'}轨道未收到`)
}
async function requestRemoteScreenSubscription() {
  if (!screenShare.value.active || screenVideoReady.value || screenSubscriptionPending || screenSubscriptionAttempts >= 8) return
  const candidates = screenPublisherCandidates()
  if (!candidates.length) return
  screenSubscriptionAttempts += 1
  screenSubscriptionPending = true
  try {
    if (iosNative && webVideoMeetingActive.value) {
      await sendWebTRTCCommand('remote-screen', { userIds: candidates }, 9000)
      return
    }
    if (!webTRTC || !webTRTCApi) return
    const element = await waitForWebElement('meeting-screen-video')
    if (!element) return
    const streamSub = webTRTCApi.TYPE.STREAM_TYPE_SUB
    const streamMain = webTRTCApi.TYPE.STREAM_TYPE_MAIN
    let lastError
    for (const userId of candidates) {
      // Desktop publishers normally use the sub-stream; the Android native
      // publisher uses the primary stream on older LiteAV bases. Try both
      // without changing the business-level "screen sharing" state.
      for (const streamType of [streamSub, streamMain]) {
        try {
          await webTRTC.startRemoteVideo({ userId, streamType, view: element, option: { fillMode: 'contain' } })
          await waitForWebRemoteVideoTrack(userId, streamType, 1100)
          element.querySelectorAll?.('video')?.forEach((video) => { video.autoplay = true; video.playsInline = true; video.controls = false; video.muted = true; void video.play().catch(() => {}) })
          screenShare.value = { ...screenShare.value, active: true, user_id: userId.startsWith('screen_') ? ownerForScreenPublisher(userId) : userId }
          screenVideoReady.value = true
          return
        } catch (error) { lastError = error }
      }
    }
    if (lastError) console.debug('[Meeting] remote screen subscription pending:', lastError?.message || lastError)
  } catch (error) {
    console.debug('[Meeting] remote screen subscription retry:', error?.message || error)
  } finally {
    screenSubscriptionPending = false
    if (screenShare.value.active && !screenVideoReady.value) scheduleScreenSubscription()
  }
}
function ownerForScreenPublisher(publisherId) {
  const owner = String(screenShare.value.user_id || '')
  return owner && !owner.startsWith('screen_') ? owner : publisherId
}
function scheduleScreenSubscription() {
  if (screenSubscriptionTimer || !screenShare.value.active || screenVideoReady.value || screenSubscriptionAttempts >= 8) return
  screenSubscriptionTimer = setTimeout(() => {
    screenSubscriptionTimer = null
    void requestRemoteScreenSubscription()
  }, Math.min(1800, 180 * Math.max(1, screenSubscriptionAttempts)))
}
function scheduleInitialScreenSubscriptions() {
  if (!screenShare.value.active || !webVideoMeetingActive.value || screenVideoReady.value) return
  ;[0, 450, 1200, 2400, 4200].forEach((delay) => {
    setTimeout(() => {
      if (!screenShare.value.active || screenVideoReady.value) return
      if (screenSubscriptionAttempts >= 8) screenSubscriptionAttempts = 0
      void requestRemoteScreenSubscription()
    }, delay)
  })
}
function screenCleanupCandidates(snapshot = screenShare.value) {
  const owner = String(snapshot?.user_id || '')
  const configured = Array.isArray(snapshot?.publisher_user_ids) ? snapshot.publisher_user_ids : []
  const iosPublisher = String(iosScreenCredentials?.userID || '')
  return Array.from(new Set([...configured, owner, iosPublisher].map((id) => String(id || '')).filter(Boolean)))
}
function stopRemoteScreenMedia(snapshot = screenShare.value) {
  const candidates = screenCleanupCandidates(snapshot)
  if (isNativeAppRuntime()) candidates.forEach((userID) => stopNativeRemoteScreen(userID))
  if (webTRTC && webTRTCApi) {
    const streamTypes = [webTRTCApi.TYPE.STREAM_TYPE_SUB]
    candidates.forEach((userID) => {
      streamTypes.forEach((streamType) => { void webTRTC.stopRemoteVideo({ userId: userID, streamType }).catch(() => {}) })
    })
  }
}
async function restoreRemoteCameraVideos() {
  if (!webTRTC || !webTRTCApi || !webVideoMeetingActive.value) return
  await nextTick()
  for (const member of members.value) {
    if (!member.video || member.id === uid) continue
    const element = document.getElementById(videoViewId(member.id))
    if (!element) continue
    try {
      await webTRTC.startRemoteVideo({ userId: String(member.id), streamType: webTRTCApi.TYPE.STREAM_TYPE_MAIN, view: element, option: { fillMode: 'cover' } })
      element.style.display = ''
    } catch (error) {
      console.debug('[Meeting] restore remote camera failed:', member.id, error?.message || error)
    }
  }
}
function applyScreenState(value) {
  const data = value?.screen_share || value?.screenShare || value
  if (!data || typeof data !== 'object') return
  const previousSnapshot = screenShare.value
  const previousPublisherIds = Array.isArray(previousSnapshot.publisher_user_ids) ? previousSnapshot.publisher_user_ids : []
  const previousOwner = String(previousSnapshot.user_id || '')
  const owner = String(data.user_id || data.userId || '')
  const publisher = String(data.publisher_user_id || data.publisherUserId || '')
  const eventId = Number(data.event_id || data.eventId || 0)
  const wasActive = Boolean(previousSnapshot.active)
  const previousEventId = Number(previousSnapshot.event_id || 0)
  const incomingPublisherIds = [publisher, ...(Array.isArray(data.publisher_user_ids) ? data.publisher_user_ids : [])].filter(Boolean)
  const carryNativePublisher = Boolean(data.active) && iosNative && !webVideoMeetingActive.value && incomingPublisherIds.length === 0 && previousPublisherIds.length > 0
  const publisherIds = Array.from(new Set([...incomingPublisherIds, ...(carryNativePublisher ? previousPublisherIds : [])].filter(Boolean)))
  const isNewShare = Boolean(data.active) && (!wasActive || previousEventId !== eventId || previousOwner !== owner)
  const changed = wasActive !== Boolean(data.active) || previousOwner !== owner || previousEventId !== eventId
  const shouldStopOwnCapture = previousOwner === uid || nativeScreenStatePublished || nativeScreenStatePublishing || localScreenTracks.length > 0
  // Android's status poll can briefly return an inactive/empty snapshot while
  // MediaProjection/TRTC is still publishing. Do not tear down a healthy
  // local capture during that transition; an explicit local stop clears the
  // publishing flags before calling this function and is still applied.
  const nativeCaptureStarting = nativeScreenSharePending.value || nativeScreenStatePublishing || nativeScreenStatePublished
  if (androidNative && !data.active && nativeCaptureStarting && (owner === uid || !owner)) return

  if (isNewShare) {
    if (!carryNativePublisher) stopRemoteScreenMedia(previousSnapshot)
    if (screenSubscriptionTimer) {
      clearTimeout(screenSubscriptionTimer)
      screenSubscriptionTimer = null
    }
    screenSubscriptionPending = false
    screenSubscriptionAttempts = 0
    if (!carryNativePublisher) screenVideoReady.value = false
  }

  screenShare.value = { active: Boolean(data.active), user_id: owner, publisher_user_ids: publisherIds, event_id: eventId }
  // Native TRTC receives the sub-stream callback directly, but also accept a
  // realtime/server state transition as a second entry point. This matters on
  // iOS when the remote publisher was already sharing before we joined.
  if ((androidNative || (iosNative && !webVideoMeetingActive.value)) && changed) {
    const nativeScreenUserID = String(publisherIds[0] || owner || '')
    const isOwnShare = owner === uid || nativeScreenUserID === uid
    if (screenShare.value.active && nativeScreenUserID && !isOwnShare) setNativeTRTCRemoteScreen(nativeScreenUserID, true, Number(data.stream_type ?? data.streamType ?? -1))
    else if (screenShare.value.active && isOwnShare) {
      if (previousOwner && previousOwner !== uid) setNativeTRTCRemoteScreen(previousOwner, false)
      clearNativeRemoteScreen()
    }
    if (!screenShare.value.active && previousOwner) setNativeTRTCRemoteScreen(previousOwner, false)
  }
  if (!wasActive || previousEventId !== eventId) screenSubscriptionAttempts = 0
  if (isNativeAppRuntime() && !webVideoMeetingActive.value && changed) {
    const hasMeetingVideo = camera.value || members.value.some((member) => member.video)
    if (screenShare.value.active) {
      setNativeTRTCControlsVisible(false)
      mountNativeTRTCVideo()
      setNativeTRTCVideoVisible(iosNative || screenShare.value.user_id !== uid || hasMeetingVideo)
    } else {
      setNativeTRTCVideoVisible(iosNative || hasMeetingVideo)
      if (iosNative) syncNativeMeetingVideoLayout()
    }
  }
  if (screenShare.value.active && webVideoMeetingActive.value) {
    scheduleScreenSubscription()
  }
  if (!screenShare.value.active) {
    if (iosNative && !webVideoMeetingActive.value) clearNativeRemoteScreen()
    stopRemoteScreenMedia({ user_id: previousOwner, publisher_user_ids: previousPublisherIds })
    if (screenSubscriptionTimer) {
      clearTimeout(screenSubscriptionTimer)
      screenSubscriptionTimer = null
    }
    screenSubscriptionPending = false
    screenSubscriptionAttempts = 0
    screenVideoReady.value = false
    screenFullscreen.value = false
    screenLandscape.value = false
    void exitScreenPresentation()
    stopLocalScreenTracks()
    void restoreRemoteCameraVideos()
    if (shouldStopOwnCapture && !screenStopPromise) void stopOwnScreenShare({ notifyServer: false })
  }
  syncNativeMeetingButtons()
}
function waitForNativeScreenRelease(delay = 300) { return new Promise((resolve) => setTimeout(resolve, delay)) }
function stopOwnScreenShare(options = {}) {
  if (screenStopPromise) return screenStopPromise
  const notifyServer = options.notifyServer !== false
  const ownsScreen = screenShare.value.user_id === uid || nativeScreenStatePublished || nativeScreenStatePublishing || localScreenTracks.length > 0
  screenStopPromise = (async () => {
    nativeScreenShareRequestToken += 1
    nativeScreenSharePending.value = false
    nativeScreenStatePublishing = false
    nativeScreenStatePublished = false
    try {
      if (isNativeAppRuntime()) {
        stopNativeTRTCScreenCapture()
        releaseNativeTRTCScreenPublisher()
        if (iosNative && !webVideoMeetingActive.value) clearNativeRemoteScreen()
        await waitForNativeScreenRelease()
      } else if (webTRTC && ownsScreen) {
        try { await webTRTC.stopScreenShare() } catch (error) { console.debug('[Meeting] Web TRTC screen stop:', error?.message || error) }
      }
      stopLocalScreenTracks()
      await exitScreenPresentation()
    } finally {
      applyScreenState({ active: false })
      syncNativeMeetingStatus()
      syncNativeMeetingButtons()
      if (notifyServer && ownsScreen && meetingId.value) {
        try {
          const response = await stopMeetingScreenShare(meetingId.value)
          // Use the authoritative server snapshot when available so the
          // sender and any native overlay are cleared immediately instead of
          // waiting for the next five-second status poll.
          const snapshot = response?.data?.screen_share || response?.data?.screenShare || response?.screen_share || response?.screenShare || (response?.data && Object.prototype.hasOwnProperty.call(response.data, 'active') ? response.data : null) || (response && Object.prototype.hasOwnProperty.call(response, 'active') ? response : null)
          if (snapshot && typeof snapshot === 'object') applyScreenState(snapshot)
        } catch (error) { console.debug('[Meeting] screen state cleanup:', error?.message || error) }
      }
    }
  })().finally(() => { screenStopPromise = null })
  return screenStopPromise
}
function calibrateMeetingClock(snapshot = {}) {
  const server = Number(snapshot.server_time_ms || snapshot.serverTimeMs || 0)
  if (server > 0) serverOffsetMs.value = server - Date.now()
  const scheduledRaw = snapshot.scheduled_start_at || snapshot.scheduledStartAt
  const scheduledParsed = scheduledRaw ? Date.parse(String(scheduledRaw).replace(' ', 'T')) : 0
  scheduledStartMs.value = scheduledParsed && !Number.isNaN(scheduledParsed) ? scheduledParsed - serverOffsetMs.value : scheduledStartMs.value
  const hasStatus = snapshot.status !== undefined && snapshot.status !== null && snapshot.status !== ''
  const hasStarted = Object.prototype.hasOwnProperty.call(snapshot, 'started_at') || Object.prototype.hasOwnProperty.call(snapshot, 'startedAt')
  if (!hasStatus && !hasStarted) {
    const partialExpires = Number(snapshot.expires_at_ms || snapshot.expiresAtMs || 0)
    if (timingActive.value && partialExpires > 0) {
      deadlineMs.value = partialExpires - serverOffsetMs.value
      remainingMs.value = Math.max(0, deadlineMs.value - Date.now())
    }
    return
  }
  const status = String(snapshot.status || '')
  const started = snapshot.started_at || snapshot.startedAt
  const running = status === 'active' || (status !== 'scheduled' && Boolean(started))
  if (!running) {
    timingActive.value = false
    elapsed.value = 0
    deadlineMs.value = 0
    remainingMs.value = 0
    meetingStartedAt.value = ''
    return
  }
  if (!timingActive.value) {
    elapsed.value = 0
    fiveMinuteWarned.value = false
  }
  timingActive.value = true
  const expires = Number(snapshot.expires_at_ms || snapshot.expiresAtMs || 0)
  if (expires > 0) {
    deadlineMs.value = expires - serverOffsetMs.value
    remainingMs.value = Math.max(0, deadlineMs.value - Date.now())
  }
  meetingStartedAt.value = started || meetingStartedAt.value
  meetingExpiresAt.value = snapshot.expires_at || snapshot.expiresAt || meetingExpiresAt.value
}
async function pollMeetingClock() {
  if (!code.value || Date.now() - clockPollAt < 5000) return
  clockPollAt = Date.now()
  try {
    const response = await getMeetingStatus(code.value)
    const status = response?.data || response
    if (['ended', 'expired', 'cancelled'].includes(String(status?.status || ''))) {
      finishRemoteMeeting(String(status?.status) === 'expired' ? '会议已到时间，自动结束' : '会议已结束')
      return
    }
    calibrateMeetingClock(status)
  } catch {}
}
function updateCountdown() {
  if (!deadlineMs.value) return
  remainingMs.value = Math.max(0, deadlineMs.value - Date.now())
  const seconds = Math.floor(remainingMs.value / 1000)
  if (seconds > 0 && seconds <= 300 && !fiveMinuteWarned.value) {
    fiveMinuteWarned.value = true
    uni.showToast({ title: '会议将在 5 分钟后结束', icon: 'none', duration: 2600 })
  }
  if (remainingMs.value <= 0 && state.value !== 'ended') {
    state.value = 'ended'
    void cleanupMeetingResources().finally(() => uni.navigateBack({ delta: 1 }))
  }
}
function handleRealtimeMeetingEvent(event = {}) {
  const payload = event.payload || {}
  const terminal = ['meeting.ended', 'meeting.expired', 'meeting.cancelled', 'meeting.participant_removed'].includes(event.type)
  const meetingChannel = event.channel === `meeting:${meetingId.value}`
  const userTerminal = terminal && event.channel === `user:${uid}` && String(payload.meeting_id || payload.snapshot?.meeting_id || '') === meetingId.value
  const payloadMeetingId = String(payload.meeting_id || payload.snapshot?.meeting_id || '')
  if (terminal) console.debug('[Meeting] terminal event received:', { type: event.type, channel: event.channel, meetingId: payloadMeetingId })
  // Terminal events are also published to each participant's user channel.
  // Process them by meeting id even if the meeting channel was re-authorized
  // or the page has started cleanup already.
  if (terminal && (payloadMeetingId === meetingId.value || meetingChannel)) {
    if (event.type === 'meeting.participant_removed' && String(payload.user_id || '') !== uid) return
    if (event.type === 'meeting.ended' || event.type === 'meeting.expired' || event.type === 'meeting.cancelled') {
      finishRemoteMeeting(event.type === 'meeting.expired' ? '会议已到时间，自动结束' : '会议已结束')
    }
    return
  }
  if ((!meetingChannel && !userTerminal) || meetingDisposed) return
  if (event.server_time_ms) calibrateMeetingClock(payload.snapshot || payload)
  if (event.type === 'meeting.snapshot' || event.type === 'meeting.participant_joined') {
    if (payload.snapshot) calibrateMeetingClock(payload.snapshot)
    void refresh()
    return
  }
  if (event.type === 'meeting.participant_left') {
    const id = String(payload.user_id || '')
    members.value = members.value.filter(member => member.id !== id)
    removeNativeMeetingMember(id)
    return
  }
  if (event.type === 'meeting.participant_renamed') {
    const id = String(payload.user_id || '')
    const displayName = String(payload.display_name || '').trim()
    if (!id || !displayName) return
    let member = members.value.find(item => item.id === id)
    // A rename event can arrive before the participant snapshot on a fast
    // reconnect. Create the local entry so the Vue tile and native avatar do
    // not keep showing the user id/old fallback name.
    if (!member) {
      addMember(id, displayName, id === uid ? role.value : 'participant')
      member = members.value.find(item => item.id === id)
    }
    if (member) {
      member.name = displayName
      if (isNativeAppRuntime()) updateNativeMeetingMember(member)
    }
    return
  }
  if (event.type === 'meeting.discussion_message_created' || event.type === 'meeting.discussion') {
    appendDiscussionMessage(discussionEventMessage(event))
    return
  }
  if (event.type === 'meeting.participant_removed') {
    const id = String(payload.user_id || '')
    if (id === uid) {
      state.value = 'ended'
      void cleanupMeetingResources().finally(() => { uni.showToast({ title: '你已被移出会议', icon: 'none' }); uni.navigateBack({ delta: 1 }) })
    } else {
      members.value = members.value.filter(member => member.id !== id)
      removeNativeMeetingMember(id)
    }
    return
  }
  if (event.type === 'meeting.ended' || event.type === 'meeting.expired' || event.type === 'meeting.cancelled') {
    if (state.value === 'ended') return
    finishRemoteMeeting(event.type === 'meeting.expired' ? '会议已到时间，自动结束' : '会议已结束')
    return
  }
  if (event.type === 'meeting.mute_all' || event.type === 'meeting.mute_all_cleared') {
    applyMuteAllState({ mute_all_event: payload.event_id, mute_all_active: event.type === 'meeting.mute_all' })
    return
  }
  if (event.type === 'meeting.screen_share_changed') applyScreenState(payload)
  if (event.type === 'meeting.warning') {
    calibrateMeetingClock(payload)
    if (!fiveMinuteWarned.value && Number(payload.remaining_seconds || 0) <= 300) {
      fiveMinuteWarned.value = true
      uni.showToast({ title: '会议将在 5 分钟后结束', icon: 'none', duration: 2600 })
    }
  }
}
function finishRemoteMeeting(message = '会议已结束') {
  if (state.value === 'ended') return
  state.value = 'ended'
  hideNativeMeetingMini()
  clearMeetingMinimized()
  // Hide native TRTC surfaces before navigating; otherwise the native overlay
  // can remain visible while the uni page has already gone back.
  console.debug('[Meeting] finishing from remote event:', { meetingId: meetingId.value, message, androidNative, iosNative })
  if (isNativeAppRuntime()) {
    setNativeMeetingVisible(false)
    closeNativeMeetingUI()
  }
  void cleanupMeetingResources().finally(() => {
    uni.showToast({ title: message, icon: 'none' })
    if (props.desktopMode) desktopEmit('close')
    else uni.navigateBack({ delta: 1, complete: restoreMeetingTabBar, fail: restoreMeetingTabBar })
  })
}
function cleanupMeetingResources(options = {}) {
  if (meetingCleanupDone) return Promise.resolve()
  if (meetingCleanupPromise) return meetingCleanupPromise
  meetingCleanupDone = true
  discussionSyncToken += 1
  discussionSyncing = false
  discussionSyncQueued = false
  discussionHistoryLoaded = false
  if (isNativeAppRuntime()) { setNativeMeetingVisible(false); setNativeTRTCVideoVisible(false) }
  meetingCleanupPromise = (async () => {
    try { await stopOwnScreenShare({ notifyServer: options.notifyServer === true }) } catch (error) { console.warn('[Meeting] screen cleanup failed:', error) }
    if (timer) { clearInterval(timer); timer = null }
    if (realtimeUnsubscribe) { realtimeUnsubscribe(); realtimeUnsubscribe = null }
    if (realtimeTerminalUnsubscribe) { realtimeTerminalUnsubscribe(); realtimeTerminalUnsubscribe = null }
    if (realtimeEventUnsubscribe) { realtimeEventUnsubscribe(); realtimeEventUnsubscribe = null }
    if (discussionTimer) { clearInterval(discussionTimer); discussionTimer = null }
    if (mediaReconnectTimer) { clearTimeout(mediaReconnectTimer); mediaReconnectTimer = null }
    releaseWebTRTC()
    try { await mediaRoom?.disconnect() } catch {}
    mediaRoom = null
    if (isNativeAppRuntime() && !webVideoMeetingActive.value) {
      clearNativeMeetingMembers()
      closeNativeMeetingUI()
    }
    if (isNativeAppRuntime() && !webVideoMeetingActive.value) releaseNativeTRTCEngine()
    screenVideoReady.value = false
    screenShare.value = { active: false, user_id: '', publisher_user_ids: [], event_id: screenShare.value.event_id }
    // Reset the page state as well as native surfaces. The meeting route can
    // remain cached by uni-app, so leaving and re-entering without this would
    // briefly render the previous room's member avatars.
    members.value = []
    nativeMeetingMemberIDs.clear()
    manage.value = false
    moreVisible.value = false
    discussionVisible.value = false
    discussionMessages.value = []
    discussionLastId.value = 0
  })().finally(() => { meetingCleanupPromise = null })
  return meetingCleanupPromise
}
async function toggleScreenFullscreen() { const next = !screenFullscreen.value; screenFullscreen.value = next; if (isNativeAppRuntime() && !webVideoMeetingActive.value) { setNativeTRTCScreenFullscreen(next); return } if (next) { try { const candidate = screenStageEl.value; const element = candidate?.requestFullscreen ? candidate : (typeof document !== 'undefined' ? document.querySelector('.screen-share-stage') : null); if (element?.requestFullscreen) await element.requestFullscreen() } catch (error) { console.debug('[Meeting] fullscreen request unavailable:', error) } } else { try { if (typeof document !== 'undefined' && document.fullscreenElement && document.exitFullscreen) await document.exitFullscreen() } catch {} } }
async function setScreenOrientation(landscape) {
  screenLandscape.value = landscape
  try {
    if (typeof plus !== 'undefined' && plus.screen?.lockOrientation) plus.screen.lockOrientation(landscape ? 'landscape-primary' : 'portrait-primary')
    else if (typeof window !== 'undefined' && landscape && screenFullscreen.value && window.screen?.orientation?.lock) await window.screen.orientation.lock('landscape')
    else if (typeof window !== 'undefined' && !landscape && window.screen?.orientation?.unlock) window.screen.orientation.unlock()
    // Rotation changes the root bounds. Re-run the native layout after the
    // lock request so the shared surface keeps the correct aspect and never
    // stretches across the old portrait frame.
    if (isNativeAppRuntime() && !webVideoMeetingActive.value) {
      // UIKit receives the orientation change one run-loop after plus.screen
      // updates the device. Re-measure at each settling point so a landscape
      // frame can never be reused after returning to portrait.
      ;[0, 120, 320, 650].forEach((delay) => setTimeout(() => {
        if (!meetingDisposed && screenShare.value.active && !webVideoMeetingActive.value) setNativeTRTCScreenFullscreen(screenFullscreen.value)
      }, delay))
    }
  } catch (error) {
    if (!landscape) return
    uni.showToast({ title: '当前设备不支持自动横屏，请手动旋转设备', icon: 'none' })
  }
}
async function toggleScreenLandscape() { await setScreenOrientation(!screenLandscape.value) }
async function exitScreenPresentation() { screenFullscreen.value = false; if (isNativeAppRuntime() && !webVideoMeetingActive.value) setNativeTRTCScreenFullscreen(false); if (screenLandscape.value) { screenLandscape.value = false; try { if (typeof plus !== 'undefined' && plus.screen?.lockOrientation) plus.screen.lockOrientation('portrait-primary'); else if (typeof window !== 'undefined' && window.screen?.orientation?.unlock) window.screen.orientation.unlock() } catch {} } try { if (typeof document !== 'undefined' && document.fullscreenElement && document.exitFullscreen) await document.exitFullscreen() } catch {} }
function restoreMeetingTabBar() {
  // H5 meeting routes are not TabBar pages; uni.showTabBar() rejects
  // asynchronously there. Only restore it in the native app.
  if (!isNativeAppRuntime() || typeof uni === 'undefined' || typeof uni.showTabBar !== 'function') return
  const show = () => {
    try { Promise.resolve(uni.showTabBar({ animation: false })).catch(() => {}) } catch {}
  }
  show(); setTimeout(show, 80); setTimeout(show, 260)
}
function syncNativeMeetingVideoLayout() {
  // iOS uses one native TRTC view per Vue member tile. Android keeps its
  // existing native meeting grid and must not receive these iOS-only calls.
  if (!isIOSAppRuntime()) return
  // The iOS meeting page is fully native. Do not query or position anything
  // through the hidden uni-app WebView; UIKit calculates the tile frames from
  // the member order and owns the visible meeting surface.
  if (!webVideoMeetingActive.value) {
    setNativeMeetingMemberOrder(members.value)
    members.value.forEach((member) => setNativeMeetingMemberVideo(member.id, Boolean(member.video)))
    return
  }
  void nextTick(() => {
    try {
      uni.createSelectorQuery()
        .select('.meeting-stage').boundingClientRect()
        .selectAll('.member-tile').boundingClientRect()
        .exec((results = []) => {
          const stage = results?.[0]
          const tiles = Array.isArray(results?.[1]) ? results[1] : []
          if (stage && Number(stage.width) > 0 && Number(stage.height) > 0) setNativeMeetingStageFrame(stage)
          if (tiles.length) setNativeMeetingMemberFrames(tiles)
        })
    } catch {}
  })
  setNativeMeetingMemberOrder(members.value)
  members.value.forEach((member) => setNativeMeetingMemberVideo(member.id, Boolean(member.video)))
}
async function refresh() {
  try {
    const response = await getMeetingParticipants(meetingId.value)
    const rows = response?.data?.participants || []
    const previous = new Map(members.value.map((member) => [member.id, member]))
    const nextMembers = await Promise.all(rows.map(async (item) => {
      const id = String(item.user_id)
      const old = previous.get(id)
      const avatar = await resolveMeetingMemberAvatar(id, item.avatar || item.faceURL || item.face_url, old?.avatar)
      const serverVideo = Boolean(item.video_enabled ?? item.video ?? false)
      return {
        id,
        name: String(item.nickname || item.user_id),
        avatar,
        role: item.role || old?.role || 'participant',
        video: Boolean(old?.video || serverVideo),
        muted: id === uid ? muted.value : Boolean(item.muted ?? item.audio_muted ?? old?.muted ?? true),
        speaking: Boolean(old?.speaking),
      }
    }))
    const selfPresent = nextMembers.some((member) => member.id === uid)
    if (selfPresent) hasJoinedOnce.value = true
    if (hasJoinedOnce.value && !selfPresent) {
      if (timer) { clearInterval(timer); timer = null }
      state.value = 'ended'
      void cleanupMeetingResources().finally(() => {
        restoreMeetingTabBar()
        uni.showToast({ title: '你已被移出会议', icon: 'none' })
        uni.navigateBack({ delta: 1 })
      })
      return
    }
    const previousIDs = new Set(members.value.map((member) => String(member.id)))
    members.value = nextMembers
    previousIDs.forEach((id) => { if (!nextMembers.some((member) => member.id === id)) removeNativeMeetingMember(id) })
    if (!selfPresent) addMember(uid, '我', role.value)
    if (isNativeAppRuntime() && !webVideoMeetingActive.value) {
      setNativeMeetingMemberOrder(members.value)
      reconcileNativeMeetingMembers(members.value)
      syncNativeMeetingVideoVisibility()
    }
  } catch (error) {
    console.warn('[Meeting] participants refresh failed:', error)
  }
  try {
    const response = await getMeetingStatus(code.value)
    const status = response?.data || response
    if (['ended', 'expired', 'cancelled'].includes(String(status?.status || ''))) {
      if (timer) { clearInterval(timer); timer = null }
      finishRemoteMeeting('会议已结束')
      return
    }
    const event = Number(status?.mute_all_event || 0)
    if (event > lastMuteAllEvent.value) {
      applyMuteAllState({ mute_all_event: event, mute_all_active: true })
      if (role.value !== 'host') uni.showToast({ title: '主持人已将全员静音', icon: 'none' })
    }
    applyScreenState(status)
    calibrateMeetingClock(status)
  } catch {}
}
async function requestMeetingPermissions(videoEnabled = false) { // #ifdef H5
  return true
  // #endif
  // #ifndef H5
  if (!isNativeAppRuntime() || !androidNative) return true
  if (typeof plus === 'undefined' || !plus.android) return true
  if (!meetingPageReady) await meetingPageReadyPromise
  // Android can ignore a dangerous permission request made during onLoad
  // before the first page frame has resumed.
  await new Promise((resolve) => setTimeout(resolve, 220))
  const permissions = ['android.permission.RECORD_AUDIO']
  if (videoEnabled) permissions.push('android.permission.CAMERA')
  const activity = (() => { try { return plus.android.runtimeMainActivity?.() } catch { return null } })()
  const readState = (permission) => {
    let value
    try { value = plus.android.checkSelfPermission?.(permission) } catch {}
    if (value === undefined && activity) { try { value = activity.checkSelfPermission?.(permission) } catch {} }
    const numeric = Number(value)
    return { known: value !== undefined && value !== null && !Number.isNaN(numeric), granted: numeric === 0 || String(value) === 'PERMISSION_GRANTED' }
  }
  const missing = permissions.filter((permission) => !readState(permission).granted)
  if (!missing.length) return true
  if (typeof plus.android.requestPermissions !== 'function') return false
  return new Promise((resolve) => {
    let settled = false
    const finish = (value) => { if (settled) return; settled = true; resolve(value) }
    const verify = (result, attempt = 0) => {
      const states = missing.map(readState)
      const allGranted = states.every((state) => state.granted)
      const denied = [...(result?.deniedAlways || []), ...(result?.deniedPresent || [])]
      const grantedList = Array.isArray(result?.granted) ? result.granted.map((item) => String(item)) : []
      const grantedByCallback = missing.every((permission) => grantedList.includes(permission))
      const hasUnknownState = states.some((state) => !state.known)
      if (!allGranted && !grantedByCallback && attempt < 2) {
        setTimeout(() => verify(result, attempt + 1), 220)
        return
      }
      if (allGranted || grantedByCallback || (hasUnknownState && denied.length === 0)) {
        finish(true)
        return
      }
      const permissionName = videoEnabled ? '麦克风和摄像头' : '麦克风'
      uni.showModal({
        title: `${permissionName}权限未开启`,
        content: `系统没有授予${permissionName}权限，请在应用权限中开启后重新进入会议。`,
        confirmText: '去设置',
        cancelText: '取消',
        success: ({ confirm }) => { if (confirm) openAndroidAppPermissionSettings() },
      })
      finish(false)
    }
    try {
      plus.android.requestPermissions(missing, (result) => setTimeout(() => verify(result), 180), () => {
        uni.showToast({ title: '无法申请会议所需权限，请到系统设置中开启', icon: 'none', duration: 2800 })
        finish(false)
      })
    } catch (error) {
      console.warn('[Meeting] native permission request failed:', error)
      uni.showToast({ title: '无法申请会议所需权限，请到系统设置中开启', icon: 'none', duration: 2800 })
      finish(false)
    }
  })
  // #endif
}
function openAndroidAppPermissionSettings() {
  // #ifdef APP-PLUS
  try {
    const activity = plus.android.runtimeMainActivity()
    const Intent = plus.android.importClass('android.content.Intent')
    const Settings = plus.android.importClass('android.provider.Settings')
    const Uri = plus.android.importClass('android.net.Uri')
    const intent = new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
    intent.setData(Uri.parse(`package:${activity.getPackageName()}`))
    activity.startActivity(intent)
  } catch (error) {
    console.warn('[Meeting] open app permission settings failed:', error)
    try { plus.runtime.openURL('app-settings:') } catch {}
  }
  // #endif
}
function syncNativeMeetingVideoVisibility() { if (!isNativeAppRuntime() || webVideoMeetingActive.value) return; const hasRemoteVideo = members.value.some((member) => member.id !== uid && member.video); const showNativeVideo = Boolean(camera.value || hasRemoteVideo || (screenShare.value.active && screenShare.value.user_id !== uid) || (iosNative && !webVideoMeetingActive.value)); setNativeTRTCVideoVisible(showNativeVideo); syncNativeMeetingVideoLayout() }
function syncNativeMeetingPanelLayer() {
  if (!iosNative || webVideoMeetingActive.value) return
  // Native panels are siblings above the stage. Hiding the TRTC container here
  // also hides avatar-only participant cards, so closing Discussion in an
  // audio-only meeting leaves a black stage. Keep the stage mounted and let
  // UIKit z-order the panel above it.
  setNativeTRTCVideoVisible(true)
  syncNativeMeetingVideoLayout()
}
function handleNativeMeetingControl({ action, content, userID, enabled, visible } = {}) {
  if (action === 'mute') void toggleMute().finally(syncNativeMeetingButtons)
  else if (action === 'camera') void toggleCamera().finally(syncNativeMeetingButtons)
  else if (action === 'camera-state') { const next = Boolean(enabled); camera.value = next; const me = members.value.find((member) => member.id === uid); if (me) me.video = next; setNativeMeetingMemberVideo(uid, next); syncNativeMeetingVideoVisibility(); syncNativeMeetingButtons() }
  else if (action === 'screen-share') { moreVisible.value = false; syncNativeMeetingButtons(); void toggleScreenShare() }
  else if (action === 'force-stop-screen-share') { moreVisible.value = false; syncNativeMeetingButtons(); void forceStopScreenShare() }
  else if (action === 'invite') { moreVisible.value = false; syncNativeMeetingButtons(); void openInviteChooser() }
  else if (action === 'members') { manage.value = typeof visible === 'boolean' ? visible : !manage.value; discussionVisible.value = false; moreVisible.value = false; syncNativeMeetingButtons(); syncNativeMeetingPanelLayer() }
  else if (action === 'discussion') { discussionVisible.value = typeof visible === 'boolean' ? visible : !discussionVisible.value; manage.value = false; moreVisible.value = false; syncNativeMeetingButtons(); syncNativeMeetingPanelLayer(); if (discussionVisible.value) void syncDiscussion(!discussionHistoryLoaded) }
  else if (action === 'more') { moreVisible.value = !moreVisible.value; manage.value = false; discussionVisible.value = false; syncNativeMeetingButtons(); syncNativeMeetingPanelLayer() }
  else if (action === 'members-close') { manage.value = false; syncNativeMeetingButtons(); syncNativeMeetingPanelLayer() }
  else if (action === 'discussion-close') { discussionVisible.value = false; syncNativeMeetingButtons(); syncNativeMeetingPanelLayer() }
  else if (action === 'more-close') { moreVisible.value = false; syncNativeMeetingButtons(); syncNativeMeetingPanelLayer() }
  else if (action === 'hangup') void leave()
  else if (action === 'speaker') { moreVisible.value = false; syncNativeMeetingButtons(); void toggleSpeaker() }
  else if (action === 'switch-camera') { moreVisible.value = false; syncNativeMeetingButtons(); void switchCamera() }
  else if (action === 'mute-all') { moreVisible.value = false; syncNativeMeetingButtons(); void muteAll() }
  else if (action === 'toggle-screen-fullscreen') { void toggleScreenFullscreen() }
  else if (action === 'toggle-screen-landscape') { void toggleScreenLandscape() }
  else if (action === 'rename') void renameSelf()
  else if (action === 'kick') {
    const member = members.value.find((item) => item.id === String(userID))
    if (member) void kick(member)
  } else if (action === 'discussion-send' && String(content || '').trim()) {
    discussionDraft.value = String(content).trim()
    void sendDiscussionMessage().catch((error) => {
      console.warn('[Meeting] native discussion send failed:', error)
      uni.showToast({ title: error?.message || '讨论发送失败', icon: 'none' })
    })
  } else if (action === 'leave') void leaveDirect(false)
  else if (action === 'end') void leaveDirect(true)
  else if (action === 'copy-code') {
    uni.setClipboardData({ data: String(content || code.value || ''), success: () => uni.showToast({ title: '会议号已复制', icon: 'none' }) })
  } else if (action === 'copy-invite') {
    uni.setClipboardData({ data: buildMeetingInviteText(), success: () => uni.showToast({ title: '邀请已复制', icon: 'none' }) })
  } else if (action === 'minimize') void minimizeMeeting()
}
async function connectNative(data, options = {}) {
  if (!(await requestMeetingPermissions(false))) throw new Error('会议需要麦克风权限')
  const credentials = data?.tencent_credentials || data?.tencentCredentials || data
  iosScreenCredentials = null
  const nativeScreenPublisherID = String(data?.tencent_screen_credentials?.userID || data?.tencentScreenCredentials?.userID || '')
  setNativeTRTCControlsVisible(false)
  mountNativeTRTCVideo()
  setNativeTRTCVideoVisible(false)
  nativeMeetingEventHandler = (event, detail = {}) => {
    if (event === 'native-control') {
      handleNativeMeetingControl(detail)
      return
    }
    const id = String(detail.userID || '')
    if (event === 'remote-user-enter') { addMember(id); setNativeMeetingMemberOrder(members.value) }
    if (event === 'remote-user-leave') { removeNativeMeetingMember(id); members.value = members.value.filter((member) => member.id !== id); nativeMeetingMemberIDs.delete(id); setNativeMeetingMemberOrder(members.value); syncNativeMeetingStatus(); syncNativeMeetingVideoVisibility() }
    if (event === 'remote-audio' && id) { const member = members.value.find((item) => item.id === id); if (member) { member.muted = !Boolean(detail.available); updateNativeMeetingMember(member) } }
    if (event === 'remote-video' && id) { const member = members.value.find((item) => item.id === id); if (member) { member.video = Boolean(detail.available); updateNativeMeetingMember(member) }; setNativeMeetingMemberOrder(members.value); syncNativeMeetingVideoVisibility() }
    if (event === 'remote-volume' && id) { const member = members.value.find((item) => item.id === id); if (member) { member.speaking = Number(detail.volume || 0) >= 25; updateNativeMeetingMember(member) } }
    if (event === 'entered' || event === 'reconnected') { state.value = 'connected'; syncNativeMeetingStatus() }
    if (event === 'reconnecting' || event === 'connection-lost') { state.value = 'reconnecting'; syncNativeMeetingStatus() }
    if (event === 'remote-screen' && id && id !== uid && id !== nativeScreenPublisherID) applyScreenState({ active: Boolean(detail.available), user_id: ownerForScreenPublisher(id), publisher_user_id: id, stream_type: detail.streamType, event_id: screenShare.value.event_id })
    if (event === 'remote-screen-state') {
      screenVideoReady.value = Boolean(detail.started)
      if (!screenVideoReady.value && iosNative && !webVideoMeetingActive.value) syncNativeMeetingVideoVisibility()
    }
    if (event === 'screen-share-started') {
      const requestToken = nativeScreenShareRequestToken
      if (nativeScreenStatePublished || nativeScreenStatePublishing) {
        console.debug('[Meeting] duplicate native screen-share-started ignored')
        return
      }
      nativeScreenStatePublishing = true
      const screenPublisherID = String(credentials?.userID || uid)
      applyScreenState({ active: true, user_id: uid, publisher_user_id: screenPublisherID })
      void startMeetingScreenShare(meetingId.value).then(() => {
        if (requestToken !== nativeScreenShareRequestToken) return
        nativeScreenStatePublished = true
        nativeScreenSharePending.value = false
        syncNativeMeetingStatus('共享屏幕已开启')
      }).catch((error) => {
        console.warn('[Meeting] publish screen-share state failed:', error)
        nativeScreenSharePending.value = false
        void stopOwnScreenShare()
      }).finally(() => { nativeScreenStatePublishing = false })
    }
    if (event === 'remote-screen-error') {
      // A remote subscription failure must not be treated as a local capture
      // failure. In particular, stopping our own MediaProjection here makes
      // the sender disappear a few seconds after the receiver joins.
      console.warn('[Meeting] native remote screen error:', detail)
    }
    if (event === 'screen-share-stopped' || event === 'screen-share-permission-denied' || event === 'screen-share-error') {
      const localCaptureActive = screenShare.value.user_id === uid || nativeScreenSharePending.value || nativeScreenStatePublishing || nativeScreenStatePublished
      nativeScreenShareRequestToken += 1
      nativeScreenSharePending.value = false
      if (event === 'screen-share-stopped') mountNativeTRTCVideo()
      if (localCaptureActive || event === 'screen-share-permission-denied') {
        void stopOwnScreenShare().catch((error) => console.debug('[Meeting] native screen stop cleanup:', error?.message || error))
      }
      syncNativeMeetingVideoVisibility()
      syncNativeMeetingStatus()
    }
    if (event === 'screen-fullscreen-changed') {
      screenFullscreen.value = Boolean(detail.fullscreen)
    }
    if (event === 'error') { state.value = 'error'; syncNativeMeetingStatus(); console.warn('[Meeting] native TRTC error:', detail) }
  }
  bindNativeTRTCEvents(nativeMeetingEventHandler)
  addMember(uid, '我', role.value)
  setNativeMeetingMemberOrder(members.value)
  if (!options.skipEnter) await enterNativeTRTCRoom({ sdkAppID: Number(credentials.sdkAppID), userID: String(credentials.userID || data.userID || uid), userSig: String(credentials.userSig), roomID: Number(credentials.roomID || credentials.room_id || data.roomID || data.room_id), video: false, muted: muted.value, speaker: speaker.value })
  state.value = 'connected'
  syncNativeMeetingStatus()
}
function handleIOSHybridScreenEvent(event, detail = {}) {
  if (event === 'screen-share-started') {
    if (nativeScreenStatePublished || nativeScreenStatePublishing) return
    nativeScreenStatePublishing = true
    applyScreenState({ active: true, user_id: uid })
    void startMeetingScreenShare(meetingId.value).then(() => {
      nativeScreenStatePublished = true
    }).catch((error) => {
      console.warn('[Meeting] publish hybrid screen-share state failed:', error)
      stopNativeTRTCScreenCapture()
      applyScreenState({ active: false })
    }).finally(() => { nativeScreenStatePublishing = false })
    return
  }
  if (event === 'screen-share-stopped' || event === 'screen-share-permission-denied' || event === 'screen-share-error') {
    void stopOwnScreenShare().catch((error) => console.debug('[Meeting] hybrid screen stop cleanup:', error?.message || error))
  }
}
async function connectTencentWeb(data) {
  const credentials = data?.tencent_credentials || data?.tencentCredentials || (data?.media_provider === 'tencent' ? data : null)
  if (!credentials?.sdkAppID || !credentials?.userSig || !credentials?.userID) throw new Error('腾讯 TRTC 凭证未配置')
  if (iosNative) {
    iosScreenCredentials = data?.tencent_screen_credentials || data?.tencentScreenCredentials || null
    bindNativeTRTCEvents(handleIOSHybridScreenEvent)
    webVideoMeetingActive.value = true
    await sendWebTRTCCommand('enter', {
      sdkAppID: Number(credentials.sdkAppID),
      userID: String(credentials.userID),
      userSig: String(credentials.userSig),
      roomID: Number(credentials.roomID || credentials.room_id || data.roomID || data.room_id),
      muted: muted.value,
      screenPublisherUserId: String(iosScreenCredentials?.userID || ''),
    }, 30000)
    addMember(uid, '我')
    state.value = 'connected'
    return
  }
  webTRTCApi = await loadWebTRTC()
  webTRTC = webTRTCApi.create()
  webVideoMeetingActive.value = true
  const streamMain = webTRTCApi.TYPE.STREAM_TYPE_MAIN
  const streamSub = webTRTCApi.TYPE.STREAM_TYPE_SUB
  const resumeContainerPlayback = (container, muted = true) => {
    if (!container) return
    const videos = container.querySelectorAll ? container.querySelectorAll('video') : []
    videos.forEach((video) => { video.autoplay = true; video.playsInline = true; video.controls = false; video.muted = muted; void video.play().catch(() => {}) })
  }
  const removeVideo = (id, streamType = streamMain) => {
    const key = `${id}_${streamType}`
    const element = webRemoteVideoStreams.get(key)
    if (element) { try { element.style.display = 'none' } catch {} }
    webRemoteVideoStreams.delete(key)
  }
  const ensureVideo = (id, streamType) => {
    const key = `${id}_${streamType}`
    let element = webRemoteVideoStreams.get(key)
    if (element) return element
    element = document.getElementById(videoViewId(id))
    if (!element) return null
    webRemoteVideoStreams.set(key, element)
    return element
  }
  const playRemote = async (event) => {
    const id = String(event?.userId || '')
    const rawStreamType = event?.streamType || streamMain
    const streamType = rawStreamType === streamSub || rawStreamType === 'sub' || rawStreamType === 'auxiliary' ? streamSub : streamMain
    if (!id || id === String(credentials.userID)) return
    if (iosNative && streamType === streamSub && id === String(iosScreenCredentials?.userID || '')) return
    const activeScreenOwner = String(screenShare.value.user_id || '')
    const configuredScreenPublishers = Array.isArray(screenShare.value.publisher_user_ids) ? screenShare.value.publisher_user_ids.map((value) => String(value || '')) : []
    const isScreenTrack = streamType === streamSub || (screenShare.value.active && (id === activeScreenOwner || configuredScreenPublishers.includes(id)))
    if (isScreenTrack) {
      screenShare.value = {
        ...screenShare.value,
        active: true,
        user_id: ownerForScreenPublisher(id),
      }

      await nextTick()

      let element = document.getElementById('meeting-screen-video')
      for (let i = 0; !element && i < 20; i += 1) {
        await new Promise(resolve => setTimeout(resolve, 50))
        element = document.getElementById('meeting-screen-video')
      }

      if (!element) throw new Error('共享屏幕容器未就绪')

      let lastError
      const streamCandidates = streamType === streamSub ? [streamSub, streamMain] : [streamMain, streamSub]
      for (const candidateStreamType of streamCandidates) {
        try {
          await webTRTC.startRemoteVideo({ userId: id, streamType: candidateStreamType, view: element, option: { fillMode: 'contain' } })
          await waitForWebRemoteVideoTrack(id, candidateStreamType, 1600)
          resumeContainerPlayback(element, true)
          screenVideoReady.value = true
          screenVideoSource.value = { userId: id, streamType: candidateStreamType }
          return
        } catch (error) {
          lastError = error
        }
      }
      // Android native screen publishing may arrive as the primary stream.
      // Reuse the same screen container instead of rendering it as a camera
      // member tile.
      throw lastError || new Error('iPhone 屏幕共享轨道未收到')
    }
    addMember(id)
    const member = members.value.find((item) => item.id === id); if (member) member.video = true
    await nextTick()
    const element = await waitForWebElement(videoViewId(id))
    if (!element) throw new Error('远端视频容器未就绪')
    ensureVideo(id, streamType)
    try {
      await subscribeRemoteCameraVideo(id, streamType, element, webTRTC.startRemoteVideo.bind(webTRTC), resumeContainerPlayback)
    } catch (error) {
      if (member) member.video = false
      throw error
    }
  }
  webTRTC.on(webTRTCApi.EVENT.REMOTE_USER_ENTER, ({ userId }) => { const id = String(userId); if (!id.startsWith('screen_')) addMember(id) })
  webTRTC.on(webTRTCApi.EVENT.REMOTE_USER_EXIT, ({ userId }) => { const id = String(userId); if (!id.startsWith('screen_')) members.value = members.value.filter((member) => member.id !== id); removeVideo(id, streamMain); removeVideo(id, streamSub) })
  webTRTC.on(webTRTCApi.EVENT.REMOTE_AUDIO_AVAILABLE, ({ userId }) => { const member = members.value.find((item) => item.id === String(userId)); if (member) member.muted = false })
  webTRTC.on(webTRTCApi.EVENT.REMOTE_AUDIO_UNAVAILABLE, ({ userId }) => { const member = members.value.find((item) => item.id === String(userId)); if (member) member.muted = true })
  webTRTC.on(webTRTCApi.EVENT.REMOTE_VIDEO_AVAILABLE, (event) => { void playRemote(event).catch((error) => console.debug('[Meeting] remote camera subscription pending:', error?.message || error)) })
  webTRTC.on(webTRTCApi.EVENT.REMOTE_VIDEO_UNAVAILABLE, ({ userId, streamType }) => {
    const id = String(userId)
    const screenOwner = String(screenShare.value.user_id || '')
    const isScreenTrack = streamType === streamSub || (screenShare.value.active && id === screenOwner)
    if (isScreenTrack) {
      screenVideoSource.value = null
      screenVideoReady.value = false
      applyScreenState({ active: false })
    } else {
      const member = members.value.find((item) => item.id === id)
      if (member) member.video = false
      removeVideo(id, streamType || streamMain)
    }
  })
  webTRTC.on(webTRTCApi.EVENT.SCREEN_SHARE_STOPPED, () => { screenVideoReady.value = false; if (screenShare.value.user_id !== uid) applyScreenState({ active: false }) })
  webTRTC.on(webTRTCApi.EVENT.AUTOPLAY_FAILED, (event) => { console.warn('[Meeting] Web TRTC autoplay failed:', event); uni.showToast({ title: '视频已连接，请点击页面播放', icon: 'none', duration: 2200 }) })
  webTRTC.on(webTRTCApi.EVENT.ERROR, (error) => {
    // Device/track failures are recoverable after the room is connected. Do
    // not turn a usable meeting into a full-page connection error because a
    // single camera subscription or browser device callback failed.
    if (state.value === 'connecting' || !webVideoMeetingActive.value) state.value = 'error'
    console.warn('[Meeting] Web TRTC error:', error)
  })
  webTRTC.on(webTRTCApi.EVENT.KICKED_OUT, () => { state.value = 'ended'; void cleanupMeetingResources().finally(() => { uni.showToast({ title: '已被移出会议', icon: 'none' }) }) })
  await webTRTC.enterRoom({ sdkAppId: Number(credentials.sdkAppID), userId: String(credentials.userID), userSig: String(credentials.userSig), roomId: Number(credentials.roomID || credentials.room_id || data.roomID || data.room_id), scene: webTRTCApi.TYPE.SCENE_RTC, autoReceiveAudio: true, autoReceiveVideo: true })
  addMember(uid, '我')
  // Do not capture on entry. Opening the microphone is a later, explicit tap.
  webLocalAudioStarted = false
  muted.value = true
  webVideoMeetingActive.value = true
  if (screenShare.value.active) {
    await nextTick()
    void requestRemoteScreenSubscription()
    scheduleInitialScreenSubscriptions()
  }
  state.value = 'connected'
}
// #ifdef H5
async function connectLiveKit(data) { if (data?.media_provider !== 'livekit' || !data.server_url || !data.token) { state.value = 'error'; throw new Error('会议媒体服务未配置') } mediaRoom = new Room({ adaptiveStream: true, dynacast: true }); mediaRoom.on(RoomEvent.ParticipantConnected, (participant) => addMember(participant.identity, participant.name || participant.identity)); mediaRoom.on(RoomEvent.ParticipantDisconnected, (participant) => { members.value = members.value.filter((member) => member.id !== participant.identity) }); mediaRoom.on(RoomEvent.TrackSubscribed, (track, publication, participant) => { if (publication?.source === Track.Source.ScreenShare || track.source === Track.Source.ScreenShare) attachRemoteScreenTrack(track, participant?.identity || '') }); mediaRoom.on(RoomEvent.TrackUnsubscribed, (track) => { if (track.source === Track.Source.ScreenShare) { screenVideoReady.value = false; applyScreenState({ active: false }) } }); mediaRoom.on(RoomEvent.Reconnecting, () => { state.value = 'reconnecting' }); mediaRoom.on(RoomEvent.Reconnected, () => { state.value = 'connected' }); await mediaRoom.connect(data.server_url, data.token, { autoSubscribe: true }); addMember(uid, '我'); for (const participant of mediaRoom.remoteParticipants.values()) addMember(participant.identity, participant.name || participant.identity); state.value = 'connected' }
function attachRemoteScreenTrack(track, owner) { screenShare.value = { active: true, user_id: owner || screenShare.value.user_id, event_id: screenShare.value.event_id }; nextTick(() => { const element = screenVideoEl.value || document.getElementById('meeting-screen-video'); if (element) { track.attach(element); screenVideoReady.value = true } }) }
async function startLocalScreenShare() { if (!mediaRoom) throw new Error('当前媒体连接尚未建立'); if (!navigator.mediaDevices?.getDisplayMedia) throw new Error('当前设备或浏览器不支持屏幕共享'); const tracks = await createLocalScreenTracks({ audio: false }); localScreenTracks = tracks; for (const track of tracks) await mediaRoom.localParticipant.publishTrack(track, { source: Track.Source.ScreenShare, name: 'linkx-screen-share' }); const videoTrack = tracks.find((track) => track.kind === 'video'); if (videoTrack) { screenShare.value = { ...screenShare.value, active: true, user_id: uid }; nextTick(() => { const element = screenVideoEl.value || document.getElementById('meeting-screen-video'); if (element) { videoTrack.attach(element); screenVideoReady.value = true } }); videoTrack.mediaStreamTrack?.addEventListener('ended', () => { void toggleScreenShare(true) }) } }
// #endif
function stopLocalScreenTracks() { for (const track of localScreenTracks) { try { mediaRoom?.localParticipant?.unpublishTrack(track) } catch {} try { track.stop() } catch {} } localScreenTracks = [] }
function ensureLocalVideoElement() {
  if (typeof document === 'undefined') return null
  return document.getElementById(videoViewId(uid))
}
async function toggleMute() { const next = !muted.value; if (isNativeAppRuntime() && !webVideoMeetingActive.value) getNativeTRTCEngine()?.setMuted(next)
  if (iosNative && webVideoMeetingActive.value) { try { await sendWebTRTCCommand('mute', { muted: next }) } catch (error) { uni.showToast({ title: error?.message || '麦克风设置失败', icon: 'none' }); return } }
  else if (webTRTC) { try { if (!next && !webLocalAudioStarted) { await webTRTC.startLocalAudio({ publish: true, mute: false }); webLocalAudioStarted = true } else await webTRTC.updateLocalAudio({ mute: next }) } catch (error) { uni.showToast({ title: error?.message || '麦克风开启失败', icon: 'none' }); return } }
  else if (mediaRoom?.localParticipant) { try { await mediaRoom.localParticipant.setMicrophoneEnabled(!next) } catch (error) { uni.showToast({ title: error?.message || '麦克风开启失败', icon: 'none' }); return } }
  muted.value = next; const me = members.value.find((member) => member.id === uid); if (me) me.muted = next; syncNativeMeetingButtons() }
async function toggleCamera() { const next = !camera.value; if (next && !(await requestMeetingPermissions(true))) return; const me = members.value.find((member) => member.id === uid); if (next && me) me.video = true; if (isNativeAppRuntime() && !webVideoMeetingActive.value) { const engine = getNativeTRTCEngine(); setNativeTRTCControlsVisible(false); if (next) mountNativeTRTCVideo(); engine?.setCameraEnabled(next); camera.value = next; setNativeMeetingMemberVideo(uid, next); syncNativeMeetingVideoVisibility(); if (next) members.value.forEach((member) => updateNativeMeetingMember(member)) }
  if (iosNative && webVideoMeetingActive.value) { try { await nextTick(); await sendWebTRTCCommand('camera', { enabled: next, useFrontCamera: webFrontCamera, viewId: videoViewId(uid) }) } catch (error) { if (me) me.video = camera.value; console.warn('[Meeting] iOS Web TRTC camera failed:', error); uni.showToast({ title: error?.message || '摄像头开启失败', icon: 'none' }); return } }
  else if (webTRTC) { try { if (next) { await nextTick(); const element = ensureLocalVideoElement(); if (!element) throw new Error('视频预览容器未就绪'); console.debug('[Meeting] Web TRTC starting local camera:', { view: element.id }); await withMeetingMediaTimeout(webTRTC.startLocalVideo({ view: element, publish: true, option: { useFrontCamera: true, fillMode: 'cover', mirror: 'view', profile: '480p' } }), 12000); resumeWebPlayback(); console.debug('[Meeting] Web TRTC local camera started') } else await withMeetingMediaTimeout(webTRTC.stopLocalVideo(), 8000, '视频设备关闭超时') } catch (error) { if (next) { try { await webTRTC.stopLocalVideo() } catch {} }; if (me) me.video = camera.value; console.warn('[Meeting] Web TRTC camera failed:', error); uni.showToast({ title: error?.message || '摄像头开启失败', icon: 'none' }); return } }
  else if (mediaRoom?.localParticipant) { try { await mediaRoom.localParticipant.setCameraEnabled(next) } catch (error) { uni.showToast({ title: error?.message || '摄像头开启失败', icon: 'none' }); return } }
  camera.value = next; syncNativeMeetingVideoVisibility(); if (me) { me.video = next; me.muted = muted.value }; syncNativeMeetingButtons() }
async function toggleSpeaker() { speaker.value = !speaker.value; if (isNativeAppRuntime() && !webVideoMeetingActive.value) getNativeTRTCEngine()?.setSpeaker(speaker.value); syncNativeMeetingButtons(); uni.showToast({ title: speaker.value ? '已切换扬声器' : '已切换听筒', icon: 'none' }) }
async function switchCamera() { if ((webTRTC || iosNative && webVideoMeetingActive.value) && camera.value) { webFrontCamera = !webFrontCamera; try { if (iosNative && webVideoMeetingActive.value) await sendWebTRTCCommand('switch-camera', { useFrontCamera: webFrontCamera }); else await webTRTC.updateLocalVideo({ option: { useFrontCamera: webFrontCamera } }); return } catch (error) { webFrontCamera = !webFrontCamera; console.warn('[Meeting] Web TRTC switch camera failed:', error) } } if (isNativeAppRuntime() && !webVideoMeetingActive.value) { getNativeTRTCEngine()?.switchCamera(); return } uni.showToast({ title: '当前设备不支持切换摄像头', icon: 'none' }) }
async function toggleScreenShare(fromSystem = false) {
  if (screenShare.value.active && screenShare.value.user_id !== uid) {
    uni.showToast({ title: '当前已有成员正在共享屏幕', icon: 'none' })
    return
  }
  if (!screenShare.value.active) { // #ifdef H5
    if (location.protocol !== 'https:' || !navigator.mediaDevices?.getDisplayMedia) {
      uni.showToast({ title: location.protocol !== 'https:' ? '屏幕共享需要 HTTPS 安全连接' : '当前浏览器不支持屏幕共享', icon: 'none', duration: 2600 })
      return
    }
    // #endif
  }
  if (screenShare.value.active && screenShare.value.user_id === uid) {
    try {
      await stopOwnScreenShare()
      uni.showToast({ title: '已停止共享', icon: 'none' })
    } catch (error) {
      uni.showToast({ title: error?.message || '停止共享失败', icon: 'none' })
    }
    return
  }
  try {
    if (iosNative && webVideoMeetingActive.value) {
      const credentials = iosScreenCredentials
      if (!credentials?.sdkAppID || !credentials?.userID || !credentials?.userSig) throw new Error('屏幕共享凭证未配置，请更新服务端')
      if (isIOSAppRuntime()) await setScreenOrientation(false)
      if (!requestNativeTRTCScreenCapture(credentials)) throw new Error('当前安装包不支持屏幕共享')
    } else if (isNativeAppRuntime() && !webVideoMeetingActive.value) {
      nativeScreenShareRequestToken += 1
      nativeScreenSharePending.value = true
      nativeScreenStatePublishing = false
      nativeScreenStatePublished = false
      setNativeTRTCControlsVisible(false)
      mountNativeTRTCVideo()
      if (!requestNativeTRTCScreenCapture()) throw new Error('当前安装包不支持屏幕共享')
      if (!fromSystem) uni.showToast({ title: '请在系统弹窗中确认共享整个屏幕', icon: 'none' })
    } else {
      await startMeetingScreenShare(meetingId.value)
      if (webTRTC) {
        screenShare.value = { ...screenShare.value, active: true, user_id: uid }
        await nextTick()
        const element = document.getElementById('meeting-screen-video')
        if (!element) throw new Error('共享屏幕容器未就绪')
        await webTRTC.startScreenShare({ view: element, publish: true, option: { systemAudio: false, fillMode: 'contain', profile: '720p_2' } })
        screenVideoReady.value = true
      } else if (!isNativeAppRuntime()) await startLocalScreenShare()
    }
    if (!fromSystem && !(androidNative && !webVideoMeetingActive.value)) uni.showToast({ title: '正在共享整个屏幕', icon: 'none' })
  } catch (error) {
    await stopOwnScreenShare()
    uni.showToast({ title: error?.message || '屏幕共享未启动', icon: 'none' })
  }
}
async function openInviteChooser() {
  if (props.desktopMode) { desktopEmit('invite', { meeting_id: meetingId.value, meeting_code: code.value, title: title.value }); return }
  if (inviteChooserOpening) return
  inviteChooserOpening = true
  const restoreAfterNavigationFailure = () => {
    inviteChooserOpening = false
    inviteChooserRouteActive = false
    if (isNativeAppRuntime()) setNativeMeetingVisible(true)
  }
  uni.navigateTo({
    url: '/pages/common/contactChoose/index?mode=forward',
    events: {
      onChoose: async ({ selected = [] } = {}) => {
        if (!selected.length) return
        uni.showLoading({ title: '正在发送邀请', mask: true })
        let sent = 0
        const payload = { protocol: 'linkx.meeting.invite.v1', customType: CustomType.MeetingInvite, meeting_id: String(meetingId.value), meeting_code: String(code.value), title: title.value || 'LINKX 会议', expires_at: '', started_at: meetingStartedAt.value, meeting_type: 'video' }
        try { const status = await getMeetingStatus(code.value); payload.expires_at = status?.data?.expires_at || status?.expires_at || ''; payload.started_at = status?.data?.started_at || status?.started_at || payload.started_at; calibrateMeetingClock(status?.data || status || {}) } catch {}
        payload.meeting_password = meetingPassword.value || ''
        for (const target of selected) {
          const targetID = target.targetID || target.groupID || target.friendUserID || target.userID
          if (!targetID) continue
          const isGroup = target.targetType === 'group' || Boolean(target.groupID)
          try {
            await getOneConversation({ sourceID: targetID, sessionType: isGroup ? SessionType.Group : SessionType.Single })
            const message = await createCustomMessage(JSON.stringify(payload), payload.protocol, buildMeetingInviteText())
            await sdkSendMessage({ recvID: isGroup ? '' : targetID, groupID: isGroup ? targetID : '', message, offlinePushInfo: { title: '会议邀请', desc: `${payload.title} · 会议号 ${payload.meeting_code}`, iOSPushSound: 'linkx-message.wav', ex: JSON.stringify({ meeting_id: payload.meeting_id, meeting_code: payload.meeting_code, conversationType: isGroup ? SessionType.Group : SessionType.Single }) } })
            sent += 1
          } catch (error) { console.warn('[Meeting] invite send failed:', { targetID, error }) }
        }
        uni.hideLoading()
        uni.showToast({ title: sent ? `已发送 ${sent} 个邀请` : '邀请发送失败', icon: sent ? 'success' : 'none' })
      },
    },
    success: () => {
      inviteChooserOpening = false
      inviteChooserRouteActive = true
      if (isNativeAppRuntime()) setNativeMeetingVisible(false)
    },
    fail: restoreAfterNavigationFailure,
  })
}
async function forceStopScreenShare() { try { await forceStopMeetingScreenShare(meetingId.value); applyScreenState({ active: false }); uni.showToast({ title: '已停止成员共享', icon: 'success' }) } catch (error) { uni.showToast({ title: error?.message || '停止共享失败', icon: 'none' }) } }
function applyMuteAllState(snapshot = {}) {
  const event = Number(snapshot.mute_all_event || 0)
  if (event < lastMuteAllEvent.value) return
  lastMuteAllEvent.value = event
  muteAllActive.value = Boolean(snapshot.mute_all_active ?? (event > 0))
  // Cancelling releases the restriction; it must not open anyone's microphone.
  if (muteAllActive.value) {
    members.value.forEach((member) => {
      if (member.id === uid) {
        if (!host.value) {
          muted.value = true
          member.muted = true
          if (isNativeAppRuntime()) getNativeTRTCEngine()?.setMuted(true)
        }
      } else {
        member.muted = true
      }
      if (isNativeAppRuntime() && !webVideoMeetingActive.value) updateNativeMeetingMember(member)
    })
  }
  syncNativeMeetingStatus()
  syncNativeMeetingButtons()
}
async function muteAll() {
  if (!host.value) return
  try {
    const next = !muteAllActive.value
    const response = await muteAllMeetingParticipants(meetingId.value, next)
    const data = response?.data || response
    applyMuteAllState({ mute_all_event: data.event_id, mute_all_active: data.muted })
    uni.showToast({ title: next ? '已将全员静音' : '已取消全员静音，成员可自行开麦', icon: 'none' })
  } catch (error) { uni.showToast({ title: error?.message || '全员静音操作失败', icon: 'none' }) }
}
async function kick(member) {
  if (!host.value || !member || member.id === uid) return
  try {
    await kickMeetingParticipant(meetingId.value, member.id)
    if (screenShare.value.user_id === member.id) applyScreenState({ active: false })
    removeNativeMeetingMember(member.id)
    nativeMeetingMemberIDs.delete(String(member.id))
    members.value = members.value.filter((item) => item.id !== member.id)
    uni.showToast({ title: '成员已移除', icon: 'success' })
  } catch (error) {
    uni.showToast({ title: error?.message || '移除成员失败', icon: 'none' })
  }
}
async function chooseHostExitAction() {
  return new Promise((resolve) => {
    try {
      uni.showActionSheet({
        itemList: ['离开会议', '结束会议'],
        itemColor: '#1f2937',
        success: ({ tapIndex }) => resolve(Number(tapIndex) === 1 ? 'end' : 'leave'),
        fail: () => resolve('cancel'),
      })
    } catch {
      resolve('cancel')
    }
  })
}

async function confirmMeetingEnd() {
  return new Promise((resolve) => {
    try {
      uni.showModal({
        title: '结束会议',
        content: '结束后所有成员都会退出，且会议号不可继续进入。',
        confirmText: '结束会议',
        confirmColor: '#d84a61',
        cancelText: '取消',
        success: ({ confirm }) => resolve(Boolean(confirm)),
        fail: () => resolve(false),
      })
    } catch {
      resolve(false)
    }
  })
}

async function leaveDirect(endMeetingNow) {
  if (meetingCleanupPromise || meetingCleanupDone) return
  state.value = 'ended'
  try {
    if (endMeetingNow) await endMeeting(meetingId.value)
    else await leaveMeeting(meetingId.value)
    meetingDisposed = true
    await cleanupMeetingResources({ notifyServer: false })
  } catch (error) {
    console.warn('[Meeting] leave failed:', error)
  } finally {
    restoreMeetingTabBar()
    const pages = getCurrentPages()
    if (pages.length > 1) uni.navigateBack()
    else uni.redirectTo({ url: '/pages/meeting/entry' })
  }
}

async function leave() {
  if (meetingCleanupPromise || meetingCleanupDone) return
  if (host.value && isNativeAppRuntime()) setNativeMeetingVisible(false)
  const action = host.value ? await chooseHostExitAction() : 'leave'
  if (action === 'cancel') {
    if (host.value && isNativeAppRuntime()) setNativeMeetingVisible(true)
    return
  }
  if (action === 'end' && !(await confirmMeetingEnd())) {
    if (host.value && isNativeAppRuntime()) setNativeMeetingVisible(true)
    return
  }

  state.value = 'ended'
  try {
    // End must be acknowledged before media/native cleanup. A stuck TRTC
    // teardown must never prevent the backend from publishing meeting.ended.
    if (action === 'end') await endMeeting(meetingId.value)
    else await leaveMeeting(meetingId.value)
    meetingDisposed = true
    await cleanupMeetingResources({ notifyServer: false })
  } catch (error) {
    console.warn('[Meeting] leave failed:', error)
    if (props.desktopMode) { state.value = 'error'; uni.showToast({ title: '离开结果尚未确认，请重试', icon: 'none' }); return }
  } finally {
    restoreMeetingTabBar()
    if (!props.desktopMode) uni.navigateBack({ delta: 1, complete: restoreMeetingTabBar, fail: restoreMeetingTabBar })
  }
  if (props.desktopMode) desktopEmit('close')
}
function restoreMinimizedMeeting() {
  const saved = getMinimizedMeeting()
  if (!saved?.meeting_code) return
  const url = `/pages/meeting/room?meeting_code=${encodeURIComponent(saved.meeting_code)}&meeting_id=${encodeURIComponent(saved.meeting_id || '')}&title=${encodeURIComponent(saved.title || '')}&restored=1`
  uni.navigateTo({
    url,
    fail: () => uni.redirectTo({
      url,
      fail: () => uni.showToast({ title: '无法回到会议', icon: 'none' }),
    }),
  })
}

async function hangupMinimizedMeeting() {
  const saved = getMinimizedMeeting() || {}
  hideNativeMeetingMini()
  clearMeetingMinimized()
  if (isNativeAppRuntime()) {
    setNativeMeetingVisible(false)
    closeNativeMeetingUI()
    releaseNativeTRTCEngine()
  }
  if (saved.meeting_id) {
    try { await leaveMeeting(saved.meeting_id) } catch (error) { console.warn('[Meeting] minimized leave failed:', error) }
  }
}

function minimizeMeeting() {
  moreVisible.value = false
  if (!isNativeAppRuntime()) {
    uni.showToast({ title: '请先复制会议号，再去聊天发送', icon: 'none' })
    return
  }
  markMeetingMinimized({
    meeting_code: code.value,
    meeting_id: meetingId.value,
    title: title.value,
  })
  setNativeMeetingVisible(false)
  const shown = showNativeMeetingMini({
    title: title.value || '会议',
    code: code.value,
    onRestore: restoreMinimizedMeeting,
    onHangup: () => { void hangupMinimizedMeeting() },
  })
  if (!shown) {
    clearMeetingMinimized()
    setNativeMeetingVisible(true)
    uni.showToast({ title: '无法创建会议小窗', icon: 'none' })
    return
  }
  setTimeout(() => {
    uni.navigateBack({
      fail: () => uni.switchTab({ url: '/pages/conversation/list/index' }),
    })
  }, 80)
}
onReady(() => {
  meetingPageReady = true
  if (resolveMeetingPageReady) resolveMeetingPageReady()
})
onShow(() => {
  if (isNativeAppRuntime() && meetingId.value && !isMeetingSessionMinimized()) {
    const pages = typeof getCurrentPages === 'function' ? getCurrentPages() : []
    const top = pages.length ? String(pages[pages.length - 1]?.route || '') : ''
    if (top.includes('contactChoose') || top.includes('contact-choose')) return
    if (inviteChooserRouteActive) inviteChooserRouteActive = false
    // The TRTC session exposes one native event callback. Rebind the meeting
    // callback after returning from a native/uni page so Invite/Mute/Leave
    // cannot be lost if another app module temporarily registered a handler.
    if (nativeMeetingEventHandler) bindNativeTRTCEvents(nativeMeetingEventHandler)
    hideNativeMeetingMini()
    setNativeMeetingVisible(true)
    discussionVisible.value = true
  }
})
async function initializeMeeting(options = {}) {
  if (props.desktopMode && desktopOwner !== `${getIMUserID()}|${getAuthSessionID()}`) return
  meetingDisposed = false
  meetingCleanupDone = false
  const restoring = String(options.restored || '') === '1' || isMeetingSessionMinimized()
  if (restoring) hideNativeMeetingMini()
  discussionSyncToken += 1
  discussionSyncing = false
  discussionSyncQueued = false
  discussionHistoryLoaded = false
  code.value = String(options.meeting_code || '').replace(/\D/g, '')
  meetingPassword.value = String(options.meeting_password || '')
  const requestedDisplayName = Array.from(String(options.display_name || '').trim()).slice(0, 80).join('')
  if (!/^\d{6,9}$/.test(code.value)) { state.value = 'error'; return }
  try {
    const response = await joinMeetingWithPassword(requestedDisplayName)
    if (!desktopCurrent()) return
    const data = response?.data || {}
    meetingMediaData = data
    meetingId.value = String(data.meeting_id || options.meeting_id || '')
    code.value = data.meeting_code || code.value
    title.value = data.title || decodeURIComponent(options.title || '')
    limit.value = Number(data.max_participants || 20)
    role.value = data.role || 'participant'
    calibrateMeetingClock(data)
    applyScreenState(data)
    const hasTencent = Boolean(data?.tencent_credentials || data?.tencentCredentials || String(data.media_provider || '').toLowerCase() === 'tencent')
    if (hasTencent && preferWebVideoMeeting) {
      try {
        await connectTencentWeb(data)
        mediaReconnectAttempts = 0
        console.debug('[Meeting] Web TRTC meeting enabled', { ios: iosNative })
      } catch (webError) {
        if (!iosNative) {
          releaseWebTRTC()
          webVideoMeetingActive.value = false
          addMember(uid, '我', role.value)
          state.value = 'reconnecting'
          console.warn('[Meeting] Web TRTC unavailable; keeping meeting UI available and retrying:', webError?.message || webError)
          scheduleTencentWebReconnect()
        } else {
          releaseWebTRTC()
          webVideoMeetingActive.value = false
          console.warn('[Meeting] Web TRTC unavailable on iOS App-Plus; falling back to native TRTC:', webError?.message || webError)
          await connectNative(data)
          setTimeout(syncNativeMeetingButtons, 300)
        }
      }
    } else if (hasTencent && isNativeAppRuntime()) {
      openNativeMeetingUI(title.value, code.value, role.value === 'host', meetingPassword.value)
      if (restoring) {
        discussionHistoryLoaded = true
        discussionVisible.value = true
        clearMeetingMinimized()
        hideNativeMeetingMini()
        setNativeMeetingVisible(true)
        state.value = 'connected'
        await connectNative(data, { skipEnter: true })
      } else {
        await connectNative(data)
      }
    } else { // #ifdef H5
      await connectLiveKit(data)
      // #endif
    }
    if (!desktopCurrent()) { await cleanupMeetingResources(); return }
    await refresh()
    if (!desktopCurrent()) return
    realtimeEventUnsubscribe = realtime.on('resync_required', event => {
      if (String(event?.channel || '') === `meeting:${meetingId.value}`) void refresh()
    })
    const readyRefresh = realtime.on('ready', () => { if (meetingId.value) void refresh() })
    const previousRealtimeEventUnsubscribe = realtimeEventUnsubscribe
    realtimeEventUnsubscribe = () => { previousRealtimeEventUnsubscribe?.(); readyRefresh?.() }
    const meetingEventUnsubscribe = realtime.on('*', handleRealtimeMeetingEvent)
    // Terminal events get a dedicated listener as well. This avoids losing the
    // end command when wildcard delivery is affected by another module's
    // listener or by native page lifecycle changes.
    realtimeTerminalUnsubscribe = realtime.on('meeting.ended', (event) => {
      console.debug('[Meeting] dedicated ended event received:', { channel: event?.channel, payload: event?.payload })
      const payload = event?.payload || {}
      const id = String(payload.meeting_id || payload.snapshot?.meeting_id || '')
      if (id === meetingId.value || event?.channel === `meeting:${meetingId.value}`) finishRemoteMeeting('会议已结束')
    })
    // Register the consumer before subscribing so a fast terminal event cannot
    // arrive between the subscribe acknowledgement and listener registration.
    realtimeUnsubscribe = await realtime.subscribeMany([`meeting:${meetingId.value}`, `user:${uid}`])
    console.debug('[Meeting] realtime channels subscribed:', { meeting: `meeting:${meetingId.value}`, user: `user:${uid}` })
    const previousRealtimeUnsubscribe = realtimeUnsubscribe
    realtimeUnsubscribe = () => { previousRealtimeUnsubscribe?.(); meetingEventUnsubscribe?.(); realtimeTerminalUnsubscribe?.(); realtimeTerminalUnsubscribe = null }
    syncNativeMeetingStatus(stateText.value)
    void syncDiscussion(true)
    if (discussionTimer) { clearInterval(discussionTimer); discussionTimer = null }
    syncNativeMeetingButtons()
    timer = setInterval(() => { if (timingActive.value) elapsed.value += 1000; else if (scheduledStartMs.value && Date.now() >= scheduledStartMs.value) void pollMeetingClock(); updateCountdown(); if (isNativeAppRuntime() && !webVideoMeetingActive.value) setNativeMeetingTiming(elapsedText.value, remainingMs.value > 0 ? remainingText.value : '') }, 1000)
  } catch (error) {
    if (!desktopCurrent()) return
    const message = String(error?.message || '加入会议失败')
    const cancelled = message.includes('已取消加入')
    state.value = cancelled ? 'ended' : 'error'
    syncNativeMeetingStatus(cancelled ? '已取消加入' : '连接失败')
    if (!cancelled) {
      console.error('[Meeting] room initialization failed:', error)
      uni.showToast({ title: message, icon: 'none' })
    }
    if (cancelled && props.desktopMode) desktopEmit('close')
  }
}
onLoad(options => { if (!props.desktopMode) void initializeMeeting(options) })
onMounted(() => { if (props.desktopMode) { meetingPageReady = true; resolveMeetingPageReady?.(); void initializeMeeting(props.desktopOptions) } })
onUnmounted(() => {
  cancelPasswordGate()
  disposeDesktopBusiness()
  if (consumeMeetingSkipCleanup() || isMeetingSessionMinimized()) {
    if (timer) { clearInterval(timer); timer = null }
    if (discussionTimer) { clearInterval(discussionTimer); discussionTimer = null }
    restoreMeetingTabBar()
    return
  }
  meetingDisposed = true
  nativeMeetingEventHandler = null
  if (realtimeUnsubscribe) { realtimeUnsubscribe(); realtimeUnsubscribe = null }
  if (realtimeEventUnsubscribe) { realtimeEventUnsubscribe(); realtimeEventUnsubscribe = null }
  void cleanupMeetingResources({ notifyServer: true })
  meetingMediaData = null
  clearMeetingWebTRTCHandler(onWebTRTCEvent)
  if (isNativeAppRuntime()) closeNativeMeetingUI()
  restoreMeetingTabBar()
})
onUnload(() => { restoreMeetingTabBar() })
</script>

<!-- #ifdef APP-PLUS -->
<script>
import { dispatchMeetingWebTRTCEvent } from '../../services/meeting-web-trtc-bridge.js'

export default {
  methods: {
    onWebTRTCEvent(event) {
      dispatchMeetingWebTRTCEvent(event)
    },
  },
}
</script>
<!-- #endif -->

<style scoped>
.meeting-room{min-height:100vh;min-height:100dvh;display:flex;flex-direction:column;padding:calc(12px + env(safe-area-inset-top)) 14px calc(14px + env(safe-area-inset-bottom));box-sizing:border-box;color:#edf4ff;background:#071326}.meeting-header{display:flex;align-items:center;min-height:58px}.header-back{width:38px;height:38px;display:flex;align-items:center;justify-content:center;border-radius:12px;background:#142846}.header-back text{font-size:30px;line-height:30px}.header-copy{min-width:0;flex:1;margin-left:10px}.eyebrow{display:block;color:#7da9ff;font-size:9px;font-weight:600;letter-spacing:.18em}.meeting-title{display:block;margin-top:2px;overflow:hidden;color:#f4f8ff;font-size:18px;font-weight:600;text-overflow:ellipsis;white-space:nowrap}.meeting-meta{display:block;margin-top:3px;overflow:hidden;color:#8ea4c5;font-size:10px;text-overflow:ellipsis;white-space:nowrap}.header-count{min-width:42px;padding:7px 9px;border-radius:13px;text-align:center;background:#142846}.header-count text{display:inline}.header-count text:first-child{font-size:18px;font-weight:600}.header-count text:last-child{margin-left:2px;color:#91a8ca;font-size:10px}.meeting-stage{position:relative;flex:1;min-height:440px;margin-top:12px;overflow:hidden;border:1px solid #1a3153;border-radius:24px;background:radial-gradient(circle at 50% 28%,#19365e 0,#0e213e 42%,#0a172c 100%)}.member-grid{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:9px;height:100%;padding:10px;box-sizing:border-box;align-content:center}.member-tile{position:relative;min-height:160px;display:flex;align-items:center;justify-content:center;flex-direction:column;overflow:hidden;border:1px solid #26466f;border-radius:18px;background:linear-gradient(145deg,#1b355a,#142946)}.member-tile.speaking{border-color:#5b9cff;box-shadow:0 0 0 1px #5b9cff55}.member-avatar,.panel-avatar{display:flex;align-items:center;justify-content:center;width:64px;height:64px;border-radius:50%;color:#fff;font-size:25px;font-weight:600;background:linear-gradient(145deg,#4f8cff,#2454a0)}.member-name{display:flex;max-width:90%;margin-top:10px;overflow:hidden;color:#e5efff;font-size:12px}.member-name text{overflow:hidden;text-overflow:ellipsis;white-space:nowrap}.member-status{margin-top:7px;color:#9ab0cf;font-size:9px}.stage-empty{position:absolute;inset:0;display:flex;align-items:center;justify-content:center;flex-direction:column;color:#dce9ff}.empty-icon{width:68px;height:68px;display:flex;align-items:center;justify-content:center;border-radius:22px;color:#94bcff;background:#224979;font-size:34px}.stage-empty>text:nth-child(2){margin-top:16px;font-size:14px}.empty-hint{margin-top:7px;color:#8198ba;font-size:10px}.screen-share-stage{position:absolute;inset:0;display:flex;align-items:center;justify-content:center;background:#02060d}.screen-video{width:100%;height:100%;object-fit:contain}.screen-placeholder{display:flex;align-items:center;justify-content:center;flex-direction:column;color:#dce9ff}.screen-icon{font-size:46px;color:#75a9ff}.screen-owner{margin-top:8px;color:#8ea4c5;font-size:11px}.screen-badge{position:absolute;top:12px;left:12px;padding:7px 10px;border-radius:9px;color:#dce9ff;background:#173d72cc;font-size:10px}.screen-badge text+text{margin-left:7px;color:#9db8dd}.meeting-status{display:flex;align-items:center;min-height:28px;color:#91a8c7;font-size:10px}.status-dot{width:7px;height:7px;margin-right:6px;border-radius:50%;background:#f2b544}.status-dot.connected{background:#41d69a}.status-dot.error{background:#ff667b}.elapsed{margin-left:auto;color:#7791b6}.member-panel{max-height:210px;margin-top:8px;padding:12px;border:1px solid #284668;border-radius:16px;background:#102440}.panel-heading{display:flex;justify-content:space-between;color:#dce9ff;font-size:12px;font-weight:600}.panel-heading text:last-child{color:#88a4c8;font-size:10px;font-weight:400}.member-list{max-height:162px;margin-top:8px}.panel-member{display:flex;align-items:center;justify-content:space-between;padding:7px 0;border-top:1px solid #203a5b}.panel-member-copy{display:flex;align-items:center;min-width:0;color:#dce9ff;font-size:11px}.panel-avatar{width:28px;height:28px;margin-right:8px;font-size:11px}.host-tag{margin-left:7px;padding:3px 5px;border-radius:5px;color:#8eb9ff;background:#1d477a;font-size:8px}.remove-btn{height:27px;margin:0;padding:0 9px;border:0;border-radius:7px;color:#ffafbd;background:#5a2539;font-size:10px;line-height:27px}.more-panel{display:flex;align-items:center;justify-content:space-around;margin-top:8px;padding:10px 4px;border:1px solid #284668;border-radius:16px;background:#102440}.more-item{display:flex;align-items:center;flex-direction:column;color:#d2e2fa;font-size:9px}.more-icon{display:flex;align-items:center;justify-content:center;width:29px;height:29px;margin-bottom:4px;border-radius:9px;color:#9bc2ff;background:#1d3e69;font-size:15px}.meeting-controls{display:flex;align-items:flex-start;justify-content:space-between;gap:4px;margin-top:10px;padding:9px 4px 3px}.control-item{display:flex;align-items:center;min-width:39px;flex:1;flex-direction:column;color:#93aacc;font-size:9px}.control-item.active{color:#dbe9ff}.control-icon{display:flex;align-items:center;justify-content:center;width:38px;height:38px;margin-bottom:5px;border-radius:13px;color:#d2e4ff;background:#193557;font-size:13px;font-weight:600}.control-item.active .control-icon{background:#2a5ca0}.leave-control{color:#ffb0bc}.leave-control .control-icon{color:#fff;background:#c53d57;font-size:20px}.control-item:active .control-icon,.more-item:active .more-icon{transform:scale(.94)}
@media(min-width:700px){.meeting-room{max-width:980px;margin:0 auto;padding-right:28px;padding-left:28px}.meeting-stage{min-height:560px}.member-grid{grid-template-columns:repeat(3,minmax(0,1fr))}.member-tile{min-height:180px}.meeting-controls{padding-right:40px;padding-left:40px}.control-icon{width:46px;height:46px}}

/* TUIRoomKit-style visual layer: the stage is the focus, while status and
   actions remain in compact floating surfaces. Keep these rules after the
   legacy styles so the redesign does not alter the media API. */
.meeting-room{position:relative;min-height:100vh;min-height:100dvh;padding:calc(10px + env(safe-area-inset-top)) 12px calc(92px + env(safe-area-inset-bottom));background:#050b16;color:#eef5ff}
.meeting-header{position:relative;z-index:4;min-height:52px;padding:0 4px}
.header-back{width:36px;height:36px;border:1px solid #ffffff18;border-radius:50%;background:#142238;color:#fff}
.header-copy{margin-left:9px}.eyebrow{font-size:8px;color:#7eabff;letter-spacing:.16em}.meeting-title{font-size:16px}.meeting-meta{color:#91a5c3;font-size:10px}.header-count{min-width:48px;border:1px solid #ffffff14;border-radius:16px;background:#13223a}.header-count text:first-child{font-size:17px}
.meeting-stage{position:relative;z-index:1;min-height:calc(100vh - 210px);min-height:calc(100dvh - 210px);margin-top:8px;border:0;border-radius:22px;background:#091321;box-shadow:inset 0 0 0 1px #ffffff0c;overflow:hidden}
.meeting-stage.has-screen{background:#000}.member-grid{gap:8px;padding:14px;align-content:center}.member-tile{min-height:148px;border:1px solid #ffffff12;border-radius:14px;background:linear-gradient(150deg,#182a45,#0f1c30);box-shadow:0 8px 22px #0003}.member-tile.speaking{border-color:#5795ff;box-shadow:0 0 0 1px #5795ff66,0 8px 22px #0005}.member-avatar{width:58px;height:58px;background:linear-gradient(145deg,#548fff,#214c95);box-shadow:0 8px 18px #0004}.member-name{font-size:11px}.member-status{font-size:9px;color:#8298b7}
.meeting-stage.self-screen{background:#091321}.screen-self-status{position:absolute;right:14px;bottom:14px;left:14px;z-index:3;display:flex;align-items:flex-start;justify-content:center;flex-direction:column;padding:11px 13px;border:1px solid #ffffff18;border-radius:14px;background:#071529d9;color:#dce9ff;font-size:11px;backdrop-filter:blur(12px)}.screen-self-status text+text{margin-top:3px;color:#8da5c4;font-size:9px}
.meeting-room.platform-ios .member-grid{grid-auto-rows:148px}.meeting-room.platform-ios .member-tile{height:148px;min-height:148px;box-sizing:border-box}
.member-video{position:absolute;inset:0;z-index:1;width:100%;height:100%;overflow:hidden;border-radius:14px;background:#02060d}.member-video :deep(video){width:100%!important;height:100%!important;object-fit:cover!important}.member-tile.video-enabled .member-name{position:absolute;left:10px;right:10px;bottom:24px;z-index:2;margin:0;color:#fff;text-shadow:0 1px 5px #000}.member-tile.video-enabled .member-status{position:absolute;left:10px;bottom:8px;z-index:2;margin:0;color:#d4e2f7;text-shadow:0 1px 5px #000}
.screen-share-stage{background:#000}.screen-video{position:absolute;inset:0;width:100%;height:100%;background:#000;object-fit:contain}.screen-video :deep(video){position:absolute!important;inset:0!important;z-index:1;width:100%!important;height:100%!important;max-width:none!important;max-height:none!important;object-fit:contain!important;background:#000}:global(.screen-video video){position:absolute!important;inset:0!important;z-index:1;width:100%!important;height:100%!important;max-width:none!important;max-height:none!important;object-fit:contain!important;background:#000}.screen-fullscreen{position:fixed!important;inset:0!important;z-index:60!important;width:100vw!important;height:100vh!important;height:100dvh!important;border-radius:0!important}.screen-badge{top:14px;left:14px;border:1px solid #ffffff20;border-radius:12px;background:#071529d9;backdrop-filter:blur(12px)}.screen-actions{position:absolute;top:14px;right:14px;z-index:4;display:flex;gap:8px}.screen-action{height:32px;margin:0;padding:0 12px;border:1px solid #ffffff2b;border-radius:10px;color:#edf5ff;background:#071529d9;font-size:11px;line-height:32px;backdrop-filter:blur(12px)}.screen-placeholder{position:absolute;inset:0;z-index:2;display:flex;align-items:center;justify-content:center;flex-direction:column;box-sizing:border-box;padding:28px;text-align:center;color:#dce9ff}.screen-icon{width:56px;height:56px;display:flex;align-items:center;justify-content:center;border-radius:17px;background:#153461;color:#83b2ff;font-size:27px}.screen-owner{margin-top:8px;color:#8da5c4}.share-tip{position:absolute;left:14px;bottom:14px;padding:8px 11px;border:1px solid #ffffff16;border-radius:10px;background:#06101ed9;color:#d6e6ff;font-size:10px;backdrop-filter:blur(12px)}.share-tip text+text{display:block;margin-top:3px;color:#8399b8;font-size:9px}
.meeting-status{position:relative;z-index:4;min-height:24px;margin:7px 5px 0;padding:0 3px;color:#8da3c1}.status-dot{box-shadow:0 0 0 3px #41d69a20}.member-panel,.more-panel{position:relative;z-index:6;border:1px solid #ffffff18;border-radius:18px;background:#101e33f5;box-shadow:0 14px 34px #0008;backdrop-filter:blur(18px)}.more-panel{position:fixed;left:12px;right:12px;bottom:calc(88px + env(safe-area-inset-bottom));z-index:19;display:grid;grid-template-columns:repeat(4,minmax(0,1fr));gap:8px;max-height:min(42vh,280px);overflow-y:auto;padding:12px 10px;overscroll-behavior:contain}.more-icon{background:#1b3b68}.more-item{min-width:0;justify-content:flex-start;padding:7px 3px;border:1px solid #ffffff0b;border-radius:12px;background:#132641}.more-item text:last-child{max-width:100%;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}.member-panel{max-height:230px}.panel-member{border-color:#ffffff12}
.meeting-controls{position:fixed;z-index:20;left:12px;right:12px;bottom:calc(10px + env(safe-area-inset-bottom));height:68px;margin:0;padding:6px 5px;border:1px solid #ffffff18;border-radius:22px;background:#101e33ee;box-shadow:0 12px 34px #0009;backdrop-filter:blur(20px)}.control-item{min-width:40px;color:#8da4c4;font-size:8px}.control-icon{width:38px;height:38px;margin-bottom:3px;border-radius:14px;color:#d9e8ff;background:#1a3457;font-size:13px}.control-item.active .control-icon{background:#2f65af;color:#fff}.leave-control .control-icon{background:#d84a61}.control-item:active .control-icon{transform:scale(.92)}
.meeting-room.platform-ios.native-meeting-mode .meeting-header,.meeting-room.platform-ios.native-meeting-mode .meeting-status,.meeting-room.platform-ios.native-meeting-mode .meeting-controls{visibility:hidden;pointer-events:none}
.meeting-room.platform-ios.native-meeting-mode{padding:calc(10px + env(safe-area-inset-top)) 14px calc(94px + env(safe-area-inset-bottom))}
.meeting-room.platform-ios.native-meeting-mode .meeting-stage{min-height:calc(100vh - 212px);min-height:calc(100dvh - 212px);margin-top:8px;border:1px solid #1e3554;border-radius:24px}
.meeting-room.platform-ios.native-meeting-mode .member-grid{align-content:start;gap:10px;padding:16px 18px}
.meeting-room.platform-ios.native-meeting-mode .member-tile{height:184px;min-height:184px;border-color:#27466b;border-radius:16px;background:#162a45}
@media(min-width:700px){.meeting-controls{left:50%;right:auto;width:650px;transform:translateX(-50%)}.meeting-stage{min-height:calc(100vh - 210px);min-height:calc(100dvh - 210px)}}.meeting-controls .control-item:nth-child(3),.meeting-controls .control-item:nth-child(4){display:none}.more-panel-extra{bottom:calc(156px + env(safe-area-inset-bottom));z-index:21}

.discussion-panel{position:fixed;left:12px;right:12px;bottom:calc(88px + env(safe-area-inset-bottom));z-index:30;display:flex;max-height:min(58vh,520px);flex-direction:column;overflow:hidden;border:1px solid #ffffff1c;border-radius:18px;background:#101e33f5;box-shadow:0 14px 40px #000a;backdrop-filter:blur(18px)}
.discussion-header{display:flex;align-items:center;min-height:44px;padding:0 14px;color:#e8f2ff;font-size:14px;font-weight:600}
.discussion-count{margin-left:7px;color:#8da5c4;font-size:11px;font-weight:400}.discussion-close{margin-left:auto;color:#9eb6d6;font-size:24px}
.discussion-list{height:0;flex:1;min-height:0;max-height:360px;padding:8px 12px 76px;box-sizing:border-box;overscroll-behavior:contain}.discussion-empty{padding:60px 0;color:#8097b8;text-align:center;font-size:12px}
.discussion-message{display:flex;gap:8px;margin:8px 0}.discussion-message.mine{flex-direction:row-reverse}.discussion-avatar{display:flex;align-items:center;justify-content:center;width:28px;height:28px;flex:0 0 28px;border-radius:50%;color:#fff;background:#2f65af;font-size:11px}.discussion-bubble{max-width:78%;padding:7px 9px;border-radius:10px;background:#1c3454}.discussion-message.mine .discussion-bubble{background:#2b5eaa}.discussion-author,.discussion-text,.discussion-time{display:block}.discussion-author{color:#a9c2df;font-size:9px}.discussion-text{margin-top:3px;color:#f0f6ff;font-size:12px;line-height:18px;word-break:break-word;white-space:normal;overflow:visible;text-overflow:clip}.discussion-time{margin-top:3px;color:#94aaca;font-size:8px}
.discussion-composer{position:relative;z-index:2;display:flex;flex:0 0 auto;gap:7px;align-items:center;min-height:52px;padding:9px;border-top:1px solid #ffffff18;background:#101e33}.discussion-input{min-width:0;flex:1;height:34px;padding:0 10px;border:1px solid #ffffff16;border-radius:9px;color:#edf5ff;background:#091a30;font-size:12px}.discussion-send{width:52px;height:34px;padding:0;border:0;border-radius:9px;color:#fff;background:#2f65af;font-size:11px;line-height:34px}.discussion-send[disabled]{opacity:.45}
.header-rename{display:block;margin-top:3px;color:#83b4ff;font-size:9px;text-align:center}.panel-member-actions{display:flex;align-items:center;gap:6px}.rename-btn{height:27px;margin:0;padding:0 9px;border:0;border-radius:7px;color:#b8d4ff;background:#234a7e;font-size:10px;line-height:27px}

/* iOS TRTC frames are inserted immediately below WKWebView. Only media
   windows are transparent; the remaining Vue UI continues to paint normally
   and stays fully interactive above the native video. */
.meeting-room.platform-ios.native-video-layer{background:#050b16}
.meeting-room.platform-ios.native-video-layer .meeting-stage,
.meeting-room.platform-ios.native-video-layer .meeting-stage.has-screen,
.meeting-room.platform-ios.native-video-layer .member-grid,
.meeting-room.platform-ios.native-video-layer .member-tile.video-enabled,
.meeting-room.platform-ios.native-video-layer .member-video,
.meeting-room.platform-ios.native-video-layer .screen-share-stage,
.meeting-room.platform-ios.native-video-layer .screen-video{background:transparent}
.meeting-room.platform-ios.native-video-layer .meeting-header,
.meeting-room.platform-ios.native-video-layer .meeting-status{background:#050b16}
:global(html:has(.meeting-room.platform-ios.native-video-layer)),
:global(body:has(.meeting-room.platform-ios.native-video-layer)),
:global(uni-page:has(.meeting-room.platform-ios.native-video-layer)),
:global(uni-page-wrapper:has(.meeting-room.platform-ios.native-video-layer)),
:global(uni-page-body:has(.meeting-room.platform-ios.native-video-layer)){background:#050b16!important}
 .screen-grid-hidden{visibility:hidden;pointer-events:none}
.meeting-room.platform-ios .member-grid{overflow-y:auto}
.member-avatar-image,.panel-avatar-image{display:block;object-fit:cover}

.meeting-room{display:flex;flex-direction:column;color:#1c1c1e;background:#f2f3f5;padding:calc(10px + env(safe-area-inset-top)) 12px 0}
.meeting-header,.meeting-status{background:transparent}
.header-back{border:0;background:#fff;box-shadow:0 0 0 1px rgb(16 24 40 / .06)}
.header-back text{color:#1c1c1e}
.eyebrow{color:#2f7cff}
.meeting-title{color:#1c1c1e}
.meeting-meta{color:#8b919a}
.header-count{border:0;background:#fff;color:#1c1c1e;box-shadow:0 0 0 1px rgb(16 24 40 / .06)}
.meeting-stage{min-height:168px;margin-top:8px;border:0;border-radius:0;background:transparent;box-shadow:none}
.member-grid{display:grid;grid-template-columns:repeat(4,minmax(0,1fr));gap:8px;padding:0;align-content:start}
.member-tile{min-height:92px;height:auto;border:0;border-radius:0;background:transparent;box-shadow:none}
.member-avatar{width:64px;height:64px;background:#2f7cff}
.member-name{margin-top:6px;color:#8b919a;font-size:11px;justify-content:center}
.member-status{display:none}
.meeting-status{color:#8b919a}
.discussion-panel{position:relative;left:auto;right:auto;bottom:auto;z-index:2;display:flex;max-height:none;flex:1;min-height:120px;margin-top:8px;border:0;border-radius:0;background:transparent;box-shadow:none;backdrop-filter:none;order:0}
.discussion-header{color:#1c1c1e}
.discussion-close{display:none}
.discussion-list{max-height:none;padding:8px 0 8px}
.discussion-bubble{background:#fff;box-shadow:0 0 0 1px rgb(16 24 40 / .06)}
.discussion-message.mine .discussion-bubble{background:#fff}
.discussion-text{color:#1c1c1e}
.discussion-author{color:#2f7cff}
.discussion-composer{border-top:0;background:transparent}
.discussion-input{border:0;border-radius:22px;color:#1c1c1e;background:#fff;box-shadow:0 0 0 1px rgb(16 24 40 / .06);font-size:16px}
.discussion-at{width:24px;height:24px;flex-shrink:0;margin-right:8px}
.discussion-send{display:flex;align-items:center;justify-content:center;width:44px;height:44px;padding:0;border:0;border-radius:22px;background:#2f7cff}
.discussion-send.disabled{opacity:.45}
.discussion-send-icon{width:20px;height:20px;filter:brightness(0) invert(1)}
.member-panel,.more-panel{border:0;background:#fff;box-shadow:0 0 0 1px rgb(16 24 40 / .06),0 8px 24px rgb(16 24 40 / .08);backdrop-filter:none}
.more-panel{grid-template-columns:repeat(3,minmax(0,1fr));bottom:calc(88px + env(safe-area-inset-bottom))}
.more-item{border:0;background:transparent;color:#1c1c1e}
.more-png{width:28px;height:28px;margin-bottom:6px}
.meeting-controls{position:relative;left:auto;right:auto;bottom:auto;z-index:4;height:auto;margin-top:4px;padding:8px 0 calc(8px + env(safe-area-inset-bottom));border:0;border-radius:0;background:#f2f3f5;box-shadow:none;backdrop-filter:none}
.control-item{color:#8b919a;font-size:10px}
.control-png{width:24px;height:24px;margin-bottom:4px}
.control-item.off .control-png,.control-item.active .control-png{width:24px}
.hangup-png{width:44px;height:44px;margin-bottom:0;border-radius:14px}
.control-icon{display:none}
.leave-control{color:#ff3b30}
.leave-control text{color:#8b919a}

/* LINKX shared meeting surface: keep H5/App controls on the same token set. */
.meeting-room.web-meeting{color:var(--linkx-ink);background:var(--linkx-bg);font-family:var(--linkx-font-sans)}
.meeting-room.web-meeting .meeting-header{background:transparent}
.meeting-room.web-meeting .header-back,.meeting-room.web-meeting .header-count{border:1px solid var(--linkx-line);background:var(--linkx-paper);color:var(--linkx-ink);box-shadow:var(--im-shadow-soft)}
.meeting-room.web-meeting .eyebrow{font-family:var(--linkx-font-display);color:var(--linkx-blue);font-weight:600}
.meeting-room.web-meeting .meeting-title{color:var(--linkx-ink);font-weight:600}.meeting-room.web-meeting .meeting-meta,.meeting-room.web-meeting .meeting-status{color:var(--linkx-muted)}
.meeting-room.web-meeting .meeting-stage{border:1px solid var(--linkx-line);background:var(--linkx-paper);box-shadow:var(--im-shadow-soft)}
.meeting-room.web-meeting .member-tile{border:1px solid var(--linkx-line);background:var(--linkx-paper-soft);box-shadow:none}.meeting-room.web-meeting .member-tile.speaking{border-color:var(--linkx-blue);box-shadow:0 0 0 3px var(--linkx-blue-soft)}
.meeting-room.web-meeting .member-name{color:var(--linkx-ink-soft)}.meeting-room.web-meeting .member-status{color:var(--linkx-muted)}
.meeting-room.web-meeting .member-avatar{background:linear-gradient(145deg,var(--linkx-blue-bright),var(--linkx-blue-deep))}
.meeting-room.web-meeting .meeting-controls{left:50%;right:auto;width:min(650px,calc(100% - 24px));transform:translateX(-50%);border:1px solid var(--linkx-line);background:rgb(255 255 255 / .94);box-shadow:var(--im-shadow-card);backdrop-filter:blur(18px)}
.meeting-room.web-meeting .control-item{color:var(--linkx-muted)}.meeting-room.web-meeting .control-item.active{color:var(--linkx-blue)}.meeting-room.web-meeting .control-icon{color:var(--linkx-blue);background:var(--linkx-blue-soft)}.meeting-room.web-meeting .control-item.active .control-icon{color:#fff;background:var(--linkx-blue)}.meeting-room.web-meeting .leave-control .control-icon{color:#fff;background:var(--linkx-danger)}
.meeting-room.web-meeting .more-panel,.meeting-room.web-meeting .member-panel,.meeting-room.web-meeting .discussion-panel{border-color:var(--linkx-line);background:rgb(255 255 255 / .97);box-shadow:var(--im-shadow-card);backdrop-filter:blur(18px)}
.meeting-room.web-meeting .more-item{border-color:var(--linkx-line);background:var(--linkx-paper-soft);color:var(--linkx-ink-soft)}.meeting-room.web-meeting .more-item.disabled{opacity:.5;pointer-events:none}.meeting-room.web-meeting .discussion-header,.meeting-room.web-meeting .discussion-text{color:var(--linkx-ink)}.meeting-room.web-meeting .discussion-bubble,.meeting-room.web-meeting .discussion-message.mine .discussion-bubble{background:var(--linkx-paper-soft);box-shadow:0 0 0 1px var(--linkx-line)}.meeting-room.web-meeting .discussion-author{color:var(--linkx-blue)}.meeting-room.web-meeting .discussion-time{color:var(--linkx-muted)}
.meeting-room.web-meeting .discussion-composer{border-color:var(--linkx-line);background:var(--linkx-paper)}.meeting-room.web-meeting .discussion-input{border-color:var(--linkx-line);color:var(--linkx-ink);background:var(--linkx-paper-soft)}.meeting-room.web-meeting .discussion-send{background:var(--linkx-blue)}
.meeting-room.desktop-meeting{display:grid;grid-template-columns:minmax(0,1fr) 320px;grid-template-rows:64px minmax(160px,1fr) 32px 58px;gap:0 18px;width:100%;height:100%;min-height:0;max-width:none;flex:1;margin:0;padding:0 20px 16px;overflow:hidden;background:#f7f9fc}.desktop-meeting .meeting-header{grid-column:1 / -1;min-height:0;padding:0}.desktop-meeting .header-back,.desktop-meeting .eyebrow{display:none}.desktop-meeting .header-copy{margin:0}.desktop-meeting .meeting-title{font-size:17px}.desktop-meeting .meeting-meta{font-size:12px}.desktop-meeting .meeting-stage{grid-column:1;grid-row:2;min-height:0;height:100%;margin:0;border-radius:10px;background:#101c2e!important;box-shadow:none!important;overflow:hidden}.desktop-meeting .member-grid{height:100%;grid-template-columns:repeat(auto-fit,minmax(180px,1fr));padding:12px;gap:12px;align-content:start}.desktop-meeting .member-tile{min-height:170px;border-radius:8px;border-color:#34445c!important;background:#202f45!important}.desktop-meeting .member-name{color:#eff4ff!important;font-size:13px}.desktop-meeting .member-status{color:#a4b6cf!important;font-size:11px}.desktop-meeting .member-avatar{width:62px;height:62px;font-size:25px;background:#315584!important}.desktop-meeting .discussion-panel{grid-column:2;grid-row:2 / 5;position:relative;inset:auto;min-height:0;height:100%;max-height:none;margin:0;border:1px solid #e5eaf1;border-radius:9px;background:#fff!important;box-shadow:none!important;backdrop-filter:none;overflow:hidden;order:initial}.desktop-meeting .discussion-header{height:44px;flex:none;padding:0 14px;border-bottom:1px solid #e5eaf1;font-size:14px}.desktop-meeting .discussion-close{display:none}.desktop-meeting .discussion-list{flex:1;min-height:0;height:0;padding:12px;box-sizing:border-box}.desktop-meeting .discussion-text{font-size:13px;line-height:1.7}.desktop-meeting .discussion-avatar{width:28px;height:28px;flex:none}.desktop-meeting .discussion-composer{padding:12px}.desktop-meeting .discussion-input{min-height:38px;font-size:13px}.desktop-meeting .meeting-status{grid-column:1;grid-row:3;font-size:12px}.desktop-meeting .meeting-controls{grid-column:1;grid-row:4;position:static;transform:none;width:auto;margin:0;padding:4px 0;justify-content:flex-start;gap:10px;background:transparent!important;border:0!important;box-shadow:none!important;backdrop-filter:none}.desktop-meeting .control-item{flex:none;min-width:64px;font-size:12px;cursor:pointer}.desktop-meeting .control-png{width:25px;height:25px}.desktop-meeting .control-item:nth-child(4),.desktop-meeting .control-item:nth-child(5){display:none}.desktop-meeting .leave-control{margin-left:auto}.desktop-meeting-actions{grid-column:1;grid-row:1;align-self:center;justify-self:end;display:flex;gap:8px;margin-left:220px;z-index:6}.desktop-meeting-actions button{font:inherit;font-size:12px;border:1px solid #d8e1ee;color:#165dff;background:#fff;padding:7px 10px;border-radius:6px;margin:0;line-height:1.4;cursor:pointer}.desktop-meeting .member-panel{position:absolute;z-index:10;right:360px;top:72px;max-height:55%;width:300px;margin:0;padding:16px;border:1px solid #e5eaf1;background:#fff;overflow:auto}.desktop-meeting .member-list{max-height:45vh}.desktop-meeting .panel-member-copy{color:#14213a}.desktop-meeting .panel-heading{color:#14213a}.desktop-meeting .more-panel{display:none}.desktop-meeting .screen-video{position:absolute;inset:0}.desktop-meeting .meeting-header .header-count{display:none}@media(max-width:1050px){.meeting-room.desktop-meeting{grid-template-columns:minmax(0,1fr) 280px;padding:0 12px 12px;gap:0 10px}.desktop-meeting-actions{gap:4px;margin-left:160px}.desktop-meeting-actions button{padding:6px;font-size:11px}.desktop-meeting .member-grid{grid-template-columns:repeat(auto-fit,minmax(140px,1fr))}.desktop-meeting .member-panel{right:300px}}
.desktop-meeting .member-panel{display:none}.desktop-meeting .desktop-native-controls{align-items:center;gap:10px}.desktop-native-controls button,.desktop-members button{font:inherit;font-size:12px;padding:8px 12px;margin:0;border:1px solid #d8e1ee;background:#fff;color:#14213a;border-radius:6px;line-height:1.5;cursor:pointer}.desktop-native-controls button[aria-pressed=true]{background:#eaf1ff;color:#165dff}.desktop-native-controls button:disabled{opacity:.45;cursor:default}.desktop-native-controls .desktop-leave{margin-left:auto;color:#b43a49;border-color:#f2dbe0}.desktop-members{position:absolute;right:356px;top:72px;z-index:12;background:#fff;border:1px solid #dce4ef;border-radius:8px;width:310px;max-height:65%;overflow:auto;padding:16px;box-sizing:border-box;box-shadow:0 8px 22px #14213a14}.desktop-members header{display:flex;align-items:center;justify-content:space-between;gap:10px}.desktop-members h3{margin:0;font-size:14px}.desktop-members ul{list-style:none;margin:12px 0 0;padding:0}.desktop-members li{display:flex;justify-content:space-between;gap:10px;padding:12px 0;border-top:1px solid #e5eaf1;font-size:13px}.desktop-members strong{overflow-wrap:anywhere;font-weight:500}.desktop-members small{display:block;color:#65758b;font-size:11px;margin-top:5px}.desktop-members button{flex:none;align-self:center;padding:5px 8px}.desktop-meeting button:focus-visible{outline:2px solid #165dff;outline-offset:3px}.desktop-native-controls button:nth-child(4){display:block}@media(max-width:1050px){.desktop-members{right:304px}.desktop-native-controls button{font-size:11px;padding:8px}}
.desktop-meeting .member-grid{display:block;padding:0}.desktop-meeting .member-grid :deep(.uni-scroll-view-content){display:grid;grid-template-columns:repeat(auto-fit,minmax(180px,1fr));gap:12px;padding:12px;box-sizing:border-box;align-content:start}.desktop-meeting .member-video :deep(video){object-fit:contain}@media(max-width:1050px){.desktop-meeting .member-grid :deep(.uni-scroll-view-content){grid-template-columns:repeat(auto-fit,minmax(140px,1fr))}}
</style>
<style scoped>
.desktop-meeting-discussion{grid-column:2;grid-row:2 / 5;height:100%}
.meeting-room{position:relative}
.password-gate{position:absolute;inset:0;z-index:40;display:flex;align-items:center;justify-content:center;background:rgb(7 19 38 / .72)}
.password-gate-card{display:flex;width:min(360px,calc(100% - 48px));flex-direction:column;gap:10px;padding:22px 20px;border:1px solid #dce4ef;border-radius:12px;background:#fff;color:#14213a;box-shadow:0 16px 40px rgb(20 33 58 / .18)}
.password-gate-title{font-size:16px;font-weight:600}
.password-gate-hint{color:#65758b;font-size:13px;line-height:1.5}
.password-gate-input{height:40px;padding:0 12px;border:1px solid #d8e1ee;border-radius:8px;background:#f7f9fc;color:#14213a;font-size:14px}
.password-gate-actions{display:flex;justify-content:flex-end;gap:8px;margin-top:6px}
.password-gate-actions button{margin:0;padding:8px 14px;border:1px solid #d8e1ee;border-radius:8px;background:#fff;color:#14213a;font:inherit;font-size:13px;line-height:1.4;cursor:pointer}
.password-gate-join{color:#fff !important;border-color:#165dff !important;background:#165dff !important}
.meeting-room.desktop-meeting .password-gate{grid-column:1 / -1;grid-row:1 / -1}
</style>
