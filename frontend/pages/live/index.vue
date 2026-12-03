<template>
  <view class="live-center" :class="{ 'desktop-live-studio': desktopMode }">
    <NavBar v-if="!desktopMode" title="直播中心" back-label="返回" />
    <scroll-view scroll-y class="live-scroll">
      <view class="live-content">
        <view v-if="!desktopMode" class="live-hero">
          <text class="hero-brand">LINKX LIVE</text>
          <text class="hero-title">看直播，也能独立开播</text>
          <text class="hero-copy">手机看直播、发弹幕。电脑浏览器通过权限后可开播、投屏和连麦。</text>
          <view class="hero-tags"><text class="hero-tag">手机观看</text><text class="hero-tag">PC 开播</text><text class="hero-tag">直播 ID 可分享</text></view>
        </view>

        <view v-if="!desktopMode" class="browse-card">
          <view class="browse-heading">
            <view class="browse-title-row">
              <text class="card-title">正在直播</text>
              <text class="browse-count">{{ liveList.length }}</text>
            </view>
            <button class="refresh-button" :disabled="liveListLoading" @click="loadLiveList">{{ liveListLoading ? '刷新中' : '刷新' }}</button>
          </view>
          <view v-if="reservations.length" class="upcoming-block">
            <text class="card-title">即将开播</text>
            <view v-for="item in reservations" :key="item.id" class="live-list-item">
              <view class="live-list-copy">
                <text class="live-list-title">{{ item.title || 'LINKX 直播' }}</text>
                <text class="live-list-meta">{{ item.creator_name || '主播' }} · {{ item.starts_at }}</text>
              </view>
              <button v-if="item.mine" class="secondary-button live-open-button" disabled>我的预告</button>
              <button v-else class="secondary-button live-open-button" :disabled="reservationBusy" @click="toggleReservation(item)">{{ item.reserved ? '已预约' : '预约' }}</button>
            </view>
          </view>
          <text class="card-copy browse-copy">点进列表，或粘贴好友发来的直播 ID。</text>
          <view class="live-id-entry"><input v-model="liveIdInput" class="live-id-input" maxlength="128" confirm-type="go" placeholder="输入直播 ID，例如 live_…" @confirm="joinById" /><button class="secondary-button live-id-button" @click="joinById">进入</button></view>
          <view v-if="liveListLoading && !liveList.length" class="list-state"><view class="list-skeleton"></view><view class="list-skeleton short"></view><text>正在加载直播列表…</text></view>
          <view v-else-if="!liveList.length" class="list-state"><text class="empty-title">当前暂无正在直播</text><text class="empty-copy">有人开播后会出现在这里，也可以直接输入直播 ID。</text></view>
          <view v-else class="live-list">
            <view v-for="stream in liveList" :key="stream.stream_id" class="live-list-item" hover-class="live-list-item-hover" hover-stay-time="80" @click="openLive(stream.stream_id)">
              <view class="live-list-dot"></view>
              <view class="live-list-copy">
                <text class="live-list-title">{{ stream.title || 'LINKX 直播' }}</text>
                <text class="live-list-meta">{{ stream.creator_name || '主播' }}</text>
              </view>
              <button class="secondary-button live-open-button" @click.stop="openLive(stream.stream_id)">观看</button>
            </view>
          </view>
        </view>
        <details v-if="desktopMode" class="desktop-live-applications"><summary @click="!applicationsLoaded && loadLiveApplications(true)">直播申请记录</summary><p v-if="applicationError" role="alert">{{ applicationError }}</p><p v-if="!applicationRows.length && !applicationLoading">暂无申请记录</p><ul><li v-for="item in applicationRows" :key="item.id"><strong>{{ applicationStatus(item.status) }}</strong><time>{{ item.created_at }}</time><p>{{ item.description }}</p><small v-if="item.admin_remark">{{ item.admin_remark }}</small></li></ul><button :disabled="applicationLoading" @click="loadLiveApplications(true)">{{ applicationLoading ? '加载中…' : '刷新记录' }}</button><button v-if="applicationMore" :disabled="applicationLoading" @click="loadLiveApplications(false)">加载更多</button></details>
        <view v-if="loading" class="state-card"><text>正在加载直播权限…</text></view>
        <template v-else>
          <view v-if="!isDesktop" class="permission-card">
            <view class="permission-heading"><view class="permission-icon">▶</view><view><text class="card-title">手机端观看直播</text><text class="card-copy">开播、投屏和连麦请用电脑浏览器打开 LINKX。</text></view></view>
            <button class="secondary-button" @click="loadLiveList">刷新直播列表</button>
          </view>
          <view v-else-if="!canStart" class="permission-card">
            <view class="permission-heading"><view class="permission-icon">◎</view><view><text class="card-title">申请发起直播</text><text class="card-copy">通过审核后，可在电脑浏览器开启摄像头、麦克风、投屏和连麦。</text></view></view>
            <view v-if="application" class="application-status" :class="'status-' + application.status"><text>{{ applicationStatus(application.status) }}</text><text v-if="application.admin_remark">{{ application.admin_remark }}</text></view>
            <textarea v-model="description" class="apply-input" maxlength="500" placeholder="请说明直播内容和使用场景" />
            <button class="primary-button" :disabled="submitting || application?.status === 'pending'" @click="submitApplication">{{ submitting ? '提交中…' : application?.status === 'pending' ? '等待审核' : '提交直播申请' }}</button>
          </view>

          <view v-else class="studio-card" :class="{ 'has-live-session': desktopMode && !!liveSession }">
            <view class="studio-top">
              <view class="studio-heading">
                <view>
                  <text class="card-title">{{ liveSession ? '直播控制台' : '发起直播' }}</text>
                  <text class="card-copy">{{ studioCopy }}</text>
                </view>
                <text v-if="liveSession" class="live-pill" :class="{ 'is-live': clientState === 'live', 'is-wait': clientState !== 'live' }">{{ clientState === 'live' ? '推流中' : clientState === 'preparing' ? '准备中' : '待推流' }}</text>
              </view>
              <view v-if="!liveSession" class="title-field"><input v-model="title" class="title-input" type="text" maxlength="120" confirm-type="done" placeholder="直播标题（可选）" /><text class="field-count">{{ title.length }}/120</text></view>
              <view v-if="!liveSession" class="farm-push" :class="{ disabled: starting || reservationBusy }" @click="togglePushToFarm">
                <view class="farm-push-box" :class="{ on: pushToFarm }"></view>
                <text>推送到农场</text>
              </view>
              <text v-if="!liveSession" class="studio-hint">勾选后，农场首页会显示这场直播。已经预约的，再勾一次就会保存。</text>
              <view v-if="!liveSession && isDesktop" class="reservation-box">
                <text class="card-copy">可以提前点「开始直播」准备。观众要到预约时间才看得到。把直播号发给要上画面的人。过了半小时还没开，预告会过期。</text>
                <view v-if="myReservation" class="live-list-item">
                  <view class="live-list-copy"><text class="live-list-title">已预约 {{ myReservation.starts_at }}</text><text class="live-list-meta">{{ myReservation.title }}</text></view>
                  <button class="secondary-button" :disabled="reservationBusy" @click="cancelReservation">取消预约</button>
                </view>
                <view v-else class="title-field"><div class="reservation-picks"><select class="reservation-pick" aria-label="开播日期" v-model="reservationDate" :disabled="reservationBusy"><option value="">选择日期</option><option v-for="day in reservationDays" :key="day.value" :value="day.value">{{ day.label }}</option></select><select class="reservation-pick" aria-label="开播小时" v-model="reservationHour" :disabled="reservationBusy"><option value="">时</option><option v-for="hour in reservationHours" :key="hour" :value="hour">{{ hour }}时</option></select><select class="reservation-pick" aria-label="开播分钟" v-model="reservationMinute" :disabled="reservationBusy"><option value="">分</option><option v-for="minute in reservationMinutes" :key="minute" :value="minute">{{ minute }}分</option></select></div><button type="button" class="secondary-button" :disabled="reservationBusy" @click="createReservation">预约开播</button></view>
              </view>
              <view class="virtual-row">
                <text class="virtual-label">虚拟人数</text>
                <input v-model="virtualViewers" class="virtual-input" type="number" maxlength="7" :disabled="!virtualReady || virtualSaving" />
                <button type="button" class="secondary-button virtual-save" :disabled="!virtualReady || virtualSaving" @click="saveVirtualViewers">{{ virtualSaving ? '保存中…' : '保存' }}</button>
              </view>
              <text class="studio-hint">观众看到的在线人数是真实人数加上这个数。</text>
              <div v-if="desktopMode" class="desktop-device-row"><label>摄像头<select v-model="selectedCamera" :disabled="starting || deviceBusy" @change="changeDesktopDevice('video')"><option value="">系统默认摄像头</option><option v-for="(device, index) in cameras" :key="device.deviceId" :value="device.deviceId">{{ device.label || `摄像头 ${index + 1}` }}</option></select></label><label>麦克风<select v-model="selectedMicrophone" :disabled="starting || deviceBusy" @change="changeDesktopDevice('audio')"><option value="">系统默认麦克风</option><option v-for="(device, index) in microphones" :key="device.deviceId" :value="device.deviceId">{{ device.label || `麦克风 ${index + 1}` }}</option></select></label><button :disabled="starting || deviceBusy" @click="loadDesktopDevices">刷新设备</button><button type="button" @click="pickCover">{{ coverReady ? '更换封面' : '设置封面' }}</button><button type="button" :disabled="!coverReady" @click="clearCover">默认封面</button></div>
              <view v-if="liveSession" class="preview-stage" :class="{ 'is-camera-on': studioPushing && (cameraEnabled || mainGuestCamera), 'is-camera-off': studioPushing && !cameraEnabled && !screenSharing && !guestPresenter && !mainGuestCamera }">
                <view v-show="showHostStage" id="live-local-video" class="local-video">
                  <text v-if="!studioPushing" class="local-video-placeholder">待推流<small>点下方「恢复直播」后观众才能看到</small></text>
                  <text v-else-if="clientState === 'preparing' && !cameraEnabled && !screenSharing" class="local-video-placeholder">准备中<small>观众要到预约时间才看得到</small></text>
                  <text v-else-if="!cameraEnabled && !screenSharing" class="local-video-placeholder">摄像头关着<small>观众现在看到的是封面</small></text>
                </view>
                <view v-show="screenSharing && !mainGuestCamera && !guestPresenter && !cameraEnabled" id="live-screen-video" class="local-video screen-video"></view>
                <view v-show="guestPresenter && !mainGuestCamera" id="live-guest-screen" class="local-video screen-video"></view>
                <view v-show="mainGuestCamera" id="live-guest-camera" class="local-video"></view>
                <view v-show="previewGuests.length" class="guest-tiles">
                  <view v-for="guest in previewGuests" :key="guest.rtc_user_id" class="guest-tile">
                    <view :id="guestTileId(guest.rtc_user_id)" class="guest-tile-video"></view>
                    <text class="guest-tile-name">{{ guest.name || '连麦' }}</text>
                  </view>
                </view>
                <text v-if="audioOnlyGuests.length" class="preview-audio">{{ audioOnlyLabel }}</text>
                <text v-if="mainGuestCamera" class="preview-label is-live">嘉宾摄像头 · {{ mainGuestCamera.name || '连麦' }}</text>
                <text v-else-if="guestPresenter" class="preview-label is-live">嘉宾投屏 · {{ guestPresenter.name }}</text>
                <text v-else-if="cameraEnabled" class="preview-label is-live">摄像头开着</text>
                <text v-else-if="screenSharing" class="preview-label">正在共享的画面</text>
                <text v-else-if="studioPushing" class="preview-label">{{ clientState === 'preparing' ? '准备中' : '摄像头关着' }}</text>
              </view>
              <view v-if="liveSession" class="session-meta">
                <view>
                  <text class="session-label">当前直播</text>
                  <text class="session-title">{{ liveSession.title }}</text>
                </view>
                <text class="session-viewers">在线 {{ viewerCount }}</text>
                <text class="session-id" @click="copyLiveId">{{ liveSession.stream_id }}</text>
              </view>
              <view v-if="liveSession && !studioPushing" class="resume-banner">推流未连接，观众暂时看不到画面。点「恢复直播」开始推流，连麦申请仍可在下方处理。</view>
              <view v-if="liveSession && studioPushing" class="broadcast-state" :class="cameraEnabled ? 'is-camera-on' : 'is-camera-off'">
                <text class="broadcast-main">{{ outgoingLabel }}</text>
                <text class="broadcast-mic" :class="{ on: microphoneEnabled }">{{ microphoneEnabled ? '麦克风开着' : '麦克风关着' }}</text>
                <text v-if="screenSharing" class="broadcast-screen">投屏中</text>
              </view>
              <view class="studio-actions">
                <button v-if="needsLiveRefresh" class="primary-button" :disabled="starting || loading" @click="checkLiveState">{{ loading ? '正在检查…' : '检查直播状态' }}</button>
                <button v-else-if="!liveSession" class="primary-button" :disabled="starting || stopping" @click="beginLive">{{ starting ? '正在开启…' : '开始直播' }}</button>
                <template v-else>
                  <button v-if="!studioPushing" class="primary-button" :disabled="starting" @click="resumeLive">{{ starting ? '正在恢复…' : '恢复直播' }}</button>
                  <template v-else>
                    <button class="media-toggle media-camera" :class="{ 'is-on': cameraEnabled }" :aria-pressed="cameraEnabled" :disabled="cameraBusy || screenBusy || programVideoOn" @click="toggleCamera">{{ cameraBusy ? '处理中…' : cameraEnabled ? '关闭摄像头' : '打开摄像头' }}</button>
                    <button class="media-toggle media-mic" :class="{ 'is-on': microphoneEnabled }" :aria-pressed="microphoneEnabled" :disabled="microphoneBusy" @click="toggleMicrophone">{{ microphoneBusy ? '处理中…' : microphoneEnabled ? '关闭麦克风' : '打开麦克风' }}</button>
                    <button class="secondary-button" :disabled="screenBusy || cameraBusy" @click="toggleScreenShare">{{ screenBusy ? '处理中…' : screenSharing ? '停止投屏' : '开始投屏' }}</button>
                    <button class="secondary-button" @click="shareSession">分享给好友/群</button>
                    <button class="secondary-button" @click="copyLiveId">复制直播 ID</button>
                  </template>
                  <button class="danger-button" :disabled="stopping || screenBusy" @click="endLive">{{ stopping ? '正在停止…' : '停止直播' }}</button>
                </template>
              </view>
              <text v-if="publisherNotice" class="studio-hint" role="status">{{ publisherNotice }}</text>
              <text v-if="liveSession" class="studio-hint">投屏选正在放视频的标签页，并勾上分享音频。不要选直播观看页。选整个屏幕时常常没有声音。</text>
              <div v-if="desktopMode || isDesktop" class="program-player">
                <div class="program-row">
                  <button type="button" @click="pickProgram">选择音乐或视频</button>
                  <span class="program-name">{{ programName || '还没选文件' }}</span>
                </div>
                <div v-if="programName" class="program-row">
                  <button type="button" :disabled="programBusy" @click="toggleProgram">{{ programBusy ? '处理中…' : programPlaying ? '暂停' : '播放' }}</button>
                  <button type="button" :disabled="programBusy || !programOnAir" @click="stopProgram()">停止</button>
                  <input class="program-range" type="range" min="0" :max="programDuration || 0" step="0.1" :value="programTime" aria-label="进度" :disabled="!programDuration" @input="seekProgram" />
                  <span class="program-clock">{{ programClockLabel }}</span>
                  <label class="program-volume">音量<input class="program-range" type="range" min="0" max="100" :value="programVolume" aria-label="节目音量" @input="setProgramVolume" /></label>
                </div>
                <text class="studio-hint">文件的画面和原声会送进这场直播，播放时这台电脑也会出声。开着麦克风时请戴耳机，避免音乐被麦克风再收进去。</text>
              </div>
            </view>
            <view v-if="liveSession" class="studio-panels">
              <view class="moderation-card">
                <view class="chat-heading"><text class="chat-title">连麦与上画面</text><text class="chat-count">{{ activeGuests.length }}/9</text></view>
                <text class="card-copy">连麦用来说话。要让观众看到自己，再申请上画面。控场同意后才能开摄像头或投屏。同一时间只有一个人。</text>
                <view v-if="!participants.length" class="moderation-empty">暂无连麦申请</view>
                <view v-for="person in participants" :key="person.user_id" class="moderation-row">
                  <view class="moderation-person">
                    <text class="moderation-name">{{ person.name }}</text>
                    <text class="moderation-status" :class="'st-' + person.status">{{ guestStatusText(person) }}</text>
                  </view>
                  <view class="moderation-actions">
                    <template v-if="person.status === 'pending'">
                      <button class="secondary-button" :disabled="reviewBusy || activeGuests.length >= 9" @click="review('approve', person)">同意</button>
                      <button class="danger-button" :disabled="reviewBusy" @click="review('reject', person)">拒绝</button>
                    </template>
                    <template v-else>
                      <template v-if="person.screen_status === 'pending'">
                        <button class="secondary-button" :disabled="reviewBusy || !!presenterId" @click="review('screen_approve', person)">同意上画面</button>
                        <button class="danger-button" :disabled="reviewBusy" @click="review('screen_reject', person)">拒绝</button>
                      </template>
                      <button class="danger-button" :disabled="reviewBusy" @click="review('remove', person)">移出</button>
                    </template>
                  </view>
                </view>
                <button v-if="presenterId && presenterId !== getIMUserID()" class="danger-button" :disabled="reviewBusy" @click="review('screen_stop')">请下画面</button>
              </view>
              <DesktopDiscussion v-if="desktopMode" class="desktop-host-discussion" title="直播讨论" :messages="chatMessages" :context-key="desktopOwner + ':' + liveSession?.stream_id" :active="desktopActive" :disabled="clientState !== 'live'" :loading="chatLoading" :send="sendDesktopDiscussion" />
              <view v-if="!desktopMode" class="host-chat-card">
                <view class="chat-heading"><view><text class="chat-title">直播互动</text><text class="chat-subtitle">主播可以直接回复观众</text></view><text class="chat-count">{{ chatMessages.length }}</text></view>
                <scroll-view scroll-y class="chat-list" :scroll-into-view="chatScrollTarget">
                  <view v-if="chatLoading && !chatMessages.length" class="chat-empty">正在加载聊天…</view>
                  <view v-else-if="!chatMessages.length" class="chat-empty">还没有消息</view>
                  <view v-for="item in chatMessages" :id="`live-host-chat-${item.id}`" :key="item.id" class="chat-row" :class="{ mine: item.self }">
                    <view class="chat-avatar">{{ item.userName.slice(0, 1) }}</view>
                    <view class="chat-bubble"><text class="chat-author">{{ item.self ? '我' : item.userName }}</text><text class="chat-text">{{ item.text }}</text><text class="chat-time">{{ item.time }}</text></view>
                  </view>
                  <view id="live-host-chat-bottom" style="height:1px"></view>
                </scroll-view>
                <view class="chat-composer"><input v-model="chatDraft" class="chat-input" maxlength="500" confirm-type="send" placeholder="回复直播间…" @confirm="sendChat" /><button class="chat-send" :disabled="chatSending || !chatDraft.trim()" @click="sendChat">{{ chatSending ? '发送中…' : '发送' }}</button></view>
              </view>
            </view>
          </view>
        </template>
      </view>
    </scroll-view>
  </view>
</template>

<script setup>
import { computed, nextTick, onMounted, onUnmounted, ref } from 'vue'
import NavBar from '@/components/NavBar/index.vue'
import * as originalLiveApi from '@/api/live.js'
import { createDesktopMediaBusiness } from '@/desktop/services/desktopMediaBusiness.js'
import { createDesktopMediaApi } from '@/desktop/services/desktopMediaApi.js'
import DesktopDiscussion from '@/desktop/components/DesktopDiscussion.vue'
import { createDesktopDiscussionSender } from '@/desktop/services/desktopDiscussion.js'
import { captureLiveScreen, screenShareProfile, stopCapture } from '@/utils/liveCapture.js'
import { programClock, programKind } from '@/utils/liveProgram.js'
import { shareLiveSession } from '@/utils/liveShare.js'
import { humanizeLiveError } from '@/utils/liveError.js'
import { isLivePublisherTerminal, livePublisherFailure, livePublisherDiagnostic, audienceOpenTimeMs, audienceOpenPlan } from '@/utils/livePublisherState.js'
import { createLivePublishBarrier } from '@/utils/livePublishBarrier.js'
import { getIMUserID, getAuthSessionID } from '@/utils/storage.js'
import { isLiveDesktop } from '@/utils/liveDevice.js'
import realtime from '@/services/system-realtime.js'
// #ifdef H5
import TRTC from 'trtc-sdk-v5'
import { CDNStreaming, PublishMode } from 'trtc-sdk-v5/plugins/cdn-streaming'
// #endif

const props = defineProps({ desktopActive: {type:Boolean,default:true}, desktopMode: { type: Boolean, default: false } })
const desktopEmit = defineEmits(['close', 'navigate', 'invite'])
const desktopOwner = `${getIMUserID()}|${getAuthSessionID()}`
const {get:desktopGet,post:desktopPost,dispose:disposeDesktopBusiness} = createDesktopMediaBusiness(()=>!pageDisposed && desktopOwner === `${getIMUserID()}|${getAuthSessionID()}`)
const { getLiveAccess, getLiveList, getLiveReservations, createLiveReservation, cancelLiveReservation, subscribeLiveReservation, unsubscribeLiveReservation, updateLiveReservationFarmPush, getLivePermissionApplications, applyLivePermission, startLive, markLiveReady, stopLive, heartbeatLiveHost, getLiveStatus, getLiveChat, sendLiveChat, getLiveInteraction, actLiveInteraction, getLiveVirtualViewers, setLiveVirtualViewers } = createDesktopMediaApi({legacy:originalLiveApi,desktop:()=>props.desktopMode,current:()=>!pageDisposed && desktopOwner === `${getIMUserID()}|${getAuthSessionID()}`,get:desktopGet,post:desktopPost})
const cameras = ref([]), microphones = ref([]), selectedCamera = ref(''), selectedMicrophone = ref(''), deviceBusy = ref(false)
const applicationRows=ref([]),applicationLoading=ref(false),applicationError=ref(''),applicationsLoaded=ref(false),applicationMore=ref(false)
let applicationPage=0
async function loadLiveApplications(reset=true) { if(applicationLoading.value || !isPublisherAttempt(publisherAttempt)) return; applicationLoading.value=true; applicationError.value=''; const attempt=publisherAttempt,next=reset?1:applicationPage+1; try { const response=await getLivePermissionApplications({page:next,page_size:20});if(!isPublisherAttempt(attempt))return;const data=response?.data??response,rows=Array.isArray(data)?data:data?.data??data?.items;if(!Array.isArray(rows))throw new Error();applicationRows.value=reset?rows:[...applicationRows.value,...rows];applicationPage=next;applicationMore.value=rows.length>=20&&(!Number(data?.last_page)||next<Number(data.last_page));applicationsLoaded.value=true } catch { if(isPublisherAttempt(attempt))applicationError.value='申请记录加载失败，请刷新重试' } finally { if(isPublisherAttempt(attempt))applicationLoading.value=false } }
const loading = ref(true); const submitting = ref(false); const starting = ref(false); const stopping = ref(false)
const canStart = ref(false); const application = ref(null); const description = ref(''); const title = ref(''); const pushToFarm = ref(false)
const reservationsReady = ref(false)
let reservationLoadEpoch = 0
let farmToggleLock = false
function farmPushOn(item) {
  if (!item || !Object.prototype.hasOwnProperty.call(item, 'push_farm')) return null
  const value = item.push_farm
  return value === 1 || value === true || value === '1'
}
const togglePushToFarm = async () => {
  if (starting.value || reservationBusy.value || farmToggleLock) return
  farmToggleLock = true
  const intended = !pushToFarm.value
  const previous = pushToFarm.value
  try {
    if (!reservationsReady.value) await loadReservations()
    if (!reservationsReady.value) {
      uni.showToast({ title: '预约名单还没加载出来，请稍后再试', icon: 'none' })
      return
    }
    const mine = myReservation.value
    if (!mine) {
      pushToFarm.value = intended
      return
    }
    pushToFarm.value = intended
    reservationBusy.value = true
    try {
      await updateLiveReservationFarmPush(mine.id, intended)
      await loadReservations()
      uni.showToast({ title: intended ? '已推送到农场' : '已取消农场推送', icon: 'none' })
    } catch (error) {
      pushToFarm.value = previous
      showError(error, '农场推送没有保存，请稍后重试')
    } finally {
      reservationBusy.value = false
    }
  } finally {
    farmToggleLock = false
  }
}
const liveList = ref([]); const liveListLoading = ref(false); const liveIdInput = ref('')
const reservations = ref([]); const reservationBusy = ref(false)
const reservationDate = ref(''); const reservationHour = ref(''); const reservationMinute = ref('')
const reservationHours = Array.from({ length: 24 }, (_, index) => String(index).padStart(2, '0'))
const reservationMinutes = ['00', '05', '10', '15', '20', '25', '30', '35', '40', '45', '50', '55']
const reservationDays = computed(() => {
  const start = new Date(Date.now() + 5 * 60 * 1000)
  const labels = ['周日', '周一', '周二', '周三', '周四', '周五', '周六']
  const days = []
  for (let index = 0; index < 31; index += 1) {
    const day = new Date(start.getFullYear(), start.getMonth(), start.getDate() + index)
    const value = reservationStamp(day).slice(0, 10)
    days.push({ value, label: `${day.getMonth() + 1}月${day.getDate()}日 ${labels[day.getDay()]}` })
  }
  return days
})
const remindedKeys = new Set()
const myReservation = computed(() => reservations.value.find((item) => item.mine) || null)
const liveSession = ref(null); const clientState = ref('idle'); const screenSharing = ref(false); const cameraEnabled = ref(false); const cameraBusy = ref(false); const microphoneEnabled = ref(false); const microphoneBusy = ref(false)
const isDesktop = ref(false); const chatMessages = ref([]); const chatDraft = ref(''); const chatLoading = ref(false); const chatSending = ref(false); const chatScrollTarget = ref(''); const viewerCount = ref(0)
const virtualViewers = ref(''); const virtualReady = ref(false); const virtualSaving = ref(false)
const canStartHere = computed(() => isDesktop.value && canStart.value)
const screenBusy = ref(false)
const needsLiveRefresh = ref(false); const publisherNotice = ref('')
let publisherAttempt = 0; let publisherStage = ''; let pageDisposed = false
let publisherCleanup = Promise.resolve()
let publicationBarrier = null
const participants = ref([]); const presenterId = ref(''); const reviewBusy = ref(false)
const activeGuests = computed(() => participants.value.filter((p) => ['approved', 'active'].includes(p.status)))
const guestPresenter = computed(() => participants.value.find((p) => p.user_id === presenterId.value && p.screen_status === 'active') || null)
const remoteMainVideo = ref([])
const remoteSubVideo = ref([])
const mainGuestCamera = computed(() => publishedGuestVideos()[0] || null)
const showHostStage = computed(() => !mainGuestCamera.value && !guestPresenter.value && (cameraEnabled.value || !screenSharing.value))
const studioPushing = computed(() => clientState.value === 'live' || clientState.value === 'preparing')
const studioCopy = computed(() => {
  if (!liveSession.value) return '不需要创建会议，电脑浏览器可直接开始。'
  if (clientState.value === 'preparing') return '准备中。观众要到预约时间才看得到。把直播号发给要上画面的人。'
  if (clientState.value === 'live') return '正在推流，观众可以看到画面。'
  if (audienceOpenMs(liveSession.value) > Date.now()) return '点「恢复直播」把画面接上。观众要到预约时间才看得到。'
  return '先恢复推流，观众才能看到画面。'
})
const outgoingLabel = computed(() => {
  if (clientState.value === 'preparing') return '准备中，观众还看不到。到点后他们会看到现在的画面。'
  const guest = mainGuestCamera.value
  if (guest) return `观众看的是 ${guest.name || '连麦'} 的摄像头`
  if (guestPresenter.value) return `观众看的是 ${guestPresenter.value.name || '连麦'} 的投屏`
  if (programVideoOn.value) return programPlaying.value ? '正在播放视频' : '视频已暂停'
  if (programOnAir.value) return programPlaying.value ? '正在播放音乐' : '音乐已暂停'
  if (cameraEnabled.value) return '摄像头开着，观众看得到你'
  if (screenSharing.value) return '观众看的是投屏'
  return '摄像头关着，观众看的是封面'
})
const previewGuests = computed(() => [])
const audioOnlyGuests = computed(() => {
  if (screenSharing.value || guestPresenter.value) return []
  const cameraId = mainGuestCamera.value ? String(mainGuestCamera.value.rtc_user_id) : ''
  return participants.value.filter((person) => person.status === 'active' && String(person.rtc_user_id) !== cameraId)
})
const audioOnlyLabel = computed(() => {
  const names = audioOnlyGuests.value.map((person) => person.name || '连麦')
  const head = names.slice(0, 3).join('、')
  return `${head}${names.length > 3 ? `等${names.length}人` : ''} 只有声音`
})
function guestTileId(userId) {
  return `live-guest-${String(userId).replace(/[^A-Za-z0-9_-]/g, '_')}`
}
let moderationTimer = null; let moderationSyncing = false; let moderationSignature = ''; let guestLayoutQueued = false; let screenCapture = null; let audienceOpenTimer = null
const guestPreviews = new Map()
let remoteVideoHandler = null
let remoteVideoGoneHandler = null
let guestLayoutTask = Promise.resolve()
let guestPreviewRetries = 0
let mixQueue = Promise.resolve()
let rtc = null
let publisherUserId = ''
let silentAudioContext = null
let silentAudioSource = null
let silentAudioTrack = null
let placeholderCanvas = null
let placeholderTimer = null
let placeholderTrack = null
const COVER_KEY = 'linkx-live-cover'
const DEFAULT_COVER_SRC = '/static/images/live-default-cover.jpg'
let coverPicker = null
const coverReady = ref(false)
let coverImage = null
let defaultCoverImage = null
let coverToken = 0
const programName = ref('')
const programPlaying = ref(false)
const programBusy = ref(false)
const programOnAir = ref(false)
const programVideoOn = ref(false)
const programTime = ref(0)
const programDuration = ref(0)
const programVolume = ref(80)
const programClockLabel = computed(() => programClock(programTime.value, programDuration.value))
let programPicker = null
let programMedia = null
let programUrl = ''
let programAudioContext = null
let programFileSource = null
let programFileGain = null
let programMixDest = null
let programMicSource = null
let programMicStream = null
let programFileHasVideo = false
let programPictureCanvas = null
let programPictureTimer = null
let programPictureTrack = null
const remoteAudioUsers = new Set()
let remoteAudioHandler = null
let screenShareStoppedHandler = null
let screenMixContext = null
let screenMixDest = null
let screenMixSource = null
let screenMixMicSource = null
let screenMixMicStream = null
let screenAudioMixed = false
let chatTimer = null
let chatSyncing = false
let chatLastId = 0
let hostHeartbeatTimer = null
let viewerPollTimer = null
let liveRealtimeUnsubscribe = null
let liveRealtimeResyncUnsubscribe = null
let liveRealtimeReadyUnsubscribe = null
let liveRealtimeSubscribed = false
let liveSubscriptionTask = Promise.resolve()
const FALLBACK_POLL_MS = 15000
const HOST_HEARTBEAT_MS = 45000
const VIEWER_POLL_MS = 10000
function livePageHidden() {
  return typeof document !== 'undefined' && document.hidden
}

function applicationStatus(status) { return ({ pending: '待审核', approved: '已通过', rejected: '已拒绝', revoked: '已收回' })[status] || status }
function guestStatusText(person) {
  const status = ({ pending: '申请连麦', approved: '已同意，等待开麦', active: '连麦中' })[person?.status] || person?.status || ''
  const screen = ({ pending: ' · 申请上画面', approved: ' · 已同意上画面', active: ' · 正在投屏' })[person?.screen_status] || ''
  return status + screen
}
function showError(error, fallback) { uni.showToast({ title: humanizeLiveError(error, fallback), icon: 'none' }) }
function isPublisherAttempt(attempt, streamId = '') {
  return !pageDisposed && (!props.desktopMode || desktopOwner === `${getIMUserID()}|${getAuthSessionID()}`) && attempt === publisherAttempt && (!streamId || liveSession.value?.stream_id === streamId)
}
function requirePublisherAttempt(attempt, streamId, publisher = rtc) {
  if (isPublisherAttempt(attempt, streamId) && rtc === publisher) return
  const error = new Error('直播操作已取消'); error.liveStartCancelled = true; throw error
}
async function loadAccess() {
  const attempt = publisherAttempt
  loading.value = true
  try {
    const response = await getLiveAccess(); const data = response?.data || response || {}
    if (!isPublisherAttempt(attempt)) return false
    canStart.value = Boolean(data.can_start); application.value = data.application || null
    liveSession.value = data.active || null
    if (canStart.value) await loadVirtualViewers()
    if (liveSession.value) {
      void subscribeLiveRealtime(liveSession.value.stream_id)
      startChatPolling()
      startHostHeartbeat()
      startModeration()
    } else {
      stopLiveRealtime()
      stopChatPolling()
      stopHostHeartbeat()
      stopModeration()
    }
    return true
  } catch (error) { if (isPublisherAttempt(attempt)) showError(error, '直播权限加载失败'); return false } finally { if (isPublisherAttempt(attempt)) loading.value = false }
}
async function checkLiveState() {
  if (starting.value || loading.value || pageDisposed) return
  if (await loadAccess()) {
    needsLiveRefresh.value = false
    publisherNotice.value = liveSession.value ? '直播尚未结束，确认后可恢复推流或停止直播。' : '当前没有进行中的直播，可以重新开播。'
    await loadLiveList()
  }
}
function applyReservations(payload) {
  const data = payload?.data ?? payload ?? {}
  const upcoming = Array.isArray(data) ? data : (data.upcoming || [])
  reservations.value = Array.isArray(upcoming) ? upcoming : []
  const started = Array.isArray(data.started) ? data.started : []
  for (const item of [...reservations.value, ...started]) {
    const soon = item.soon || item.status === 'live'
    if (!soon || (!item.reserved && item.status !== 'live')) continue
    const key = `${item.status}:${item.id}`
    if (remindedKeys.has(key)) continue
    remindedKeys.add(key)
    uni.showToast({ title: item.status === 'live' ? `${item.title || '直播'} 已开播` : `${item.title || '直播'} 即将开播`, icon: 'none' })
  }
}
async function loadReservations() {
  const epoch = ++reservationLoadEpoch
  try {
    const payload = await getLiveReservations()
    // A slower refresh must not paint an older list over a save that already finished.
    if (epoch !== reservationLoadEpoch) return
    applyReservations(payload)
    reservationsReady.value = true
    const flagged = farmPushOn(myReservation.value)
    if (flagged != null && !reservationBusy.value && !farmToggleLock) pushToFarm.value = flagged
  } catch {
    if (epoch !== reservationLoadEpoch) return
  }
}
function reservationStamp(date) {
  const pad = (value) => String(value).padStart(2, '0')
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}T${pad(date.getHours())}:${pad(date.getMinutes())}`
}
async function createReservation() {
  if (!canStartHere.value || reservationBusy.value) return
  const raw = reservationDate.value && reservationHour.value && reservationMinute.value ? `${reservationDate.value}T${reservationHour.value}:${reservationMinute.value}` : ''
  if (!raw) return uni.showToast({ title: '请选择开播时间', icon: 'none' })
  const chosen = new Date(raw).getTime() - Date.now()
  if (!(chosen >= 5 * 60 * 1000 && chosen <= 30 * 24 * 60 * 60 * 1000)) return uni.showToast({ title: '开播时间要在 5 分钟以后、30 天以内', icon: 'none' })
  const starts = raw.replace('T', ' ') + ':00'
  reservationBusy.value = true
  try {
    await createLiveReservation(title.value.trim() || 'LINKX 直播', starts, pushToFarm.value)
    reservationDate.value = ''
    reservationHour.value = ''
    reservationMinute.value = ''
    uni.showToast({ title: '已预约，到点后请点开始直播', icon: 'none' })
    await loadReservations()
  } catch (error) { showError(error, '预约失败，请稍后重试') }
  finally { reservationBusy.value = false }
}
async function cancelReservation() {
  if (!myReservation.value || reservationBusy.value) return
  reservationBusy.value = true
  try { await cancelLiveReservation(myReservation.value.id); uni.showToast({ title: '已取消预约', icon: 'none' }); await loadReservations() }
  catch (error) { showError(error, '取消失败，请稍后重试') }
  finally { reservationBusy.value = false }
}
async function toggleReservation(item) {
  if (!item || item.mine || reservationBusy.value) return
  reservationBusy.value = true
  try {
    if (item.reserved) await unsubscribeLiveReservation(item.id)
    else await subscribeLiveReservation(item.id)
    await loadReservations()
  } catch (error) { showError(error, '预约失败，请稍后重试') }
  finally { reservationBusy.value = false }
}
async function loadLiveList() {
  liveListLoading.value = true
  try { const response = await getLiveList(); const data = response?.data || response || []; liveList.value = Array.isArray(data) ? data : (data.list || []) }
  catch { liveList.value = [] }
  finally { liveListLoading.value = false }
  void loadReservations()
}
function openLive(streamId) {
  const id = String(streamId || '').trim()
  if (id) { const target = { url: `/pages/live/watch?stream_id=${encodeURIComponent(id)}` }; if(props.desktopMode) desktopEmit('navigate', target); else uni.navigateTo(target) }
}
function joinById() {
  const id = String(liveIdInput.value || '').trim()
  if (!/^live_[a-z0-9]+$/i.test(id)) return uni.showToast({ title: '请输入正确的直播 ID', icon: 'none' })
  openLive(id)
}
function chatTime(value) {
  const date = value ? new Date(String(value).replace(' ', 'T')) : new Date()
  return Number.isNaN(date.getTime()) ? '' : date.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })
}
function appendChatMessage(message) {
  const id = Number(message?.id || 0)
  if (!id || chatMessages.value.some((item) => item.id === id)) return
  const userId = String(message?.user_id || '')
  chatMessages.value.push({ id, userName: String(message?.user_name || userId || '用户'), text: String(message?.content || ''), time: chatTime(message?.created_at), self: userId !== '' && userId === String(getIMUserID() || '') })
  if (props.desktopMode && chatMessages.value.length > 500) chatMessages.value.splice(0, chatMessages.value.length - 500)
  chatLastId = Math.max(chatLastId, id)
}
async function syncChat(reset = false) {
  if (!liveSession.value?.stream_id || chatSyncing) return
  chatSyncing = true
  const streamId = liveSession.value.stream_id
  if (reset) { chatMessages.value = []; chatLastId = 0; chatLoading.value = true }
  try {
    const response = await getLiveChat(streamId, chatLastId)
    if (liveSession.value?.stream_id !== streamId) return
    const data = response?.data || response || {}
    const messages = Array.isArray(data) ? data : (Array.isArray(data.messages) ? data.messages : [])
    messages.forEach(appendChatMessage)
    if (messages.length) { chatScrollTarget.value = ''; await nextTick(); chatScrollTarget.value = 'live-host-chat-bottom' }
  } catch {} finally { chatLoading.value = false; chatSyncing = false }
}
function startChatPolling() {
  stopChatPolling()
  void syncChat(true)
  chatTimer = setInterval(() => {
    if (!livePageHidden() && (!realtime.isConnected() || !liveRealtimeSubscribed)) void syncChat()
  }, FALLBACK_POLL_MS)
}
function stopChatPolling() {
  if (chatTimer) clearInterval(chatTimer)
  chatTimer = null; chatMessages.value = []; chatDraft.value = ''; chatLastId = 0
}
async function syncModeration() {
  if (!liveSession.value || moderationSyncing) return
  const streamId = liveSession.value.stream_id; const attempt = publisherAttempt
  moderationSyncing = true
  try {
    const response = await getLiveInteraction(streamId)
    if (!isPublisherAttempt(attempt, streamId)) return
    const state = response?.data || response || {}
    if (isLivePublisherTerminal(state.status)) { liveSession.value = null; stopLiveRealtime(); stopChatPolling(); await destroyPublisher(); return }
    if (!['live', 'starting'].includes(state.status)) return
    participants.value = state.participants || []; presenterId.value = state.screen_presenter_id || ''
    if (!rtc || !['live', 'preparing'].includes(clientState.value)) return
    const publisher = rtc
    const current = () => isPublisherAttempt(attempt, streamId) && rtc === publisher
    const allowed = participants.value.filter((p) => p.status === 'active').map((p) => p.rtc_user_id)
    for (const id of remoteAudioUsers) { await publisher.muteRemoteAudio(id, !allowed.includes(id)); if (!current()) return }
    for (const id of allowed) { await publisher.muteRemoteAudio(id, false); if (!current()) return }
    await applyGuestMedia(publisher, current)
  } catch (error) {
    // Preserve the last approved whitelist on network failure, never add raw SDK users.
  } finally {
    moderationSyncing = false
    if (guestLayoutQueued) { guestLayoutQueued = false; queueGuestLayout() }
  }
}
function stopModeration() {
  if (moderationTimer) clearInterval(moderationTimer)
  moderationTimer = null
}
function startModeration() {
  stopModeration()
  moderationSignature = ''; void syncModeration()
  // A connected socket can still drop live.interaction.changed. Keep asking
  // while the host page is open so a phone request is not stuck for 15 seconds.
  moderationTimer = setInterval(() => {
    if (!livePageHidden()) void syncModeration()
  }, 3000)
}
async function handleLiveRealtimeEvent(event) {
  const streamId = String(liveSession.value?.stream_id || '')
  if (!streamId || event?.channel !== `live:${streamId}`) return
  const type = String(event?.type || '')
  const payload = event?.payload || {}
  if (type === 'live.chat.message' && payload.message) {
    appendChatMessage(payload.message)
    chatScrollTarget.value = ''; await nextTick(); chatScrollTarget.value = 'live-host-chat-bottom'
    return
  }
  if (type === 'live.interaction.changed') { void syncModeration(); return }
  if (['live.stopped', 'live.host.expired', 'live.permission_revoked'].includes(type)) {
    liveSession.value = null
    stopLiveRealtime()
    stopChatPolling(); stopModeration()
    await destroyPublisher()
    await loadLiveList()
  }
}
async function subscribeLiveRealtime(streamId) {
  const normalized = String(streamId || '').trim()
  if (!normalized) return
  const attempt = publisherAttempt
  const previousSubscription = liveSubscriptionTask
  let finishSubscription
  liveSubscriptionTask = new Promise(resolve => { finishSubscription = resolve })
  try {
    // The shared realtime client unsubscribes by channel, not by subscriber.
    // Finish an old subscription before a new attempt reuses the same channel.
    await previousSubscription
    if (!isPublisherAttempt(attempt, normalized)) return
    stopLiveRealtime()
    liveRealtimeResyncUnsubscribe = realtime.on('resync_required', (event) => {
      if (!isPublisherAttempt(attempt, normalized) || event?.channel !== `live:${normalized}`) return
      void syncChat()
      void syncModeration()
    })
    liveRealtimeReadyUnsubscribe = realtime.on('ready', () => {
      if (!isPublisherAttempt(attempt, normalized)) return
      void syncChat()
      void syncModeration()
    })
    const unsubscribe = await realtime.subscribe(`live:${normalized}`, (event) => {
      if (isPublisherAttempt(attempt, normalized)) return handleLiveRealtimeEvent(event)
    })
    if (!isPublisherAttempt(attempt, normalized)) { unsubscribe?.(); return }
    liveRealtimeUnsubscribe = unsubscribe
    liveRealtimeSubscribed = true
  } catch {
    if (!isPublisherAttempt(attempt, normalized)) return
    liveRealtimeResyncUnsubscribe?.()
    liveRealtimeResyncUnsubscribe = null
    liveRealtimeReadyUnsubscribe?.()
    liveRealtimeReadyUnsubscribe = null
    liveRealtimeSubscribed = false
  } finally { finishSubscription() }
}
function stopLiveRealtime() {
  try { liveRealtimeUnsubscribe?.() } catch {}
  try { liveRealtimeResyncUnsubscribe?.() } catch {}
  try { liveRealtimeReadyUnsubscribe?.() } catch {}
  liveRealtimeUnsubscribe = null; liveRealtimeSubscribed = false
  liveRealtimeResyncUnsubscribe = null
  liveRealtimeReadyUnsubscribe = null
}
async function loadVirtualViewers() {
  if (!canStart.value || typeof getLiveVirtualViewers !== 'function') return
  const attempt = publisherAttempt
  try {
    const response = await getLiveVirtualViewers()
    if (!isPublisherAttempt(attempt)) return
    const data = response?.data ?? response ?? {}
    const count = Number(data.virtual_viewers)
    if (!Number.isInteger(count) || count < 0) return
    virtualViewers.value = String(count)
    virtualReady.value = true
  } catch (error) {
    if (isPublisherAttempt(attempt)) showError(error, '虚拟人数加载失败')
  }
}
async function saveVirtualViewers() {
  const text = String(virtualViewers.value ?? '').trim()
  if (!/^(?:0|[1-9]\d{0,5}|1000000)$/.test(text)) {
    showError(new Error('虚拟人数要填 0 到 1000000 的整数'), '虚拟人数要填 0 到 1000000 的整数')
    return
  }
  const attempt = publisherAttempt
  virtualSaving.value = true
  try {
    const response = await setLiveVirtualViewers(text)
    if (!isPublisherAttempt(attempt)) return
    const data = response?.data ?? response ?? {}
    const count = Number(data.virtual_viewers)
    virtualViewers.value = Number.isInteger(count) && count >= 0 ? String(count) : text
    if (liveSession.value?.stream_id) void syncViewerCount()
    uni.showToast({ title: '已保存', icon: 'none' })
  } catch (error) {
    if (isPublisherAttempt(attempt)) showError(error, '虚拟人数保存失败')
  } finally {
    if (isPublisherAttempt(attempt)) virtualSaving.value = false
  }
}
async function syncViewerCount() {
  const streamId = liveSession.value?.stream_id
  if (!streamId || livePageHidden()) return
  const attempt = publisherAttempt
  try {
    const response = await getLiveStatus(streamId)
    if (!isPublisherAttempt(attempt, streamId)) return
    const count = Number((response?.data || response || {}).viewer_count)
    if (Number.isFinite(count) && count >= 0) viewerCount.value = count
  } catch {}
}
function startViewerPoll() {
  stopViewerPoll()
  void syncViewerCount()
  viewerPollTimer = setInterval(() => { void syncViewerCount() }, VIEWER_POLL_MS)
}
function stopViewerPoll() {
  if (viewerPollTimer) clearInterval(viewerPollTimer)
  viewerPollTimer = null
  viewerCount.value = 0
}
function startHostHeartbeat() {
  stopHostHeartbeat()
  startViewerPoll()
  const beat = () => {
    if (!liveSession.value?.stream_id) return
    const streamId = liveSession.value.stream_id; const attempt = publisherAttempt
    void heartbeatLiveHost(streamId).catch((error) => {
      if (!isPublisherAttempt(attempt, streamId)) return
      if (/不存在|已结束|not_found/i.test(String(error?.message || error?.errMsg || ''))) {
        void destroyPublisher()
        liveSession.value = null
        stopLiveRealtime()
        stopChatPolling()
      }
    })
  }
  beat()
  hostHeartbeatTimer = setInterval(beat, HOST_HEARTBEAT_MS)
}
function stopHostHeartbeat() {
  if (hostHeartbeatTimer) clearInterval(hostHeartbeatTimer)
  hostHeartbeatTimer = null
  stopViewerPoll()
}
async function review(action, person) {
  if (reviewBusy.value || !liveSession.value) return
  if (action === 'remove') {
    const result = await uni.showModal({ title: '移出连麦', content: `确定移出 ${person.name}？其麦克风和投屏将停止。` })
    if (!result.confirm) return
  }
  reviewBusy.value = true
  try { await actLiveInteraction(liveSession.value.stream_id, action, person?.user_id); await syncModeration() }
  catch (error) { showError(error, '处理失败，请稍后重试') }
  finally { reviewBusy.value = false }
}
async function sendChat() {
  const content = String(chatDraft.value || '').trim()
  if (!content || chatSending.value || !liveSession.value?.stream_id) return
  chatSending.value = true; chatDraft.value = ''
  try {
    const response = await sendLiveChat(liveSession.value.stream_id, content)
    appendChatMessage(response?.data || response || {})
    chatScrollTarget.value = ''; await nextTick(); chatScrollTarget.value = 'live-host-chat-bottom'
  } catch (error) { chatDraft.value = content; showError(error, '消息发送失败，请稍后重试') }
  finally { chatSending.value = false }
}
async function sendDesktopDiscussion(content) {
  const key = liveSession.value?.stream_id, owner = getIMUserID()
  const current = () => Boolean(key) && key === liveSession.value?.stream_id && !pageDisposed && clientState.value === 'live' && desktopOwner === `${getIMUserID()}|${getAuthSessionID()}`
  return createDesktopDiscussionSender({ request:text=>sendLiveChat(key,text), current, owner, append:appendChatMessage })(content)
}
async function submitApplication() {
  if (!String(description.value).trim()) return uni.showToast({ title: '请填写直播使用说明', icon: 'none' })
  submitting.value = true
  try { await applyLivePermission(description.value.trim()); description.value = ''; uni.showToast({ title: '申请已提交', icon: 'success' }); await loadAccess() }
  catch (error) { showError(error, '提交申请失败') } finally { submitting.value = false }
}
function publishedGuestVideos() {
  const holderId = String(presenterId.value || '')
  if (!holderId) return []
  const holder = participants.value.find((person) => person.user_id === holderId && person.status === 'active' && ['approved', 'active'].includes(person.screen_status))
  if (!holder || !remoteMainVideo.value.map(String).includes(String(holder.rtc_user_id))) return []
  return [holder]
}
function publisherRtcUserId() {
  return String(liveSession.value?.tencent_credentials?.userID || publisherUserId || '')
}
function audienceAudioUserIds(hostId) {
  const host = String(hostId || publisherRtcUserId())
  const guests = participants.value
    .filter((person) => person.status === 'active' && person.rtc_user_id)
    .map((person) => String(person.rtc_user_id))
  return [...new Set([host, ...guests].filter(Boolean))].sort()
}
function presenterSubReady() {
  const id = String(guestPresenter.value?.rtc_user_id || '')
  return id !== '' && remoteSubVideo.value.map(String).includes(id)
}
function guestLayoutSignature() {
  // A mic join has to republish the mix. The CDN task treats a video box as
  // picture-only until that user is also listed for audio. A guest screen
  // announced before its track exists must be mixed again when that track arrives.
  return JSON.stringify([publishedGuestVideos().map((person) => person.rtc_user_id), guestPresenter.value?.rtc_user_id || '', presenterSubReady(), screenSharing.value, cameraEnabled.value, programVideoOn.value, audienceAudioUserIds()])
}
function noteRemoteMainVideo(userId, streamType, available) {
  const sub = streamType === TRTC.TYPE.STREAM_TYPE_SUB || streamType === 'sub'
  const main = streamType === TRTC.TYPE.STREAM_TYPE_MAIN || streamType === 'main'
  if (!sub && !main) return
  const id = String(userId || '')
  if (!id || id === String(publisherUserId)) return
  const list = sub ? remoteSubVideo : remoteMainVideo
  const has = list.value.includes(id)
  if (available === has) return
  list.value = available ? [...list.value, id] : list.value.filter((item) => item !== id)
  queueGuestLayout()
  if (!(sub && available && id === String(guestPresenter.value?.rtc_user_id || ''))) return
  const sessionId = liveSession.value?.stream_id
  const timer = setTimeout(() => {
    if (liveSession.value?.stream_id !== sessionId) return
    if (String(guestPresenter.value?.rtc_user_id || '') !== id) return
    if (!remoteSubVideo.value.includes(id)) return
    void updateCdnMix()
  }, 1200)
  if (typeof timer?.unref === 'function') timer.unref()
}
function queueGuestLayout() {
  if (!rtc || !studioPushing.value || !liveSession.value) return
  if (moderationSyncing) { guestLayoutQueued = true; return }
  const publisher = rtc
  const attempt = publisherAttempt
  const streamId = liveSession.value.stream_id
  const run = guestLayoutTask.catch(() => {}).then(async () => {
    if (!isPublisherAttempt(attempt, streamId) || rtc !== publisher || !studioPushing.value) return
    if (moderationSyncing) { guestLayoutQueued = true; return }
    await applyGuestMedia(publisher, () => isPublisherAttempt(attempt, streamId) && rtc === publisher)
  })
  guestLayoutTask = run
  return run
}
async function applyGuestMedia(publisher, current) {
  const signature = guestLayoutSignature()
  if (signature !== moderationSignature) {
    await updateCdnMix()
    if (!current()) return
    moderationSignature = signature
  }
  await syncGuestPreviews(publisher, current)
}
async function syncGuestPreviews(publisher, current) {
  const wanted = []
  const guestCamera = publishedGuestVideos()[0]
  if (guestCamera) {
    wanted.push({ userId: String(guestCamera.rtc_user_id), streamType: TRTC.TYPE.STREAM_TYPE_MAIN, viewId: 'live-guest-camera' })
  } else if (!screenSharing.value && guestPresenter.value?.rtc_user_id) {
    wanted.push({ userId: String(guestPresenter.value.rtc_user_id), streamType: TRTC.TYPE.STREAM_TYPE_SUB, viewId: 'live-guest-screen' })
  }
  const wantedKey = new Set(wanted.map((item) => `${item.userId}:${item.streamType}`))
  for (const [key, item] of [...guestPreviews]) {
    if (wantedKey.has(key)) continue
    try { await publisher.stopRemoteVideo({ userId: item.userId, streamType: item.streamType }) } catch {}
    guestPreviews.delete(key)
    if (!current()) return
  }
  await nextTick()
  if (!current()) return
  let needsRetry = false
  for (const item of wanted) {
    const key = `${item.userId}:${item.streamType}`
    if (guestPreviews.has(key)) continue
    const view = document.getElementById(item.viewId)
    if (!view) { needsRetry = true; continue }
    try {
      await publisher.startRemoteVideo({ userId: item.userId, streamType: item.streamType, view, option: { fillMode: 'contain' } })
    } catch { needsRetry = true; continue }
    if (!current()) return
    guestPreviews.set(key, item)
  }
  if (needsRetry && guestPreviewRetries < 3) {
    guestPreviewRetries += 1
    setTimeout(() => queueGuestLayout(), 200)
  } else if (!needsRetry) guestPreviewRetries = 0
}
function mixOptions(session) {
  // The ready endpoint returns the public stream snapshot and intentionally
  // omits credentials. Keep the publisher identity from the original join
  // response so screen-share/mix updates can still target the same user.
  const userId = String(session?.tencent_credentials?.userID || publisherUserId || '')
  if (!userId) throw new Error('直播发布凭证已失效，请重新连接')
  // This CDN task marks every video box as picture-only. Listing a user here
  // is what puts that microphone, or a file playing through it, into the
  // audience stream. People who have not opened the mic stay off the list.
  const audioMixUserList = audienceAudioUserIds(userId).map((id) => ({ userId: id }))
  const guestCamera = publishedGuestVideos()[0] || null
  const guestScreen = !guestCamera && guestPresenter.value
  const hostCamera = !guestScreen && cameraEnabled.value && !programVideoOn.value
  const sharing = Boolean(guestScreen) || (!guestCamera && !hostCamera && screenSharing.value)
  const output = sharing
    ? { width: 1920, height: 1080, bitrate: 5000 }
    : programVideoOn.value || (placeholderTrack && !cameraEnabled.value)
    ? { width: 1920, height: 1080, bitrate: 4500 }
    : { width: 1280, height: 720, bitrate: 3000 }
  const full = (id, streamType, zOrder) => ({ fixedVideoUser: { userId: id }, fixedVideoStreamType: streamType, fillMode: 1, width: output.width, height: output.height, locationX: 0, locationY: 0, zOrder })
  const videoLayoutList = guestCamera
    ? [full(guestCamera.rtc_user_id, 'main', 1)]
    : hostCamera
    ? [full(userId, 'main', 1)]
    : guestPresenter.value
    ? [
        full(userId, 'main', 1),
        full(guestPresenter.value.rtc_user_id, 'sub', 2),
      ]
    : screenSharing.value
    ? [full(userId, 'sub', 1)]
    : ((cameraEnabled.value || placeholderTrack || programVideoOn.value) ? [full(userId, 'main', 1)] : [])
  const mix = { audioMixUserList, videoLayoutList }
  return { target: { publishMode: PublishMode.PublishMixStreamToCDN, streamId: String(session.stream_id) }, encoding: { videoWidth: output.width, videoHeight: output.height, videoBitrate: output.bitrate, videoFramerate: 30, videoGOP: 1, audioSampleRate: 48000, audioBitrate: 64, audioChannels: 1 }, mix }
}
async function updateCdnMix() {
  if (!rtc || !liveSession.value || clientState.value === 'idle') return
  const publisher = rtc
  const update = mixQueue.catch(() => {}).then(async () => {
    if (rtc !== publisher || !liveSession.value || clientState.value === 'idle') return
    await publisher.updatePlugin('CDNStreaming', mixOptions(liveSession.value))
  })
  mixQueue = update
  await update
}
function isAudioCaptureError(error) {
  const message = String(error?.message || error?.errMsg || error?.name || error || '')
  return /notallowederror|permission\s*(denied|not granted)|getusermedia|media\s*devices?|microphone|麦克风|音频设备/i.test(message)
}
function isCameraCaptureError(error) {
  const message = String(error?.message || error?.errMsg || error?.name || error || '')
  return /notallowederror|notfounderror|notreadableerror|overconstrained|permission\s*(denied|not granted)|getusermedia|media\s*devices?|camera|webcam|摄像头|视频设备/i.test(message)
}
function activeCoverImage() {
  if (coverImage && coverImage.complete && coverImage.naturalWidth) return coverImage
  if (defaultCoverImage && defaultCoverImage.complete && defaultCoverImage.naturalWidth) return defaultCoverImage
  return null
}
function paintPlaceholder(ctx, canvas) {
  ctx.fillStyle = '#0b1220'
  ctx.fillRect(0, 0, canvas.width, canvas.height)
  const image = activeCoverImage()
  if (image) {
    ctx.imageSmoothingEnabled = true
    ctx.imageSmoothingQuality = 'high'
    const scale = Math.max(canvas.width / image.naturalWidth, canvas.height / image.naturalHeight)
    const width = image.naturalWidth * scale
    const height = image.naturalHeight * scale
    ctx.drawImage(image, (canvas.width - width) / 2, (canvas.height - height) / 2, width, height)
    return
  }
  ctx.fillStyle = '#2563eb'
  ctx.fillRect(0, canvas.height - 8, canvas.width, 8)
  ctx.fillStyle = '#60a5fa'
  ctx.font = '700 72px "Chakra Petch", sans-serif'
  ctx.textAlign = 'center'
  ctx.textBaseline = 'middle'
  ctx.fillText('LINKX LIVE', canvas.width / 2, canvas.height / 2 - 24)
  ctx.fillStyle = '#94a3b8'
  ctx.font = '400 28px "Noto Sans SC", sans-serif'
  ctx.fillText('主播画面准备中', canvas.width / 2, canvas.height / 2 + 48)
}
function redrawPlaceholder() {
  if (!placeholderCanvas) return
  const ctx = placeholderCanvas.getContext('2d')
  if (ctx) paintPlaceholder(ctx, placeholderCanvas)
}
function rememberCover(dataUrl) {
  const token = ++coverToken
  coverImage = null
  coverReady.value = false
  if (!dataUrl) {
    redrawPlaceholder()
    return
  }
  const image = new Image()
  image.onload = () => {
    if (token !== coverToken) return
    coverImage = image
    coverReady.value = true
    redrawPlaceholder()
  }
  image.onerror = () => {
    if (token !== coverToken) return
    coverReady.value = false
    try { localStorage.removeItem(COVER_KEY) } catch {}
    redrawPlaceholder()
  }
  image.src = dataUrl
}
function loadDefaultCover() {
  if (typeof Image === 'undefined') return
  const image = new Image()
  image.onload = () => {
    defaultCoverImage = image
    redrawPlaceholder()
  }
  image.src = DEFAULT_COVER_SRC
}
function loadStoredCover() {
  try {
    const saved = localStorage.getItem(COVER_KEY) || ''
    if (saved) rememberCover(saved)
  } catch {}
}
function pickCover() {
  if (typeof document === 'undefined') return
  if (!coverPicker) {
    coverPicker = document.createElement('input')
    coverPicker.type = 'file'
    coverPicker.accept = 'image/png,image/jpeg,image/webp'
    coverPicker.style.cssText = 'position:fixed;left:-9999px;width:1px;height:1px'
    coverPicker.addEventListener('change', () => onCoverFile({ target: coverPicker }))
    document.body.appendChild(coverPicker)
  }
  coverPicker.value = ''
  coverPicker.click()
}
function fitCoverFile(file) {
  return new Promise((resolve, reject) => {
    const url = URL.createObjectURL(file)
    const image = new Image()
    image.onload = () => {
      const canvas = document.createElement('canvas')
      canvas.width = 1920
      canvas.height = 1080
      const ctx = canvas.getContext('2d')
      if (!ctx) {
        URL.revokeObjectURL(url)
        reject(new Error('canvas'))
        return
      }
      ctx.fillStyle = '#0b1220'
      ctx.fillRect(0, 0, canvas.width, canvas.height)
      ctx.imageSmoothingEnabled = true
      ctx.imageSmoothingQuality = 'high'
      const scale = Math.max(canvas.width / image.naturalWidth, canvas.height / image.naturalHeight)
      const width = image.naturalWidth * scale
      const height = image.naturalHeight * scale
      ctx.drawImage(image, (canvas.width - width) / 2, (canvas.height - height) / 2, width, height)
      URL.revokeObjectURL(url)
      let quality = 0.92
      let encoded = canvas.toDataURL('image/jpeg', quality)
      while (encoded.length > 4500000 && quality > 0.72) {
        quality = Math.round((quality - 0.08) * 100) / 100
        encoded = canvas.toDataURL('image/jpeg', quality)
      }
      resolve(encoded)
    }
    image.onerror = () => {
      URL.revokeObjectURL(url)
      reject(new Error('image'))
    }
    image.src = url
  })
}
async function onCoverFile(event) {
  const input = event.target
  const file = input?.files?.[0]
  if (input) input.value = ''
  if (!file) return
  if (!/^image\/(png|jpeg|webp)$/.test(file.type) || file.size > 8 * 1024 * 1024) {
    uni.showToast({ title: '请选 8MB 以内的 JPG、PNG 或 WebP', icon: 'none' })
    return
  }
  try {
    const dataUrl = await fitCoverFile(file)
    localStorage.setItem(COVER_KEY, dataUrl)
    rememberCover(dataUrl)
    uni.showToast({ title: '封面已换上', icon: 'none' })
  } catch {
    uni.showToast({ title: '封面没有保存下来', icon: 'none' })
  }
}
function clearCover() {
  try { localStorage.removeItem(COVER_KEY) } catch {}
  rememberCover('')
  uni.showToast({ title: '已恢复默认封面', icon: 'none' })
}
function stopPlaceholderVideo() {
  if (placeholderTimer) clearInterval(placeholderTimer)
  placeholderTimer = null
  try { placeholderTrack?.stop?.() } catch {}
  placeholderTrack = null
  placeholderCanvas = null
}
function createPlaceholderVideoTrack() {
  if (typeof document === 'undefined') return null
  stopPlaceholderVideo()
  const canvas = document.createElement('canvas')
  canvas.width = 1920
  canvas.height = 1080
  const ctx = canvas.getContext('2d')
  if (!ctx) return null
  const draw = () => paintPlaceholder(ctx, canvas)
  draw()
  placeholderCanvas = canvas
  placeholderTimer = setInterval(draw, 1000)
  const stream = canvas.captureStream(15)
  placeholderTrack = stream.getVideoTracks()[0] || null
  if (placeholderTrack && 'contentHint' in placeholderTrack) placeholderTrack.contentHint = 'detail'
  return placeholderTrack
}
async function publishPlaceholderVideo(publisher = rtc, guard = () => {}) {
  guard()
  stopPlaceholderVideo()
  const track = createPlaceholderVideoTrack()
  if (!track) return false
  const view = document.getElementById('live-local-video')
  try { await publisher.stopLocalVideo() } catch {}
  guard()
  await publisher.startLocalVideo({ view, publish: true, option: { videoTrack: track, fillMode: 'contain', mirror: false } })
  guard()
  cameraEnabled.value = false
  return true
}
// Going live publishes the cover. The camera stays closed until the host opens it.
async function startPublisherVideo(publisher = rtc, guard = () => {}) {
  const covered = await publishPlaceholderVideo(publisher, guard).catch(() => false)
  guard()
  cameraEnabled.value = false
  if (!covered) throw new Error('未开启摄像头')
}
function publisherMicrophoneOption() {
  // Auto gain lifts room hiss into a steady noise on a quiet broadcast.
  return {
    profile: 'high',
    echoCancellation: true,
    noiseSuppression: true,
    autoGainControl: false,
    ...(props.desktopMode && selectedMicrophone.value ? { microphoneId: selectedMicrophone.value } : {}),
  }
}
function createSilentAudioTrack() {
  if (silentAudioTrack?.readyState === 'live') return silentAudioTrack
  if (typeof window === 'undefined') return null
  const AudioContextClass = window.AudioContext || window.webkitAudioContext
  if (!AudioContextClass || !window.MediaStreamAudioDestinationNode) return null
  silentAudioContext = new AudioContextClass()
  silentAudioSource = silentAudioContext.createOscillator()
  const gain = silentAudioContext.createGain()
  gain.gain.value = 0
  const destination = silentAudioContext.createMediaStreamDestination()
  silentAudioSource.connect(gain)
  gain.connect(destination)
  silentAudioSource.start()
  silentAudioTrack = destination.stream.getAudioTracks()[0] || null
  return silentAudioTrack
}
async function startPublisherAudio(publisher = rtc, guard = () => {}) {
  // A silent track lets the room go live without opening the microphone.
  // The host turns the real microphone on later.
  const audioTrack = createSilentAudioTrack()
  if (!audioTrack) throw new Error('未开启麦克风')
  await publisher.startLocalAudio({ publish: true, mute: true, option: { audioTrack } })
  guard()
  microphoneEnabled.value = false
}
async function connectPublisher(session, attempt) {
  // #ifdef H5
  if (!session?.tencent_credentials) throw new Error('直播凭证未配置')
  await publisherCleanup
  requirePublisherAttempt(attempt, session.stream_id)
  await nextTick(); requirePublisherAttempt(attempt, session.stream_id)
  const view = document.getElementById('live-local-video'); if (!view) throw new Error('直播预览容器未就绪')
  const credentials = session.tencent_credentials; publisherUserId = String(credentials.userID); rtc = TRTC.create({ plugins: [CDNStreaming] })
  const publisher = rtc
  const guard = () => requirePublisherAttempt(attempt, session.stream_id, publisher)
  const barrier = createLivePublishBarrier(publisher, TRTC.EVENT.PUBLISH_STATE_CHANGED)
  publicationBarrier = barrier
  remoteAudioHandler = ({ userId, available }) => {
    if (!isPublisherAttempt(attempt, session.stream_id) || rtc !== publisher) return
    if (!userId || String(userId) === String(credentials.userID)) return
    if (available) remoteAudioUsers.add(String(userId)); else remoteAudioUsers.delete(String(userId))
    const approved = participants.value.some((p) => p.status === 'active' && p.rtc_user_id === String(userId))
    void rtc?.muteRemoteAudio(String(userId), !approved).catch(() => {})
    void syncModeration()
  }
  screenShareStoppedHandler = () => {
    if (!isPublisherAttempt(attempt, session.stream_id) || rtc !== publisher) return
    if (!screenSharing.value) return
    screenSharing.value = false
    const mixed = screenAudioMixed
    releaseScreenMixGraph()
    stopCapture(screenCapture); screenCapture = null
    if (mixed) void restorePublisherAudio().catch(() => {})
    void actLiveInteraction(session.stream_id, 'screen_stop').then(() => syncModeration()).catch(() => {})
    void updateCdnMix().catch(() => {}).then(() => queueGuestLayout())
  }
  remoteMainVideo.value = []
  remoteSubVideo.value = []
  guestPreviews.clear()
  remoteVideoHandler = ({ userId, streamType }) => {
    if (!isPublisherAttempt(attempt, session.stream_id) || rtc !== publisher) return
    noteRemoteMainVideo(userId, streamType, true)
  }
  remoteVideoGoneHandler = ({ userId, streamType }) => {
    if (!isPublisherAttempt(attempt, session.stream_id) || rtc !== publisher) return
    noteRemoteMainVideo(userId, streamType, false)
  }
  rtc.on(TRTC.EVENT.REMOTE_AUDIO_AVAILABLE, remoteAudioHandler)
  rtc.on(TRTC.EVENT.REMOTE_VIDEO_AVAILABLE, remoteVideoHandler)
  rtc.on(TRTC.EVENT.REMOTE_VIDEO_UNAVAILABLE, remoteVideoGoneHandler)
  rtc.on(TRTC.EVENT.SCREEN_SHARE_STOPPED, screenShareStoppedHandler)
  publisherStage = 'connect'
  await publisher.enterRoom({ sdkAppId: Number(credentials.sdkAppID), userId: String(credentials.userID), userSig: String(credentials.userSig), roomId: Number(credentials.roomID), scene: TRTC.TYPE.SCENE_LIVE, role: TRTC.TYPE.ROLE_ANCHOR, autoReceiveAudio: false, autoReceiveVideo: false }); guard()
  publisherStage = 'audio'; await startPublisherAudio(publisher, guard); guard()
  publisherStage = 'video'; await startPublisherVideo(publisher, guard); guard()
  publisherStage = 'publish'
  try {
    await barrier.wait(['audio', ...((cameraEnabled.value || placeholderTrack) ? ['video'] : [])])
    guard()
  } finally {
    barrier.dispose()
    if (publicationBarrier === barrier) publicationBarrier = null
  }
  await publisher.startPlugin('CDNStreaming', mixOptions(session)); guard(); clientState.value = 'starting'
  publisherStage = 'ready'
  const opensAt = audienceOpenMs(session)
  if (opensAt > Date.now()) {
    liveSession.value = { ...session, status: 'starting' }
    clientState.value = 'preparing'
    startHostHeartbeat()
    startModeration()
    scheduleAudienceOpen(session, attempt, opensAt)
    return
  }
  await openAudience(session, attempt)
  guard()
  // #endif
  // #ifndef H5
  throw new Error('当前版本请使用 H5 直播端发起直播')
  // #endif
}
function ensureProgramAudio() {
  if (programAudioContext) return programAudioContext
  const AudioContextClass = window.AudioContext || window.webkitAudioContext
  if (!AudioContextClass || !window.MediaStreamAudioDestinationNode) throw new Error('当前浏览器不能把节目送进直播，请用 Chrome 或 Edge')
  programAudioContext = new AudioContextClass()
  programFileGain = programAudioContext.createGain()
  programFileGain.gain.value = programVolume.value / 100
  programMixDest = programAudioContext.createMediaStreamDestination()
  programFileGain.connect(programMixDest)
  programFileGain.connect(programAudioContext.destination)
  return programAudioContext
}
function detachProgramMic() {
  try { programMicSource?.disconnect() } catch {}
  programMicSource = null
  try { programMicStream?.getTracks?.().forEach((track) => track.stop()) } catch {}
  programMicStream = null
}
async function attachProgramMic() {
  const ctx = ensureProgramAudio()
  detachProgramMic()
  const stream = await navigator.mediaDevices.getUserMedia({
    audio: {
      echoCancellation: true,
      noiseSuppression: true,
      autoGainControl: false,
      ...(props.desktopMode && selectedMicrophone.value ? { deviceId: { exact: selectedMicrophone.value } } : {}),
    },
  })
  programMicStream = stream
  programMicSource = ctx.createMediaStreamSource(stream)
  programMicSource.connect(programMixDest)
}
function syncProgramClock() {
  if (!programMedia) return
  programTime.value = programMedia.currentTime || 0
  programDuration.value = Number.isFinite(programMedia.duration) ? programMedia.duration : 0
}
function stopProgramPicture() {
  if (programPictureTimer) clearInterval(programPictureTimer)
  programPictureTimer = null
  try { programPictureTrack?.stop?.() } catch {}
  programPictureTrack = null
  programPictureCanvas = null
}
function evenProgramSize(value) {
  const rounded = Math.max(2, Math.round(value) || 2)
  return rounded - (rounded % 2)
}
function mountProgramElement(media) {
  media.playsInline = true
  media.setAttribute('playsinline', '')
  media.preload = 'auto'
  media.controls = false
  media.muted = false
  media.volume = 1
  // Detached or display:none elements still advance currentTime, but Chrome
  // sends silence into MediaElementAudioSource. Keep a real box on the page.
  media.style.cssText = 'position:fixed;left:0;bottom:0;width:160px;height:90px;opacity:0;pointer-events:none'
  document.body.appendChild(media)
}
function startProgramPicture(media) {
  stopProgramPicture()
  const srcW = media.videoWidth || 0
  const srcH = media.videoHeight || 0
  if (!srcW || !srcH) return null
  const scale = Math.min(1, 1920 / srcW, 1080 / srcH)
  const canvas = document.createElement('canvas')
  canvas.width = evenProgramSize(srcW * scale)
  canvas.height = evenProgramSize(srcH * scale)
  const ctx = canvas.getContext('2d', { alpha: false })
  if (!ctx || !canvas.captureStream) return null
  const draw = () => {
    if (!media.videoWidth) return
    ctx.drawImage(media, 0, 0, canvas.width, canvas.height)
  }
  draw()
  programPictureCanvas = canvas
  const track = programPictureCanvas.captureStream(30).getVideoTracks()[0] || null
  if (!track) return null
  if ('contentHint' in track) track.contentHint = 'motion'
  programPictureTrack = track
  programPictureTimer = setInterval(draw, 33)
  return track
}
function releaseProgramElement() {
  stopProgramPicture()
  try { programMedia?.pause?.() } catch {}
  try { programFileSource?.disconnect?.() } catch {}
  programFileSource = null
  if (programMedia) {
    programMedia.removeAttribute('src')
    try { programMedia.load?.() } catch {}
    programMedia.remove()
  }
  programMedia = null
  if (programUrl) URL.revokeObjectURL(programUrl)
  programUrl = ''
  programTime.value = 0
  programDuration.value = 0
  programFileHasVideo = false
}
function releaseProgramMedia() {
  programPlaying.value = false
  programOnAir.value = false
  programVideoOn.value = false
  detachProgramMic()
  try { programMedia?.pause?.() } catch {}
}
function rememberProgramMedia(file) {
  const kind = programKind(file)
  if (!kind) {
    uni.showToast({ title: '请选 mp3、m4a、wav、mp4 或 webm', icon: 'none' })
    return
  }
  releaseProgramElement()
  const ctx = ensureProgramAudio()
  programUrl = URL.createObjectURL(file)
  programName.value = file.name
  programFileHasVideo = kind === 'video'
  const media = document.createElement(kind === 'video' ? 'video' : 'audio')
  mountProgramElement(media)
  media.src = programUrl
  programMedia = media
  try {
    programFileSource = ctx.createMediaElementSource(media)
    programFileSource.connect(programFileGain)
  } catch (error) {
    releaseProgramElement()
    throw error
  }
  media.addEventListener('timeupdate', syncProgramClock)
  media.addEventListener('loadedmetadata', syncProgramClock)
  media.addEventListener('ended', () => { void stopProgram(true) })
}
function pickProgram() {
  if (typeof document === 'undefined') return
  if (!programPicker) {
    programPicker = document.createElement('input')
    programPicker.type = 'file'
    programPicker.accept = 'audio/*,video/mp4,video/webm,video/quicktime,.mp3,.m4a,.wav,.mp4,.webm,.mov'
    programPicker.style.cssText = 'position:fixed;left:-9999px;width:1px;height:1px'
    programPicker.addEventListener('change', () => { void onProgramFile(programPicker) })
    document.body.appendChild(programPicker)
  }
  programPicker.value = ''
  programPicker.click()
}
async function onProgramFile(input) {
  const file = input?.files?.[0]
  if (input) input.value = ''
  if (!file) return
  if (programOnAir.value) await stopProgram(false)
  try { rememberProgramMedia(file) }
  catch (error) { uni.showToast({ title: error?.message || '这个文件打不开', icon: 'none' }) }
}
function seekProgram(event) {
  if (!programMedia) return
  const next = Number(event?.target?.value)
  if (!Number.isFinite(next)) return
  programMedia.currentTime = next
  programTime.value = next
}
function setProgramVolume(event) {
  const next = Number(event?.target?.value)
  if (!Number.isFinite(next)) return
  programVolume.value = next
  if (programFileGain) programFileGain.gain.value = next / 100
}
async function publishProgramAudio() {
  const track = programMixDest?.stream?.getAudioTracks?.()[0]
  if (!track) throw new Error('没有节目声音')
  await rtc.stopLocalAudio()
  await rtc.startLocalAudio({ publish: true, mute: false, option: { audioTrack: track } })
  programOnAir.value = true
}
async function publishProgramVideo() {
  const media = programMedia
  if (!media) return
  if (!(media.videoWidth > 0)) {
    await new Promise((resolve) => {
      const finish = () => resolve()
      media.addEventListener('loadedmetadata', finish, { once: true })
      setTimeout(finish, 2000)
    })
  }
  // Do not call captureStream on the file itself. That call mutes its audio,
  // and this page already took the sound through the Web Audio graph.
  const track = startProgramPicture(media)
  if (!track) throw new Error('这个视频没有画面')
  const view = document.getElementById('live-local-video')
  try { await rtc.stopLocalVideo() } catch {}
  stopPlaceholderVideo()
  await rtc.startLocalVideo({ view, publish: true, option: { videoTrack: track, fillMode: 'contain', mirror: false } })
  programVideoOn.value = true
  await updateCdnMix()
}
async function restorePublisherVideo() {
  programVideoOn.value = false
  stopProgramPicture()
  if (!rtc) return
  if (cameraEnabled.value) {
    const view = document.getElementById('live-local-video')
    stopPlaceholderVideo()
    try { await rtc.stopLocalVideo() } catch {}
    await rtc.startLocalVideo({ view, publish: true, option: { useFrontCamera: true, fillMode: 'contain', profile: '720p', mirror: false, ...(props.desktopMode && selectedCamera.value ? { cameraId: selectedCamera.value } : {}) } })
  } else {
    await publishPlaceholderVideo()
  }
  await updateCdnMix()
}
async function restorePublisherAudio() {
  if (!rtc) return
  programOnAir.value = false
  detachProgramMic()
  await rtc.stopLocalAudio()
  if (microphoneEnabled.value) {
    await rtc.startLocalAudio({ publish: true, mute: false, option: publisherMicrophoneOption() })
  } else {
    const audioTrack = createSilentAudioTrack()
    if (!audioTrack) throw new Error('未开启麦克风')
    await rtc.startLocalAudio({ publish: true, mute: true, option: { audioTrack } })
  }
}
async function toggleProgram() {
  if (programBusy.value) return
  if (!programMedia) return
  if (programPlaying.value) {
    programMedia.pause()
    programPlaying.value = false
    return
  }
  if (!rtc || !studioPushing.value) {
    uni.showToast({ title: '开播后才能把节目送进直播', icon: 'none' })
    return
  }
  if (programFileHasVideo && (screenSharing.value || guestPresenter.value)) {
    uni.showToast({ title: '请先停止投屏，再播放视频', icon: 'none' })
    return
  }
  programBusy.value = true
  try {
    await programAudioContext?.resume?.()
    if (programAudioContext && programAudioContext.state !== 'running') throw new Error('浏览器还没允许播放声音，请再点一次播放')
    if (programMedia.ended) programMedia.currentTime = 0
    await programMedia.play()
    if (programMedia.videoWidth > 0) programFileHasVideo = true
    if (programFileHasVideo && (screenSharing.value || guestPresenter.value)) {
      programMedia.pause()
      uni.showToast({ title: '请先停止投屏，再播放视频', icon: 'none' })
      return
    }
    programPlaying.value = true
    if (!programOnAir.value) {
      if (microphoneEnabled.value) await attachProgramMic()
      await publishProgramAudio()
    }
    if (programFileHasVideo && !programVideoOn.value) await publishProgramVideo()
  } catch (error) {
    programPlaying.value = false
    try { programMedia?.pause?.() } catch {}
    if (programOnAir.value || programVideoOn.value) await stopProgram(true)
    uni.showToast({ title: error?.message || '节目没有播出去', icon: 'none' })
  } finally { programBusy.value = false }
}
async function stopProgram(keepPosition) {
  const hold = keepPosition === true
  if (!hold && programBusy.value) return
  programBusy.value = true
  try {
    try { programMedia?.pause?.() } catch {}
    programPlaying.value = false
    if (!hold && programMedia) programMedia.currentTime = 0
    syncProgramClock()
    if (programVideoOn.value) await restorePublisherVideo()
    if (programOnAir.value) await restorePublisherAudio()
    if (screenSharing.value && screenAudioTrack(screenCapture)) await publishScreenAudioMix(screenCapture)
  } catch (error) {
    uni.showToast({ title: error?.message || '节目没有停干净', icon: 'none' })
  } finally { programBusy.value = false }
}
async function toggleCamera() {
  // #ifdef H5
  if (programVideoOn.value) {
    uni.showToast({ title: '正在播放视频，请先停止节目', icon: 'none' })
    return
  }
  if (!rtc || !liveSession.value || !studioPushing.value || cameraBusy.value) return
  const wasEnabled = cameraEnabled.value
  cameraBusy.value = true
  try {
    if (wasEnabled) {
      await publishPlaceholderVideo()
    } else {
      const view = document.getElementById('live-local-video')
      stopPlaceholderVideo()
      try { await rtc.stopLocalVideo() } catch {}
      await rtc.startLocalVideo({ view, publish: true, option: { useFrontCamera: true, fillMode: 'contain', profile: '720p', mirror: false, ...(props.desktopMode && selectedCamera.value ? {cameraId:selectedCamera.value} : {}) } })
      cameraEnabled.value = true
    }
    await updateCdnMix()
    const cameraNote = clientState.value === 'preparing'
      ? (cameraEnabled.value ? '摄像头已打开，观众到点才看得到' : '摄像头已关闭，到点后观众看到封面')
      : (cameraEnabled.value ? '摄像头已打开，观众看得到你' : '摄像头已关闭，观众看到封面')
    uni.showToast({ title: cameraNote, icon: 'none' })
  } catch (error) {
    if (wasEnabled) cameraEnabled.value = true
    else await publishPlaceholderVideo().catch(() => { cameraEnabled.value = false })
    showError(error, wasEnabled ? '关闭摄像头失败' : isCameraCaptureError(error) ? '请允许浏览器使用摄像头后重试' : '开启摄像头失败')
  } finally { cameraBusy.value = false }
  // #endif
}
function screenAudioTrack(stream) {
  return stream?.getAudioTracks?.().find((track) => track.readyState === 'live') || null
}
function releaseScreenMixGraph() {
  screenAudioMixed = false
  try { screenMixSource?.disconnect() } catch {}
  screenMixSource = null
  try { screenMixMicSource?.disconnect() } catch {}
  screenMixMicSource = null
  try { screenMixMicStream?.getTracks?.().forEach((track) => track.stop()) } catch {}
  screenMixMicStream = null
  const context = screenMixContext
  screenMixContext = null
  screenMixDest = null
  try { context?.close?.() } catch {}
}
async function addMicToScreenMix() {
  if (!screenMixContext || !screenMixDest || screenMixMicSource) return
  const stream = await navigator.mediaDevices.getUserMedia({
    audio: {
      echoCancellation: true,
      noiseSuppression: true,
      autoGainControl: false,
      ...(props.desktopMode && selectedMicrophone.value ? { deviceId: { exact: selectedMicrophone.value } } : {}),
    },
  })
  screenMixMicStream = stream
  screenMixMicSource = screenMixContext.createMediaStreamSource(stream)
  screenMixMicSource.connect(screenMixDest)
}
function removeMicFromScreenMix() {
  try { screenMixMicSource?.disconnect() } catch {}
  screenMixMicSource = null
  try { screenMixMicStream?.getTracks?.().forEach((track) => track.stop()) } catch {}
  screenMixMicStream = null
}
// The room publishes one audio track. Screen sound and the microphone share it,
// so turning the mic on does not replace the video sound.
async function publishScreenAudioMix(stream) {
  const track = screenAudioTrack(stream)
  if (!track || !rtc || programOnAir.value) return false
  const wantMic = microphoneEnabled.value
  releaseScreenMixGraph()
  const AudioContextClass = window.AudioContext || window.webkitAudioContext
  if (!AudioContextClass || !window.MediaStreamAudioDestinationNode) return false
  const context = new AudioContextClass()
  const dest = context.createMediaStreamDestination()
  const source = context.createMediaStreamSource(new MediaStream([track]))
  screenMixContext = context
  screenMixDest = dest
  screenMixSource = source
  source.connect(dest)
  try { await context.resume?.() } catch {}
  try {
    await rtc.stopLocalAudio()
    if (wantMic) {
      try { await addMicToScreenMix() }
      catch {
        microphoneEnabled.value = false
        uni.showToast({ title: '麦克风没接上，投屏声音会单独送出', icon: 'none' })
      }
    }
    const mixed = dest.stream.getAudioTracks()[0]
    if (!mixed) throw new Error('没有投屏声音')
    await rtc.startLocalAudio({ publish: true, mute: false, option: { audioTrack: mixed } })
    screenAudioMixed = true
    return true
  } catch (error) {
    releaseScreenMixGraph()
    await restorePublisherAudio().catch(() => {})
    throw error
  }
}
async function toggleMicrophone() {
  // #ifdef H5
  if (!rtc || !liveSession.value || !studioPushing.value || microphoneBusy.value) return
  if (screenAudioMixed) {
    microphoneBusy.value = true
    try {
      if (microphoneEnabled.value) {
        removeMicFromScreenMix()
        microphoneEnabled.value = false
        uni.showToast({ title: '麦克风已关闭', icon: 'success' })
      } else {
        await addMicToScreenMix()
        microphoneEnabled.value = true
        uni.showToast({ title: '麦克风已开启', icon: 'success' })
      }
    } catch (error) {
      showError(error, isAudioCaptureError(error) ? '请允许浏览器使用麦克风后重试' : '麦克风切换失败，请稍后重试')
    } finally { microphoneBusy.value = false }
    return
  }
  if (programOnAir.value) {
    microphoneBusy.value = true
    try {
      if (microphoneEnabled.value) {
        detachProgramMic()
        microphoneEnabled.value = false
        uni.showToast({ title: '麦克风已关闭', icon: 'success' })
      } else {
        await attachProgramMic()
        microphoneEnabled.value = true
        uni.showToast({ title: '麦克风已开启', icon: 'success' })
      }
    } catch (error) {
      showError(error, '麦克风切换失败，请稍后重试')
    } finally { microphoneBusy.value = false }
    return
  }
  microphoneBusy.value = true
  try {
    if (microphoneEnabled.value) {
      await rtc.updateLocalAudio({ mute: true })
      microphoneEnabled.value = false
      uni.showToast({ title: '麦克风已关闭', icon: 'success' })
      return
    }
    await rtc.stopLocalAudio()
    try {
      await rtc.startLocalAudio({ publish: true, mute: false, option: publisherMicrophoneOption() })
      microphoneEnabled.value = true
      uni.showToast({ title: '麦克风已开启', icon: 'success' })
    } catch (error) {
      if (!isAudioCaptureError(error)) throw error
      const audioTrack = createSilentAudioTrack()
      if (!audioTrack) throw error
      await rtc.startLocalAudio({ publish: true, mute: true, option: { audioTrack } })
      microphoneEnabled.value = false
      uni.showToast({ title: '未获取麦克风权限，当前保持静音', icon: 'none' })
    }
  } catch (error) {
    showError(error, '麦克风切换失败，请稍后重试')
  } finally { microphoneBusy.value = false }
  // #endif
}
async function toggleScreenShare() {
  // #ifdef H5
  if (!rtc || !liveSession.value || !studioPushing.value || screenBusy.value) return
  screenBusy.value = true
  try {
    if (screenSharing.value) {
      screenSharing.value = false
      const mixed = screenAudioMixed
      await rtc.stopScreenShare()
      releaseScreenMixGraph()
      stopCapture(screenCapture); screenCapture = null
      if (mixed) await restorePublisherAudio()
      await actLiveInteraction(liveSession.value.stream_id, 'screen_stop'); presenterId.value = ''
      await updateCdnMix()
      await queueGuestLayout()
      return
    }
    if (presenterId.value && presenterId.value !== String(getIMUserID())) throw new Error('已经有人在画面上，请先请他下来')
    if (programVideoOn.value) await restorePublisherVideo()
    screenCapture = await captureLiveScreen()
    const barrier = createLivePublishBarrier(rtc, TRTC.EVENT.PUBLISH_STATE_CHANGED)
    const published = barrier.wait(['screen'])
    published.catch(() => {})
    try {
      screenSharing.value = true
      await nextTick()
      const view = document.getElementById('live-screen-video')
      await rtc.startScreenShare({ view, publish: true, option: { videoTrack: screenCapture.getVideoTracks()[0], profile: screenShareProfile(screenCapture), fillMode: 'contain' } })
      await published
      // Tell viewers only after the substream exists. They reopen playback for
      // the new 1080p mix; an earlier event still shows the camera.
      await actLiveInteraction(liveSession.value.stream_id, 'screen_start')
      presenterId.value = String(getIMUserID())
      const carried = await publishScreenAudioMix(screenCapture).catch(() => false)
      if (!carried) uni.showToast({ title: programOnAir.value ? '节目声音还在，这次投屏没把视频声音合进去' : '这次没带上声音。请选正在播放的标签页，并勾上分享音频', icon: 'none' })
      await updateCdnMix()
      await queueGuestLayout()
      const sessionId = liveSession.value.stream_id
      setTimeout(() => {
        if (screenSharing.value && liveSession.value?.stream_id === sessionId) void updateCdnMix()
      }, 1200)
    } finally {
      barrier.dispose()
    }
  } catch (error) {
    screenSharing.value = false
    const mixed = screenAudioMixed
    releaseScreenMixGraph()
    stopCapture(screenCapture); screenCapture = null
    if (mixed) { try { await restorePublisherAudio() } catch {} }
    try { await rtc?.stopScreenShare() } catch {}
    // Do not revoke a guest's slot when our own attempt was rejected.
    if (!presenterId.value || presenterId.value === String(getIMUserID())) { try { await actLiveInteraction(liveSession.value.stream_id, 'screen_stop') } catch {} }
    try { await updateCdnMix() } catch {}
    try { await queueGuestLayout() } catch {}
    showError(error, '投屏启动失败，请允许浏览器共享屏幕')
  } finally { screenBusy.value = false }
  // #endif
}
async function beginLive() {
  if (!canStartHere.value) return uni.showToast({ title: '请使用电脑浏览器发起直播', icon: 'none' })
  if (starting.value || stopping.value || needsLiveRefresh.value || pageDisposed) return
  const attempt = ++publisherAttempt
  starting.value = true; publisherNotice.value = ''; publisherStage = 'create'
  let session = null
  try {
    const response = await startLive(title.value.trim() || 'LINKX 直播', pushToFarm.value)
    if (!isPublisherAttempt(attempt)) return
    session = response?.data || response || {}; liveSession.value = session
    await subscribeLiveRealtime(session.stream_id)
    requirePublisherAttempt(attempt, session.stream_id)
    await connectPublisher(session, attempt)
    requirePublisherAttempt(attempt, session.stream_id)
    startChatPolling(); await loadLiveList()
    if (isPublisherAttempt(attempt, session.stream_id)) uni.showToast({ title: clientState.value === 'preparing' ? '已开始准备，观众到点才看得到' : '直播已开始', icon: 'success' })
  }
  catch (error) {
    await failPublisherStart(error, session, attempt)
  } finally { if (isPublisherAttempt(attempt)) starting.value = false }
}
async function resumeLive() {
  if (!canStartHere.value) return
  if (!liveSession.value || starting.value || stopping.value || needsLiveRefresh.value || pageDisposed) return
  const session = liveSession.value; const attempt = ++publisherAttempt
  starting.value = true; publisherNotice.value = ''; publisherStage = 'connect'
  try {
    await subscribeLiveRealtime(session.stream_id); requirePublisherAttempt(attempt, session.stream_id)
    await connectPublisher(session, attempt); requirePublisherAttempt(attempt, session.stream_id)
    startChatPolling(); uni.showToast({ title: '直播已恢复', icon: 'success' })
  }
  catch (error) {
    await failPublisherStart(error, session, attempt)
  }
  finally { if (isPublisherAttempt(attempt)) starting.value = false }
}
async function failPublisherStart(error, session, attempt) {
  if (!isPublisherAttempt(attempt) || error?.liveStartCancelled) return
  const stage = publisherStage
  // No raw SDK messages, URLs, credentials, or signing material in diagnostics.
  const diagnostic = livePublisherDiagnostic(stage, error)
  try { uni.setStorageSync('LastLivePublishError', diagnostic) } catch {}
  console.warn('[LivePublisher] start failed', diagnostic)
  await destroyPublisher()
  if (!isPublisherAttempt(attempt)) return
  let stopped = false
  if (session?.id && session?.stream_id) {
    try { await stopLive(session.id, session.stream_id); stopped = true } catch {}
  }
  if (!isPublisherAttempt(attempt)) return
  if (stopped) liveSession.value = null
  needsLiveRefresh.value = !stopped
  stopLiveRealtime(); stopChatPolling()
  publisherNotice.value = livePublisherFailure(stage, error)
  if (!stopped) publisherNotice.value += '。尚未确认直播已结束，请先检查直播状态。'
  await loadLiveList()
  if (isPublisherAttempt(attempt)) uni.showToast({ title: livePublisherFailure(stage, error), icon: 'none' })
}
function audienceOpenMs(session) {
  return audienceOpenTimeMs(session?.audience_opens_at)
}
function clearAudienceOpen() {
  if (audienceOpenTimer) clearTimeout(audienceOpenTimer)
  audienceOpenTimer = null
}
function scheduleAudienceOpen(session, attempt, opensAt) {
  clearAudienceOpen()
  const delay = Math.max(0, opensAt - Date.now())
  // setTimeout cannot hold more than about 24 days. Ask again inside that.
  const slice = Math.min(delay, 12 * 60 * 60 * 1000)
  audienceOpenTimer = setTimeout(() => { void openAudience(session, attempt) }, slice)
}
async function openAudience(session, attempt) {
  if (!session || !isPublisherAttempt(attempt, session.stream_id) || pageDisposed) return
  clearAudienceOpen()
  try {
    const ready = await markLiveReady(session.id, session.stream_id)
    if (!isPublisherAttempt(attempt, session.stream_id)) return
    const readyData = ready?.data || ready || {}
    const plan = audienceOpenPlan(readyData)
    if (!plan.open) {
      liveSession.value = { ...session, ...readyData, tencent_credentials: readyData.tencent_credentials || session.tencent_credentials, status: 'starting' }
      clientState.value = 'preparing'
      startHostHeartbeat()
      startModeration()
      scheduleAudienceOpen(liveSession.value, attempt, plan.waitUntil)
      return
    }
    const wasPreparing = clientState.value === 'preparing'
    liveSession.value = { ...session, ...readyData, tencent_credentials: readyData.tencent_credentials || session.tencent_credentials, status: 'live' }
    clientState.value = 'live'
    startHostHeartbeat()
    startModeration()
    if (wasPreparing) uni.showToast({ title: '观众现在可以看了', icon: 'success' })
  } catch (error) {
    if (!isPublisherAttempt(attempt, session.stream_id) || pageDisposed) return
    if (clientState.value === 'preparing') {
      audienceOpenTimer = setTimeout(() => { void openAudience(session, attempt) }, 5000)
      return
    }
    throw error
  }
}
function destroyPublisher() {
  clearAudienceOpen()
  releaseProgramMedia()
  releaseScreenMixGraph()
  publicationBarrier?.dispose(); publicationBarrier = null
  stopHostHeartbeat()
  stopModeration()
  stopPlaceholderVideo()
  stopCapture(screenCapture); screenCapture = null
  // Detach synchronously. An old SDK callback or cleanup completion must never
  // act on a newly created publisher. New attempts await this cleanup barrier.
  const publisher = rtc
  const pendingMix = mixQueue; const wasSharing = screenSharing.value
  const audioSource = silentAudioSource; const audioTrack = silentAudioTrack; const audioContext = silentAudioContext
  try { if (screenShareStoppedHandler) publisher?.off?.(TRTC.EVENT.SCREEN_SHARE_STOPPED, screenShareStoppedHandler) } catch {}
  try { if (remoteAudioHandler) publisher?.off?.(TRTC.EVENT.REMOTE_AUDIO_AVAILABLE, remoteAudioHandler) } catch {}
  try { if (remoteVideoHandler) publisher?.off?.(TRTC.EVENT.REMOTE_VIDEO_AVAILABLE, remoteVideoHandler) } catch {}
  try { if (remoteVideoGoneHandler) publisher?.off?.(TRTC.EVENT.REMOTE_VIDEO_UNAVAILABLE, remoteVideoGoneHandler) } catch {}
  rtc = null; mixQueue = Promise.resolve()
  silentAudioSource = null; silentAudioTrack = null; silentAudioContext = null
  remoteAudioUsers.clear(); remoteMainVideo.value = []; guestPreviews.clear(); guestPreviewRetries = 0; participants.value = []; presenterId.value = ''; remoteAudioHandler = null; remoteVideoHandler = null; remoteVideoGoneHandler = null; screenShareStoppedHandler = null; screenSharing.value = false; cameraEnabled.value = false; cameraBusy.value = false; microphoneEnabled.value = false; microphoneBusy.value = false; publisherUserId = ''; rtc = null; clientState.value = 'idle'
  const previousCleanup = publisherCleanup
  publisherCleanup = (async () => {
    await previousCleanup.catch(() => {})
    await pendingMix.catch(() => {})
    try { await publisher?.stopPlugin?.('CDNStreaming', { target: { publishMode: PublishMode.PublishMixStreamToCDN } }) } catch {}
    try { if (wasSharing) await publisher?.stopScreenShare?.() } catch {}
    try { await publisher?.stopLocalVideo?.() } catch {}
    try { await publisher?.stopLocalAudio?.() } catch {}
    try { await publisher?.exitRoom?.() } catch {}
    try { publisher?.destroy?.() } catch {}
    try { audioSource?.stop?.() } catch {}
    try { audioTrack?.stop?.() } catch {}
    try { await audioContext?.close?.() } catch {}
  })()
  return publisherCleanup
}
async function endLive() {
  if (!liveSession.value || stopping.value) return
  const session = liveSession.value; const priorAttempt = publisherAttempt
  const confirmation = await uni.showModal({ title: '结束直播', content: '结束后所有观众将停止观看，连麦和投屏会同时关闭。确定结束？' })
  if (!confirmation.confirm || !isPublisherAttempt(priorAttempt, session.stream_id)) return
  const attempt = ++publisherAttempt
  stopping.value = true; starting.value = false
  try {
    await destroyPublisher()
    if (!isPublisherAttempt(attempt)) return
    await stopLive(session.id, session.stream_id)
    if (!isPublisherAttempt(attempt)) return
    liveSession.value = null; needsLiveRefresh.value = false; publisherNotice.value = ''
    stopLiveRealtime(); stopChatPolling(); await loadLiveList()
    if (isPublisherAttempt(attempt)) uni.showToast({ title: '直播已结束', icon: 'success' })
  }
  catch (error) {
    if (!isPublisherAttempt(attempt)) return
    needsLiveRefresh.value = true; publisherNotice.value = '本机推流已停止，直播是否结束尚未确认，请检查直播状态。'
    stopLiveRealtime(); stopChatPolling(); await loadLiveList()
    if (isPublisherAttempt(attempt)) uni.showToast({ title: publisherNotice.value, icon: 'none' })
  } finally { if (isPublisherAttempt(attempt)) stopping.value = false }
}
function copyLiveId() {
  if (!liveSession.value?.stream_id) return
  uni.setClipboardData({ data: liveSession.value.stream_id, success: () => uni.showToast({ title: '直播 ID 已复制', icon: 'success' }) })
}
function handleVisibilityChange() {
  if (livePageHidden() || !liveSession.value) return
  if (clientState.value === 'preparing') void openAudience(liveSession.value, publisherAttempt)
  void syncChat()
  void syncModeration()
}
async function loadDesktopDevices() {
  if (!props.desktopMode || deviceBusy.value || !isPublisherAttempt(publisherAttempt)) return
  const attempt = publisherAttempt; deviceBusy.value = true
  try { const devices = await navigator.mediaDevices.enumerateDevices(); if(!isPublisherAttempt(attempt)) return; cameras.value = devices.filter(device => device.kind === 'videoinput' && device.deviceId); microphones.value = devices.filter(device => device.kind === 'audioinput' && device.deviceId) }
  catch { if(isPublisherAttempt(attempt)) publisherNotice.value = '无法读取设备列表，请检查浏览器设备权限' }
  finally { if(isPublisherAttempt(attempt)) deviceBusy.value = false }
}
async function changeDesktopDevice(kind) {
  if (!rtc || !['live', 'preparing'].includes(clientState.value) || deviceBusy.value) return
  const attempt = publisherAttempt, publisher = rtc
  deviceBusy.value = true
  try {
    requirePublisherAttempt(attempt, liveSession.value?.stream_id, publisher)
    if (kind === 'audio' && programOnAir.value && microphoneEnabled.value) await attachProgramMic()
    else if (kind === 'video' && cameraEnabled.value && !programVideoOn.value) await publisher.updateLocalVideo({ option: { cameraId: selectedCamera.value || 'default', mirror: false } })
    else if (kind === 'audio' && microphoneEnabled.value && !programOnAir.value) await publisher.updateLocalAudio({ option: { microphoneId: selectedMicrophone.value || 'default' } })
    requirePublisherAttempt(attempt, liveSession.value?.stream_id, publisher)
  }
  catch { if(isPublisherAttempt(attempt)) publisherNotice.value = '设备切换失败，请检查设备是否可用后重新选择' }
  finally { if(isPublisherAttempt(attempt)) deviceBusy.value = false }
}
function shareSession() { if(props.desktopMode) desktopEmit('invite', {...liveSession.value}); else void shareLiveSession(liveSession.value) }
async function requestDesktopClose() { if(starting.value || stopping.value) return; if(liveSession.value) { await endLive(); if(liveSession.value || needsLiveRefresh.value) return } desktopEmit('close') }
defineExpose({ requestDesktopClose })
onMounted(() => {
  isDesktop.value = props.desktopMode || isLiveDesktop()
  loadDefaultCover()
  loadStoredCover()
  if (typeof document !== 'undefined') document.addEventListener('visibilitychange', handleVisibilityChange)
  void loadAccess()
  void loadLiveList()
})
onUnmounted(() => {
  disposeDesktopBusiness()
  pageDisposed = true; publisherAttempt++
  if (typeof document !== 'undefined') document.removeEventListener('visibilitychange', handleVisibilityChange)
  coverPicker?.remove()
  coverPicker = null
  programPicker?.remove()
  programPicker = null
  releaseProgramElement()
  try { programAudioContext?.close?.() } catch {}
  programAudioContext = null
  stopLiveRealtime()
  stopChatPolling()
  void destroyPublisher()
})
</script>

<style scoped>
.live-center{height:100vh;height:100dvh;display:flex;flex-direction:column;color:var(--linkx-ink);background:linear-gradient(180deg,#eaf3ff 0%,var(--linkx-bg) 42%,#f7fafc 100%)}
.live-scroll{flex:1;min-height:0}
.live-scroll :deep(.uni-scroll-view-content){padding-bottom:calc(88px + env(safe-area-inset-bottom));box-sizing:border-box}
.live-content{display:flex;flex-direction:column;gap:16px;padding:12px 16px 32px}
.live-hero{padding:22px 22px 20px;border-radius:24px;color:#fff;background:linear-gradient(135deg,var(--linkx-blue-deep),var(--linkx-blue) 58%,var(--linkx-blue-bright));box-shadow:0 16px 36px rgba(11,45,209,.18)}
.hero-brand{display:block;font-family:var(--linkx-font-display);font-size:11px;letter-spacing:.2em;opacity:.86}
.hero-title{display:block;margin-top:8px;font-size:24px;font-weight:600;line-height:1.25}
.hero-copy{display:block;margin-top:8px;max-width:640px;color:#dbeafe;font-size:13px;line-height:20px}
.hero-tags{display:flex;flex-wrap:wrap;gap:6px;margin-top:14px}
.hero-tag{padding:5px 9px;border:1px solid rgba(255,255,255,.22);border-radius:999px;color:#eff6ff;background:rgba(255,255,255,.12);font-size:11px}
.browse-card,.permission-card,.studio-card,.state-card{padding:18px;border:1px solid var(--linkx-line);border-radius:22px;background:var(--linkx-paper);box-shadow:var(--im-shadow-soft)}
.browse-heading,.studio-heading,.permission-heading{display:flex;align-items:flex-start;justify-content:space-between;gap:12px}
.browse-heading{align-items:center}
.browse-title-row{display:flex;align-items:center;gap:8px;min-width:0}
.browse-copy{margin-top:6px}
.permission-heading{align-items:center}
.permission-icon{width:42px;height:42px;flex:none;display:flex;align-items:center;justify-content:center;border-radius:14px;color:var(--linkx-blue);background:var(--linkx-blue-soft);font-size:22px}
.card-title{display:block;color:var(--linkx-ink);font-size:16px;font-weight:600}
.card-copy{display:block;margin-top:4px;color:var(--linkx-muted);font-size:12px;line-height:18px}
.browse-count{min-width:22px;height:22px;padding:0 7px;border-radius:999px;color:var(--linkx-blue);background:var(--linkx-blue-soft);font-size:12px;line-height:22px;text-align:center}
.refresh-button{flex:none;height:32px;min-height:32px;margin:0;padding:0 12px;border:0;border-radius:999px;color:var(--linkx-blue);background:var(--linkx-blue-soft);font-size:12px;line-height:32px;white-space:nowrap}
.refresh-button::after{border:0}
.live-id-entry{display:flex;align-items:center;gap:8px;margin-top:14px;padding:4px;border-radius:16px;background:var(--linkx-paper-soft)}
.live-id-input,.title-input,.apply-input,.chat-input{min-width:0;color:var(--linkx-ink);background:var(--linkx-paper-soft);border:1px solid var(--linkx-line-strong);box-sizing:border-box}
.live-id-input{flex:1;height:40px;min-height:40px;padding:0 12px;border:0;border-radius:12px;background:transparent;font-size:13px;line-height:40px}
.live-id-entry .live-id-button::after{border:0}
.list-state{display:flex;flex-direction:column;align-items:center;padding:22px 0 6px;color:var(--linkx-muted-soft);font-size:12px;text-align:center}
.empty-title{color:var(--linkx-ink-soft);font-size:13px;font-weight:600}
.empty-copy{max-width:280px;margin-top:4px;font-size:11px;line-height:17px}
.list-skeleton{width:76%;height:9px;margin-bottom:7px;border-radius:99px;background:#e2e8f0}
.list-skeleton.short{width:48%;margin-bottom:10px}
.live-list{margin-top:8px;max-height:360px;overflow:auto}
.live-list-item{display:flex;align-items:center;gap:10px;padding:12px 4px;border-top:1px solid var(--linkx-line)}
.live-list-item-hover{background:var(--linkx-paper-soft)}
.live-list-dot{width:9px;height:9px;flex:none;border-radius:50%;background:#22c55e;box-shadow:0 0 0 0 rgba(34,197,94,.45);animation:live-pulse 1.6s ease-out infinite}
@keyframes live-pulse{0%{box-shadow:0 0 0 0 rgba(34,197,94,.45)}70%{box-shadow:0 0 0 7px rgba(34,197,94,0)}100%{box-shadow:0 0 0 0 rgba(34,197,94,0)}}
.live-list-copy{min-width:0;flex:1}
.live-list-title,.live-list-meta{display:block;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.live-list-title{color:var(--linkx-ink);font-size:13px;font-weight:600}
.live-list-meta{margin-top:3px;color:var(--linkx-muted-soft);font-family:var(--linkx-font-display);font-size:10px}
.live-open-button{min-height:34px;margin:0;padding:0 12px;font-size:11px}
.application-status{display:flex;justify-content:space-between;gap:8px;margin-top:16px;padding:10px 12px;border-radius:12px;color:var(--linkx-blue);background:var(--linkx-blue-soft);font-size:12px}
.application-status.status-rejected{color:#b45309;background:var(--linkx-warning-soft)}
.application-status.status-approved{color:#0f7a4a;background:#e8f8f0}
.application-status.status-pending{color:#b45309;background:var(--linkx-warning-soft)}
.apply-input,.title-input{width:100%;margin-top:14px;border-radius:14px;font-size:13px}
.apply-input{height:120px;padding:12px;line-height:20px}
.title-field{position:relative;overflow:visible}
.reservation-picks{display:flex;gap:8px;margin-top:12px}
.reservation-pick{flex:1 1 0;min-width:0;height:42px;box-sizing:border-box;margin:0;border:1px solid var(--linkx-line-strong,#d6e2f5);border-radius:13px;padding:0 8px;color:var(--linkx-ink,#1d2129);background:#fff;font:inherit;font-size:13px}
.title-input{display:block;height:44px;min-height:44px;padding:0 54px 0 12px;line-height:44px;overflow:visible}
.title-input :deep(.uni-input-wrapper),.title-input :deep(.uni-input-form),.title-input :deep(.uni-input-input){height:100%;min-height:44px;line-height:44px}
.field-count{position:absolute;right:14px;top:14px;z-index:1;height:44px;line-height:44px;pointer-events:none;color:var(--linkx-muted-soft);font-size:10px}
.primary-button,.secondary-button,.danger-button{min-height:42px;margin-top:12px;border:0;border-radius:13px;font-size:13px}
.live-id-entry .live-id-button{flex:none;width:68px;height:40px;min-height:40px;margin:0;padding:0;border-radius:12px;color:#fff;background:var(--linkx-blue);font-size:13px;line-height:40px}
.primary-button{color:#fff;background:var(--linkx-blue)}
.secondary-button{color:var(--linkx-blue);background:var(--linkx-blue-soft)}
.danger-button{color:var(--linkx-danger);background:var(--linkx-danger-soft)}
.primary-button[disabled],.danger-button[disabled],.secondary-button[disabled],.refresh-button[disabled]{opacity:.55}
.studio-card{display:flex;flex-direction:column;gap:0;padding:0;overflow:visible}
.studio-top{padding:18px 18px 14px}
.studio-panels{padding:0 18px 18px;display:flex;flex-direction:column;gap:12px}
.live-pill{padding:5px 9px;border-radius:999px;color:#b45309;background:var(--linkx-warning-soft);font-size:11px;font-weight:600}
.live-pill.is-live{color:#0f7a4a;background:#e8f8f0}
.live-pill.is-wait{color:#b45309;background:var(--linkx-warning-soft)}
.preview-stage{position:relative;margin-top:14px;overflow:hidden}
.preview-stage.is-camera-on{outline:3px solid #e11d48}
.preview-stage.is-camera-off{outline:3px solid #cbd5e1}
.local-video{position:relative;width:100%;aspect-ratio:16/9;height:auto;min-height:0;display:flex;align-items:center;justify-content:center;overflow:hidden;border-radius:16px;color:#93c5fd;background:#071428}
.local-video :deep(video),.guest-tile-video :deep(video){width:100%;height:100%;object-fit:cover}
.preview-stage>.screen-video{position:absolute;inset:0;width:100%;height:100%}
.screen-video :deep(video){position:absolute;inset:0;width:100% !important;height:100% !important;max-width:100%;max-height:100%;object-fit:contain !important;transform:none !important;background:transparent}
.local-video-placeholder{position:absolute;left:12px;right:12px;bottom:12px;z-index:2;display:flex;flex-direction:column;align-items:flex-start;gap:2px;padding:8px 10px;border-radius:10px;color:#fff;background:rgba(7,20,40,.72);font-size:13px;font-weight:700;text-align:left}
.local-video-placeholder small{color:#dbeafe;font-size:12px;font-weight:500}
.preview-label{position:absolute;left:12px;top:12px;z-index:4;padding:5px 9px;border-radius:8px;color:#fff;background:rgba(7,20,40,.75);font-size:12px;font-weight:700}
.preview-label.is-live{background:#e11d48}
.guest-tiles{position:absolute;top:10px;right:10px;bottom:10px;z-index:3;width:min(30%,200px);display:flex;flex-direction:column;gap:6px;overflow:auto}
.guest-tile{position:relative;flex:0 0 auto;width:100%;aspect-ratio:16/9;border-radius:8px;overflow:hidden;background:#071428;border:1px solid rgba(255,255,255,.28)}
.guest-tile-video{width:100%;height:100%}
.guest-tile-name{position:absolute;left:4px;right:4px;bottom:4px;z-index:1;padding:2px 4px;border-radius:4px;color:#fff;background:rgba(7,20,40,.72);font-size:11px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.preview-audio{position:absolute;left:12px;bottom:12px;z-index:4;max-width:62%;padding:4px 8px;border-radius:8px;color:#fff;background:rgba(7,20,40,.75);font-size:12px}
.broadcast-state{display:flex;align-items:center;flex-wrap:wrap;gap:8px;margin-top:10px;padding:10px 12px;border-radius:12px;font-size:13px;font-weight:700}
.broadcast-state.is-camera-on{color:#9f1239;background:#ffe4e6}
.broadcast-state.is-camera-off{color:#475569;background:#f1f5f9}
.broadcast-mic,.broadcast-screen{padding:3px 8px;border-radius:999px;font-size:12px;font-weight:700}
.broadcast-mic{color:#64748b;background:#e2e8f0}
.broadcast-mic.on{color:#065f46;background:#d1fae5}
.broadcast-screen{color:#1d4ed8;background:#dbeafe}
.studio-actions .media-toggle{display:inline-flex;align-items:center;justify-content:center;min-height:36px;margin-top:8px;padding:0 14px;border-radius:6px;border:1px solid #e5eaf1;background:#fff;color:#14213a;font-size:13px;font-weight:600;line-height:36px;text-align:center}
.media-toggle::after{border:0}
.media-camera.is-on{color:#9f1239;background:#ffe4e6;border-color:#fecdd3}
.media-mic.is-on{color:#065f46;background:#d1fae5;border-color:#a7f3d0}
.media-toggle[disabled]{opacity:.55}
.session-meta{display:flex;align-items:flex-end;justify-content:space-between;gap:10px;margin-top:10px}
.session-label,.session-title{display:block}
.session-label{color:var(--linkx-muted-soft);font-size:11px}
.session-title{margin-top:3px;color:var(--linkx-ink);font-size:13px;font-weight:600}
.session-viewers{flex:none;padding:4px 8px;border-radius:999px;color:#0f7a4a;background:#e8f8f0;font-size:12px;font-weight:600}
.virtual-row{display:flex;align-items:center;gap:8px;margin-top:12px}
.virtual-label{flex:none;color:var(--linkx-ink);font-size:13px;font-weight:600}
.virtual-input{flex:none;width:120px;height:36px;min-height:36px;margin:0;padding:0 10px;border-radius:10px;font-size:13px}
.virtual-row .virtual-save{flex:none;width:auto;min-height:36px;margin:0;padding:0 14px}
.session-id{color:var(--linkx-muted);font-family:var(--linkx-font-display);font-size:10px;cursor:pointer}
.resume-banner{margin-top:12px;padding:10px 12px;border-radius:12px;color:#9a5b12;background:var(--linkx-warning-soft);font-size:12px;line-height:18px}
.studio-actions{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:8px 10px;margin-top:4px}
.studio-actions button{min-width:0;width:100%;margin-top:8px}
.studio-actions .primary-button,.studio-actions .danger-button{grid-column:1/-1}
.studio-hint{display:block;margin-top:10px;color:var(--linkx-muted-soft);font-size:11px;line-height:17px}
.farm-push{display:flex;align-items:center;gap:8px;margin-top:12px;color:var(--linkx-text);font-size:14px;line-height:20px;cursor:pointer;user-select:none}
.farm-push.disabled{opacity:.55;cursor:default}
.farm-push-box{position:relative;width:16px;height:16px;flex:none;box-sizing:border-box;border:1px solid #c5d0de;border-radius:4px;background:#fff}
.farm-push-box.on{background:#165dff;border-color:#165dff}
.farm-push-box.on::after{content:'';position:absolute;left:4px;top:1px;width:5px;height:9px;border:solid #fff;border-width:0 2px 2px 0;transform:rotate(45deg)}
.moderation-card,.host-chat-card{padding:14px;border:1px solid var(--linkx-line);border-radius:16px;background:var(--linkx-paper-soft)}
.moderation-empty{margin-top:10px;padding:16px 0;color:var(--linkx-muted-soft);font-size:12px;text-align:center}
.moderation-row{display:flex;align-items:center;justify-content:space-between;gap:8px;flex-wrap:wrap;margin-top:10px;padding:10px 0 0;border-top:1px solid var(--linkx-line)}
.moderation-person{min-width:0;flex:1}
.moderation-name{display:block;color:var(--linkx-ink);font-size:13px;font-weight:600}
.moderation-status{display:block;margin-top:3px;color:var(--linkx-muted);font-size:11px}
.st-pending{color:#b45309}
.st-approved,.st-active{color:#0f7a4a}
.moderation-actions{display:flex;flex-wrap:wrap;gap:6px}
.moderation-row .secondary-button,.moderation-row .danger-button{min-height:32px;margin-top:0;padding:0 10px;font-size:12px}
.chat-heading{display:flex;align-items:flex-start;justify-content:space-between;gap:10px}
.chat-title{display:block;color:var(--linkx-ink);font-size:14px;font-weight:600}
.chat-subtitle{display:block;margin-top:3px;color:var(--linkx-muted);font-size:11px}
.chat-count{min-width:24px;padding:4px 7px;border-radius:999px;color:var(--linkx-blue);background:#fff;font-size:11px;text-align:center}
.chat-list{height:200px;margin-top:10px;padding:2px}
.chat-empty{padding:56px 8px;color:var(--linkx-muted-soft);font-size:12px;text-align:center}
.chat-row{display:flex;align-items:flex-start;gap:8px;margin:8px 0}
.chat-row.mine{flex-direction:row-reverse}
.chat-avatar{width:28px;height:28px;flex:none;display:flex;align-items:center;justify-content:center;border-radius:10px;color:var(--linkx-blue);background:#fff;font-size:12px;font-weight:600}
.chat-bubble{max-width:78%;padding:7px 9px;border-radius:12px 12px 12px 4px;background:#fff}
.chat-row.mine .chat-bubble{border-radius:12px 12px 4px 12px;background:var(--linkx-blue-soft)}
.chat-author,.chat-text,.chat-time{display:block}
.chat-author{color:var(--linkx-muted);font-size:10px}
.chat-text{margin-top:3px;color:var(--linkx-ink);font-size:12px;line-height:18px;word-break:break-word}
.chat-time{margin-top:3px;color:var(--linkx-muted-soft);font-size:9px}
.chat-composer{display:flex;gap:8px;margin-top:10px}
.chat-input{flex:1;height:38px;padding:0 11px;border-radius:11px;font-size:12px}
.chat-send{min-width:62px;height:38px;margin:0;padding:0;border:0;border-radius:11px;color:#fff;background:var(--linkx-blue);font-size:12px}
.chat-send[disabled]{opacity:.5}
@media (max-width:640px){
  .hero-title{font-size:22px}
  .studio-actions{grid-template-columns:1fr}
  .studio-actions .danger-button{grid-column:1}
}
@media (min-width:960px){
  .live-content{width:min(1440px,calc(100% - 48px));max-width:none;margin:0 auto;padding:24px 0 48px;display:grid;grid-template-columns:minmax(0,1.2fr) minmax(430px,.9fr);grid-template-areas:"hero hero" "browse studio";align-items:start;gap:20px}
  .live-hero{grid-area:hero;padding:24px 32px}
  .browse-card{grid-area:browse}
  .permission-card,.studio-card,.state-card{grid-area:studio}
  .studio-card,.permission-card{position:sticky;top:16px;max-height:calc(100dvh - 96px)}
  .studio-card{overflow:hidden}
  .studio-top{flex:none}
  .studio-panels{flex:1;min-height:0;overflow:auto}
  .local-video{height:clamp(168px,20vw,240px);min-height:0}
  .studio-actions{grid-template-columns:repeat(2,minmax(0,1fr));gap:8px 10px}
  .live-id-button{width:auto;padding:0 18px}
  .host-chat-card .chat-list{height:180px}
}
@media (min-width:1280px){
  .live-content{grid-template-columns:minmax(0,1.25fr) minmax(460px,.8fr);gap:24px}
}
.live-center.desktop-live-studio{height:100%;min-height:0;flex:1;background:#f7f9fc;overflow:hidden;font-family:var(--linkx-font-sans)}.desktop-live-studio .live-content{padding:20px;gap:16px}.desktop-live-studio .live-scroll :deep(.uni-scroll-view-content){padding-bottom:0}.desktop-live-studio .studio-card,.desktop-live-studio .permission-card,.desktop-live-studio .state-card{padding:20px;border-radius:10px;box-shadow:none}.desktop-live-studio .studio-card{display:grid;grid-template-columns:minmax(0,1fr) 320px;gap:20px;max-width:none}.desktop-live-studio .studio-top{min-width:0}.desktop-live-studio .studio-panels{display:flex;flex-direction:column;gap:16px;min-width:0}.desktop-live-studio .preview-stage{width:100%;aspect-ratio:16/9;height:auto;min-height:0;border-radius:8px;margin:18px 0;background:#101c2e}.desktop-live-studio .local-video{height:100%;min-height:0;aspect-ratio:auto}.desktop-live-studio .local-video-placeholder{font-size:15px;line-height:1.7}.desktop-live-studio .local-video-placeholder small{font-size:12px}.desktop-live-studio .studio-actions{display:flex;flex-wrap:wrap;gap:8px;margin-top:18px}.desktop-live-studio .studio-actions button{flex:initial;width:auto;height:36px;min-height:36px;line-height:36px;padding:0 14px;border-radius:6px;font-size:13px}.desktop-live-studio .title-field{max-width:none}.desktop-live-studio .title-input{height:42px;border-radius:7px;font-size:14px}.desktop-live-studio .resume-banner{border-radius:6px;font-size:13px;padding:12px;line-height:1.7}.desktop-live-studio .studio-hint{font-size:12px;line-height:1.7}.desktop-live-studio .moderation-card,.desktop-live-studio .host-chat-card{padding:14px;border-radius:8px;border:1px solid #e5eaf1;box-shadow:none;background:#fff}.desktop-live-studio .moderation-card{max-height:34vh;overflow:auto}.desktop-live-studio .host-chat-card{flex:1;display:flex;flex-direction:column;min-height:300px}.desktop-live-studio .chat-list{height:32vh;min-height:180px}.desktop-live-studio .chat-text{font-size:13px;line-height:1.7}.desktop-live-studio .chat-avatar{width:28px;height:28px;flex:none}.desktop-live-studio .moderation-actions button{height:30px;min-height:30px;line-height:30px;font-size:12px;padding:0 10px}.desktop-device-row{display:flex;flex-wrap:wrap;gap:12px;align-items:flex-end;margin-top:16px}.desktop-device-row label{display:flex;flex-direction:column;gap:6px;flex:1;font-size:12px;color:#65758b;min-width:130px}.desktop-device-row select{height:36px;padding:6px 10px;max-width:260px;border:1px solid #d8e1ee;border-radius:6px;font:inherit;color:#14213a;background:#fff}.desktop-device-row button{height:36px;line-height:36px;padding:0 12px;border:1px solid #e5eaf1;border-radius:6px;font-size:12px;background:#fff;margin:0}@media(max-width:1050px){.desktop-live-studio .studio-card{grid-template-columns:minmax(0,1fr) 280px;gap:14px;padding:14px}.desktop-live-studio .live-content{padding:12px}.desktop-device-row select{max-width:180px}}
.desktop-live-applications{padding:12px 16px;border:1px solid #e5eaf1;border-radius:8px;background:#fff;color:#14213a;font-size:13px}.desktop-live-applications summary{cursor:pointer;line-height:1.7}.desktop-live-applications ul{list-style:none;padding:0;max-height:240px;overflow:auto}.desktop-live-applications li{padding:12px 0;border-bottom:1px solid #e5eaf1}.desktop-live-applications time{float:right;color:#65758b;font-size:12px}.desktop-live-applications p{line-height:1.7;white-space:pre-wrap;overflow-wrap:anywhere;color:#65758b}.desktop-live-applications button{display:inline-block;margin:10px 10px 0 0;padding:6px 12px;font:inherit;line-height:1.5;min-height:30px;border:1px solid #e5eaf1;border-radius:6px;background:#fff;color:#165dff}.desktop-live-applications small{color:#a43543}
</style>
<style scoped>
.desktop-live-studio .live-content {
  display: flex;
  flex-direction: column;
  width: 100%;
  min-width: 0;
  margin: 0;
  box-sizing: border-box;
  grid-template-columns: none;
  grid-template-areas: none;
}
.desktop-live-studio .studio-card,
.desktop-live-studio .permission-card,
.desktop-live-studio .state-card {
  grid-area: auto;
  position: static;
  width: 100%;
  min-width: 0;
  max-height: none;
  box-sizing: border-box;
}
.desktop-live-studio .studio-card { grid-template-columns: minmax(0, 1fr); overflow: visible; }
.desktop-live-studio .studio-card.has-live-session { grid-template-columns: minmax(0, 1fr) 320px; }
.desktop-live-studio .studio-top,
.desktop-live-studio .studio-panels { padding: 0; min-width: 0; }
.desktop-live-studio .studio-panels { max-height: none; overflow: visible; }
.desktop-live-studio .studio-heading > view { min-width: 0; }
.desktop-live-studio .studio-heading > :first-child { min-width: 0; }
.desktop-live-studio .live-pill { flex: none; white-space: nowrap; }
.desktop-live-studio .session-meta { flex-wrap: wrap; }
.desktop-live-studio .session-meta > :first-child { min-width: 0; }
.desktop-live-studio .session-title,
.desktop-live-studio .session-id { overflow-wrap: anywhere; }
.desktop-live-studio .studio-actions button,
.desktop-live-studio .desktop-device-row button { flex-shrink: 0; white-space: nowrap; }
.desktop-live-studio .studio-actions button { margin-top: 0; }
.desktop-live-studio .studio-actions .media-toggle { flex: 0 0 auto; width: auto; height: 36px; min-height: 36px; margin-top: 0; padding: 0 14px; border-radius: 6px; line-height: 36px; text-align: center; white-space: nowrap; }
.desktop-live-studio .studio-actions .secondary-button,
.desktop-live-studio .studio-actions .danger-button { border: 1px solid #e5eaf1; background: #fff; font-weight: 600; }
.desktop-live-studio .studio-actions .secondary-button { color: #165dff; }
.desktop-live-studio .studio-actions .danger-button { color: #e11d48; border-color: #fecdd3; background: #fff; }
@media (max-width: 1050px) {
  .desktop-live-studio .studio-card.has-live-session { grid-template-columns: minmax(0, 1fr) 280px; }
}
@media (max-width: 800px) {
  .desktop-live-studio .studio-card.has-live-session { grid-template-columns: minmax(0, 1fr); }
}
.desktop-host-discussion{flex:1;min-height:340px;height:48vh}
.program-player{display:flex;flex-direction:column;gap:8px;margin-top:12px;padding-top:12px;border-top:1px solid var(--linkx-line)}
.program-row{display:flex;flex-wrap:wrap;align-items:center;gap:8px}
.program-row button{height:36px;padding:0 14px;border:1px solid #e5eaf1;border-radius:6px;background:#fff;color:#165dff;font-size:13px;font-weight:600}
.program-row button[disabled]{opacity:.55}
.program-name,.program-clock{color:#5b6b82;font-size:13px}
.program-name{min-width:0;overflow-wrap:anywhere}
.program-range{width:140px;accent-color:#165dff}
.program-volume{display:inline-flex;align-items:center;gap:6px;color:#5b6b82;font-size:13px}
</style>
