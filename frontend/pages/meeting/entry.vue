<template>
  <view class="page" :style="{ '--meeting-status-bar-height': statusBarHeight + 'px' }">
    <view class="status-bar" :style="{ height: statusBarHeight + 'px' }"></view>
    <view class="topbar">
      <view class="back-btn" @click="goBack"><image class="icon-18" src="/static/meeting-icons/chevron-left.png" mode="aspectFit" /></view>
      <view class="hero">
        <text class="brand">LINKX MEETING</text>
        <text class="title">会议</text>
        <text class="sub">安全、简单的多人会议</text>
      </view>
    </view>

    <view class="quick-actions">
      <view v-if="canStart" class="action-card primary-card" @click="quickStart">
        <view class="icon-well primary-well"><image class="icon-24 invert" src="/static/meeting-icons/video.png" mode="aspectFit" /></view>
        <view class="action-copy">
          <text class="action-title">快速会议</text>
          <text class="action-hint">立即开始，使用系统默认配置</text>
        </view>
      </view>
      <view v-if="canJoin" class="action-card" @click="openJoin">
        <view class="icon-well"><image class="icon-20" src="/static/meeting-icons/door.png" mode="aspectFit" /></view>
        <text class="action-title">加入会议</text>
        <text class="action-hint">输入会议号加入</text>
      </view>
      <view v-if="canSchedule" class="action-card" @click="openSchedule">
        <view class="icon-well"><image class="icon-20" src="/static/meeting-icons/calendar.png" mode="aspectFit" /></view>
        <text class="action-title">预约会议</text>
        <text class="action-hint">安排开始时间，提前分享</text>
      </view>
      <view v-if="showApplyEntry" class="action-card apply-card" @click="openApply">
        <view class="icon-well"><image class="icon-20" src="/static/meeting-icons/shield.png" mode="aspectFit" /></view>
        <text class="action-title">开通会议功能</text>
        <text class="action-hint">申请开会、入会或预约权限</text>
      </view>
    </view>

    <view class="section-head">
      <text>我的会议</text>
      <text class="section-link">{{ displayedMeetings.length }} 条记录</text>
    </view>
    <view class="tabs">
      <view :class="['tab-btn', { active: tab === 'rooms' }]" @click="switchTab('rooms')">
        <text class="tab-label">我开的房间</text>
        <text v-if="tabCountText('rooms')" class="tab-count">{{ tabCountText('rooms') }}</text>
      </view>
      <view :class="['tab-btn', { active: tab === 'history' }]" @click="switchTab('history')">
        <text class="tab-label">历史会议</text>
        <text v-if="tabCountText('history')" class="tab-count">{{ tabCountText('history') }}</text>
      </view>
      <view :class="['tab-btn', { active: tab === 'applies' }]" @click="switchTab('applies')">
        <text class="tab-label">开通记录</text>
      </view>
    </view>

    <scroll-view scroll-y class="room-list" @scrolltolower="loadMore">
      <view v-if="tab==='applies' && applies.length" class="list-card">
        <view v-for="(item, index) in applies" :key="item.id" :class="['room-item', { last: index === applies.length - 1 }]">
          <view class="room-main">
            <view class="room-topline">
              <text class="room-title">{{ applyCaps(item) }}</text>
              <text :class="['room-status', 'status-apply-' + item.status]">{{ applyStatusName(item.status) }}</text>
            </view>
            <text class="room-meta">{{ item.description || '—' }}</text>
            <view class="room-time-grid">
              <text>提交 {{ format(item.created_at) || '—' }}</text>
              <text>审核 {{ format(item.reviewed_at) || '待处理' }}</text>
            </view>
            <text v-if="item.admin_remark" class="room-meta">备注 {{ item.admin_remark }}</text>
          </view>
        </view>
      </view>
      <view v-else-if="tab!=='applies' && displayedMeetings.length" class="list-card">
        <view v-for="(item, index) in displayedMeetings" :key="item.id" :class="['room-item', { last: index === displayedMeetings.length - 1 }]">
          <view class="room-main">
            <view class="room-topline">
              <text class="room-title">{{ item.title || '未命名会议' }}</text>
              <text :class="['room-status', 'status-' + item.status]">{{ statusName(item.status) }}</text>
            </view>
            <text class="room-meta">会议号 {{ formatMeetingNumber(item.meeting_code) }} · {{ modeName(item.created_mode) }}</text>
            <view class="room-time-grid">
              <text>预约 {{ format(item.scheduled_start_at) || '—' }}</text>
              <text>开始 {{ format(item.started_at) || '—' }}</text>
              <text>结束 {{ format(item.ended_at) || '—' }}</text>
              <text>时长 {{ durationText(item) }}</text>
            </view>
            <view class="room-links">
              <text v-if="item.status === 'scheduled'" class="room-link" @click="open(item)">进入会议</text>
              <text v-if="item.status === 'scheduled' && tab === 'rooms'" class="room-link muted" @click="cancelRoom(item)">取消</text>
              <text v-if="['active', 'created'].includes(item.status)" class="room-link" @click="open(item)">进入会议</text>
              <text v-if="['ended', 'cancelled', 'expired'].includes(item.status)" class="room-link" @click="quickStart">再开一次</text>
              <text v-if="item.meeting_code" class="room-link" @click="shareMeeting(item)">分享给好友/群</text>
            </view>
          </view>
          <view class="copy-btn" @click.stop="copyMeetingCode(item.meeting_code)">
            <image class="icon-16" src="/static/meeting-icons/copy.png" mode="aspectFit" />
          </view>
        </view>
      </view>
      <view v-if="loadingMore[tab]" class="empty">加载中…</view>
      <view v-else-if="tab==='applies' && !displayedMeetings.length" class="empty-card">
        <text class="empty">还没有开通申请</text>
        <text v-if="showApplyEntry" class="room-link" @click="openApply">去申请开通</text>
      </view>
      <view v-else-if="!displayedMeetings.length" class="empty-card">
        <text class="empty">还没有会议记录</text>
        <text v-if="canStart" class="room-link" @click="quickStart">开一场快速会议</text>
      </view>
      <view v-else-if="!hasMore" class="empty">没有更多了</view>
    </scroll-view>

    <view v-if="showJoin" class="subpage" :style="{ '--meeting-status-bar-height': statusBarHeight + 'px' }">
      <view class="status-bar" :style="{ height: statusBarHeight + 'px' }"></view>
      <view class="topbar">
        <view class="back-btn" @click="showJoin=false"><image class="icon-18" src="/static/meeting-icons/chevron-left.png" mode="aspectFit" /></view>
        <view class="hero">
          <text class="title">加入会议</text>
          <text class="sub">输入 9 位会议号</text>
        </view>
      </view>
      <text class="field-label">会议号</text>
      <input
        :value="code"
        class="input"
        type="text"
        inputmode="numeric"
        maxlength="9"
        placeholder="输入 6-9 位会议号，可粘贴"
        @input="onJoinCodeInput"
      />
      <text class="code-count">{{ code.length }}/9{{ code ? ' · ' + formatMeetingNumber(code) : '' }}</text>
      <input v-model="displayName" class="input" maxlength="80" placeholder="您在会议中的名称" />
      <input v-model="password" class="input" password placeholder="会议密码（如有）" />
      <button class="primary-btn" :disabled="loading || code.length < 6" @click="join">加入会议</button>
    </view>

    <view v-if="showQuick" class="subpage" :style="{ '--meeting-status-bar-height': statusBarHeight + 'px' }">
      <view class="status-bar" :style="{ height: statusBarHeight + 'px' }"></view>
      <view class="topbar">
        <view class="back-btn" @click="showQuick=false"><image class="icon-18" src="/static/meeting-icons/chevron-left.png" mode="aspectFit" /></view>
        <view class="hero">
          <text class="title">快速会议</text>
          <text class="sub">设置主题和入会密码后开始</text>
        </view>
      </view>
      <text class="field-label">会议主题</text>
      <input v-model="quickForm.title" class="input" maxlength="120" placeholder="例如：项目沟通会" />
      <text class="field-label">入会密码</text>
      <input v-model="quickForm.password" class="input" password maxlength="64" placeholder="可选，设置后入会需要验证" />
      <view class="hint-card">
        <text class="hint-title">创建后即可分享</text>
        <text class="hint-copy">会议主题、会议号和入会密码会随邀请一起发送给好友或群组。</text>
      </view>
      <button class="primary-btn" :disabled="loading || !quickForm.title.trim()" @click="createQuick">开始会议</button>
    </view>

    <view v-if="showSchedule" class="subpage" :style="{ '--meeting-status-bar-height': statusBarHeight + 'px' }">
      <view class="status-bar" :style="{ height: statusBarHeight + 'px' }"></view>
      <view class="topbar">
        <view class="back-btn" @click="showSchedule=false"><image class="icon-18" src="/static/meeting-icons/chevron-left.png" mode="aspectFit" /></view>
        <view class="hero">
          <text class="title">预约会议</text>
          <text class="sub">安排开始时间，提前分享</text>
        </view>
      </view>
      <text class="field-label">会议主题</text>
      <input v-model="scheduleForm.title" class="input" maxlength="40" placeholder="例如：周会 / 设计走查" />
      <text class="field-label">开始日期</text>
      <picker mode="date" :start="minScheduleDate" :value="scheduleDate" @change="onScheduleDate">
        <view class="input picker-value">{{ scheduleDate || '请选择日期' }}</view>
      </picker>
      <text class="field-label">开始时间</text>
      <picker mode="time" :value="scheduleTime" @change="onScheduleTime">
        <view class="input picker-value">{{ scheduleTime || '请选择时间' }}</view>
      </picker>
      <view class="hint-card">
        <text class="hint-title">时长与人数</text>
        <text class="hint-copy">按授权配置：{{ defaults.max_participants }} 人，{{ defaults.duration_minutes }} 分钟，无需手动填写。</text>
      </view>
      <input v-model="scheduleForm.password" class="input" password placeholder="会议密码（可选）" />
      <view class="hint-card">
        <text class="hint-title">创建后将分配会议号</text>
        <text class="hint-copy">预约不会立刻占用摄像头。到点后从「我的会议」进入即可。</text>
      </view>
      <button class="primary-btn" :disabled="loading" @click="schedule">创建预约</button>
    </view>

    <view v-if="showApply" class="subpage" :style="{ '--meeting-status-bar-height': statusBarHeight + 'px' }">
      <view class="status-bar" :style="{ height: statusBarHeight + 'px' }"></view>
      <view class="topbar">
        <view class="back-btn" @click="showApply=false"><image class="icon-18" src="/static/meeting-icons/chevron-left.png" mode="aspectFit" /></view>
        <view class="hero">
          <text class="title">开通会议功能</text>
          <text class="sub">选择需要开通的能力并填写说明</text>
        </view>
      </view>
      <view class="perm-list">
        <view v-for="item in applyOptions" :key="item.key" class="perm-row" :class="{ locked: item.owned }" @click="toggleApplyWant(item)">
          <view class="perm-check" :class="{ on: applyForm[item.key] || item.owned }"><text v-if="applyForm[item.key] || item.owned">✓</text></view>
          <view class="perm-copy">
            <text class="perm-name">{{ item.name }}</text>
            <text class="perm-hint">{{ item.owned ? '已开通，不可取消' : item.hint }}</text>
          </view>
        </view>
      </view>
      <text class="field-label">申请描述</text>
      <textarea v-model="applyForm.description" class="textarea" maxlength="500" placeholder="说明使用场景，便于后台审核" />
      <button class="primary-btn" :disabled="loading || !canSubmitApply" @click="submitApply">提交申请</button>
    </view>
  </view>
</template>
<script setup>
import { computed, onMounted, onUnmounted, reactive, ref } from 'vue'
import { applyMeetingPermission, cancelScheduledMeeting, createMeeting, ensureJoinableMeeting, getMeetingConfig, getMeetingPermissionApplications, getMeetingRecords, getMeetingStatus, getMyMeetingRooms, joinMeeting, scheduleMeeting } from '@/api/meeting.js'
import { createCustomMessage, getOneConversation, sendMessage as sdkSendMessage } from '@/composables/useIMSDK.js'
import { SessionType, CustomType } from '@/config/constants.js'
import { getIMUserID, getUserInfo } from '@/utils/storage.js'
import realtime from '@/services/system-realtime.js'
const profile=getUserInfo()||{}; const code=ref(''); const password=ref(''); const displayName=ref(String(profile.nickname||profile.username||'')); const loading=ref(false); const loadingMore=reactive({rooms:false,history:false}); const showJoin=ref(false); const showQuick=ref(false); const showSchedule=ref(false); const tab=ref('rooms'); const rooms=ref([]); const history=ref([]); const pages=reactive({rooms:1,history:1}); const more=reactive({rooms:true,history:true}); const totals=reactive({rooms:null,history:null}); const permissions=reactive({can_start:false,can_schedule:false,can_join:false}); const defaults=reactive({max_participants:20,duration_minutes:120,allow_schedule:true,allow_quick:true,allow_join:true}); const quickForm=reactive({title:'',password:''}); const scheduleForm=reactive({title:'',start:'',password:''}); const scheduleDate=ref(''); const scheduleTime=ref(''); const showApply=ref(false); const applies=ref([]); const appliesLoaded=ref(false); const applyForm=reactive({want_start:false,want_join:false,want_schedule:false,description:''}); let realtimeUnsubscribe=null
const enabledFlag=v=>v===true||v===1||String(v)==='1'; const canStart=computed(()=>enabledFlag(permissions.can_start)); const canJoin=computed(()=>enabledFlag(permissions.can_join)); const canSchedule=computed(()=>enabledFlag(permissions.can_schedule)); const displayedMeetings=computed(()=>tab.value==='rooms'?rooms.value:history.value); const hasMore=computed(()=>tab.value==='applies'?false:more[tab.value])
const applyOptions=computed(()=>[
  { key:'want_start', name:'开会', hint:'发起快速会议', owned:canStart.value },
  { key:'want_join', name:'入会', hint:'通过会议号加入', owned:canJoin.value },
  { key:'want_schedule', name:'预约', hint:'创建预约会议', owned:canSchedule.value },
])
const hasPendingApply=computed(()=>applies.value.some(item=>String(item?.status||'').toLowerCase()==='pending'))
const hasAllMeetingPermissions=computed(()=>canStart.value&&canJoin.value&&canSchedule.value)
const showApplyEntry=computed(()=>appliesLoaded.value&&!hasPendingApply.value&&!hasAllMeetingPermissions.value)
const canSubmitApply=computed(()=>applyOptions.value.some(item=>!item.owned && applyForm[item.key]) && String(applyForm.description||'').trim())
const minScheduleDate=computed(()=>{ const d=new Date(); return `${d.getFullYear()}-${pad(d.getMonth()+1)}-${pad(d.getDate())}` })
const statusBarHeight = getMeetingStatusBarHeight()
function getMeetingStatusBarHeight() {
  try {
    const systemInfo = uni.getSystemInfoSync()
    const height = Number(systemInfo?.statusBarHeight || systemInfo?.safeArea?.top || 0)
    if (height > 0) return height
  } catch {}
  // #ifdef APP-PLUS
  return 24
  // #endif
  return 0
}
function formatMeetingNumber(value) {
  const digits = String(value || '').replace(/\D/g, '')
  return digits.replace(/(\d{3})(?=\d)/g, '$1 ').trim()
}
function copyMeetingCode(value) {
  const digits = String(value || '').replace(/\D/g, '')
  if (!digits) return
  uni.setClipboardData({ data: digits, success: () => uni.showToast({ title: '会议号已复制', icon: 'none' }) })
}
function meetingInviteText(item, extra = {}) {
  const topic = item.title || 'LINKX 会议'
  const start = format(extra.started_at || item.started_at || item.scheduled_start_at)
  const end = format(extra.expires_at || extra.ended_at || item.expires_at || item.ended_at)
  const time = start && end ? `${start} - ${end}` : (start || end || '—')
  return `邀请你加入 LINKX 会议\n会议主题：${topic}\n会议时间：${time}\n会议号：${item.meeting_code}`
}
function shareMeeting(item) {
  if (!item?.meeting_code) return
  uni.navigateTo({
    url: '/pages/common/contactChoose/index?mode=forward',
    events: {
      onChoose: async ({ selected = [] } = {}) => {
        if (!selected.length) return
        uni.showLoading({ title: '正在分享', mask: true })
        let sent = 0
        const payload = {
          protocol: 'linkx.meeting.invite.v1',
          customType: CustomType.MeetingInvite,
          meeting_id: String(item.meeting_id || item.id || ''),
          meeting_code: String(item.meeting_code),
          title: item.title || 'LINKX 会议',
          expires_at: item.expires_at || item.ended_at || '',
          started_at: item.started_at || item.scheduled_start_at || '',
          meeting_type: 'video',
        }
        try {
          const status = await getMeetingStatus(item.meeting_code)
          const data = status?.data || status || {}
          payload.expires_at = data.expires_at || payload.expires_at
          payload.started_at = data.started_at || payload.started_at
          payload.meeting_password = data.meeting_password || data.password || item.meeting_password || item.password || ''
        } catch {
          payload.meeting_password = item.meeting_password || item.password || ''
        }
        const text = meetingInviteText(item, payload)
        for (const target of selected) {
          const targetID = target.targetID || target.groupID || target.friendUserID || target.userID
          if (!targetID) continue
          const isGroup = target.targetType === 'group' || Boolean(target.groupID)
          try {
            const sessionType = isGroup ? SessionType.Group : SessionType.Single
            await getOneConversation({ sourceID: targetID, sessionType })
            const message = await createCustomMessage(JSON.stringify(payload), payload.protocol, text)
            await sdkSendMessage({
              recvID: isGroup ? '' : targetID,
              groupID: isGroup ? targetID : '',
              message,
              offlinePushInfo: {
                title: '会议邀请',
                desc: `${payload.title} · 会议号 ${payload.meeting_code}`,
                iOSPushSound: 'linkx-message.wav',
                ex: JSON.stringify({ meeting_id: payload.meeting_id, meeting_code: payload.meeting_code, conversationType: sessionType }),
              },
            })
            sent += 1
          } catch (error) {
            console.warn('[Meeting] share failed:', { targetID, error })
          }
        }
        uni.hideLoading()
        uni.showToast({ title: sent ? `已分享给 ${sent} 个会话` : '分享失败', icon: sent ? 'success' : 'none' })
      },
    },
  })
}
function openJoin() { if(!canJoin.value) return uni.showToast({title:'暂无入会权限，请先申请开通',icon:'none'}); showJoin.value = true }
function quickStart() {
  if(!canStart.value) return uni.showToast({title:'暂无开会权限，请先申请开通',icon:'none'})
  if(loading.value) return
  quickForm.title = '快速会议'
  quickForm.password = ''
  showQuick.value = true
}
function openApply() {
  if (!showApplyEntry.value) return
  applyForm.want_start = canStart.value
  applyForm.want_join = canJoin.value
  applyForm.want_schedule = canSchedule.value
  applyForm.description = ''
  showApply.value = true
}
function toggleApplyWant(item) {
  if (item.owned) return
  applyForm[item.key] = !applyForm[item.key]
}
function applyCaps(item) {
  const names = []
  if (Number(item.want_start)) names.push('开会')
  if (Number(item.want_join)) names.push('入会')
  if (Number(item.want_schedule)) names.push('预约')
  return names.join('、') || '会议权限'
}
function applyStatusName(status) { return ({ pending:'待审核', approved:'已通过', rejected:'已拒绝' })[status] || status }
function onScheduleDate(event) { scheduleDate.value = String(event?.detail?.value || '') }
function onScheduleTime(event) { scheduleTime.value = String(event?.detail?.value || '').slice(0, 5) }
function onJoinCodeInput(event) {
  code.value = String(event?.detail?.value ?? code.value ?? '').replace(/\D/g, '').slice(0, 9)
}
function goBack(){const pages=getCurrentPages();if(pages.length>1)uni.navigateBack();else uni.switchTab({url:'/pages/conversation/list/index'})}
function tabCountText(kind){return totals[kind]===null||totals[kind]===undefined?'':String(totals[kind])}
function modeName(v){return v==='scheduled'?'预约会议':'快速会议'} function statusName(v){return({scheduled:'待开始',created:'未开始',active:'进行中',ended:'已结束',cancelled:'已取消',expired:'已过期'}[v]||v||'未知')} function format(v){return v?String(v).replace('T',' ').slice(0,16):''} function pad(v){return String(v).padStart(2,'0')} function localDateTime(value){const d=value instanceof Date?value:new Date(value);if(Number.isNaN(d.getTime()))return '';return `${d.getFullYear()}-${pad(d.getMonth()+1)}-${pad(d.getDate())} ${pad(d.getHours())}:${pad(d.getMinutes())}`} function normalizeScheduleStart(){const raw=String(scheduleForm.start||'').trim().replace('T',' ');const match=raw.match(/^(\d{4})[-/](\d{1,2})[-/](\d{1,2})\s+(\d{1,2}):(\d{2})/);if(match)scheduleForm.start=`${match[1]}-${pad(match[2])}-${pad(match[3])} ${pad(match[4])}:${match[5]}`} function durationText(i){const s=i.started_at&&new Date(String(i.started_at).replace(' ','T')),e=i.ended_at&&new Date(String(i.ended_at).replace(' ','T'));const m=s&&e&&!Number.isNaN(s)&&!Number.isNaN(e)?Math.max(0,Math.round((e-s)/60000)):Number(i.effective_duration_minutes||i.scheduled_duration_minutes||0);return m?`${m} 分钟`:'—'}
async function open(i,name='',verify=true,meetingPassword=''){const x=i?.data||i;if(!x?.meeting_code)return;if(verify){try{await ensureJoinableMeeting(x.meeting_code)}catch(error){uni.showToast({title:error?.message||'会议已结束或不存在',icon:'none'});await loadPage(tab.value,true);return}}uni.navigateTo({url:`/pages/meeting/room?meeting_code=${encodeURIComponent(x.meeting_code)}&meeting_id=${encodeURIComponent(x.meeting_id||x.id||'')}&title=${encodeURIComponent(x.title||'')}&display_name=${encodeURIComponent(name||'')}&meeting_password=${encodeURIComponent(meetingPassword||'')}`})}
function unwrap(response){return response?.data?.data||response?.data?.items||response?.data||response?.items||[]} async function loadPage(kind,reset=false){if(reset){pages[kind]=1;more[kind]=true;totals[kind]=null;if(kind==='rooms')rooms.value=[];else history.value=[]}if(!more[kind]||loadingMore[kind])return;loadingMore[kind]=true;try{const response=kind==='rooms'?await getMyMeetingRooms({page:pages[kind],page_size:20}):await getMeetingRecords({page:pages[kind],page_size:20});const rows=unwrap(response);const target=kind==='rooms'?rooms:history;const ids=new Set(target.value.map(item=>String(item.id)));target.value.push(...rows.filter(item=>!ids.has(String(item.id))));const meta=response?.data||response;const last=Number(meta?.last_page||meta?.lastPage||0);const totalRaw=meta?.total;const total=Number(totalRaw);if(totalRaw!==undefined&&totalRaw!==null&&Number.isFinite(total))totals[kind]=total;if(!rows.length||(last&&pages[kind]>=last)||(Number.isFinite(total)&&total>0&&target.value.length>=total)||rows.length<20)more[kind]=false;else pages[kind]+=1}catch(error){console.warn('[Meeting] list load failed:',error);if(!((kind==='rooms'?rooms:history).value.length))uni.showToast({title:'会议列表加载失败，请重试',icon:'none'})}finally{loadingMore[kind]=false}} async function loadConfig(){try{const r=await getMeetingConfig();const c=r?.data||r;Object.assign(defaults,{...(c?.defaults||{})});Object.assign(permissions,c?.permissions||{})}catch{}} function switchTab(next){tab.value=next;if(next==='applies'){if(!applies.value.length)void loadApplies();return}if(!(next==='rooms'?rooms.value:history.value).length)void loadPage(next,true)} function loadMore(){if(tab.value!=='applies')void loadPage(tab.value)}
async function loadApplies(){try{const response=await getMeetingPermissionApplications({page:1,page_size:50});applies.value=unwrap(response);appliesLoaded.value=true}catch(error){console.warn('[Meeting] apply list failed:',error)}}
async function load(){await loadConfig();await Promise.all([loadPage('rooms',true),loadPage('history',true),loadApplies()])} async function createQuick(){const title=String(quickForm.title||'').trim();const meetingPassword=String(quickForm.password||'').trim();if(!title)return uni.showToast({title:'请输入会议主题',icon:'none'});if(meetingPassword.length>64)return uni.showToast({title:'入会密码不能超过64位',icon:'none'});if(!canStart.value)return uni.showToast({title:'暂无开会权限，请先申请开通',icon:'none'});if(loading.value)return;loading.value=true;try{const meeting=await createMeeting({title,password:meetingPassword});showQuick.value=false;open(meeting,'',false,meetingPassword)}catch(error){uni.showToast({title:error?.message||'创建会议失败',icon:'none'})}finally{loading.value=false}} async function join(){if(!/^\d{6,9}$/.test(code.value))return uni.showToast({title:'请输入正确的会议号',icon:'none'});if(!displayName.value.trim())return uni.showToast({title:'请输入您在会议中的名称',icon:'none'});loading.value=true;try{await ensureJoinableMeeting(code.value);open(await joinMeeting({meeting_code:code.value,password:password.value,display_name:displayName.value.trim()},{silent:true}),displayName.value.trim(),false,password.value);showJoin.value=false}catch(error){uni.showToast({title:error?.message||'加入会议失败',icon:'none'})}finally{loading.value=false}} function openSchedule(){if(!canSchedule.value)return uni.showToast({title:'预约会议当前未开放',icon:'none'});const soon=new Date(Date.now()+1800000);scheduleDate.value=`${soon.getFullYear()}-${pad(soon.getMonth()+1)}-${pad(soon.getDate())}`;scheduleTime.value=`${pad(soon.getHours())}:${pad(soon.getMinutes())}`;scheduleForm.start=`${scheduleDate.value} ${scheduleTime.value}`;showSchedule.value=true} async function schedule(){scheduleForm.start=`${scheduleDate.value} ${scheduleTime.value}`;const match=String(scheduleForm.start).match(/^(\d{4})-(\d{2})-(\d{2}) (\d{2}):(\d{2})$/);const startMs=match?new Date(`${scheduleForm.start.replace(' ','T')}:00`).getTime():NaN;if(!match||!Number.isFinite(startMs)||startMs<=Date.now())return uni.showToast({title:'请选择有效的开始时间',icon:'none'});loading.value=true;try{await scheduleMeeting({title:scheduleForm.title,scheduled_start_at:scheduleForm.start,password:scheduleForm.password});showSchedule.value=false;await loadPage('rooms',true)}catch(error){uni.showToast({title:error?.message||'预约失败',icon:'none'})}finally{loading.value=false}}
async function submitApply(){if(!canSubmitApply.value)return uni.showToast({title:'请勾选未开通的能力并填写描述',icon:'none'});loading.value=true;try{await applyMeetingPermission({want_start:applyForm.want_start&&!canStart.value?1:0,want_join:applyForm.want_join&&!canJoin.value?1:0,want_schedule:applyForm.want_schedule&&!canSchedule.value?1:0,description:String(applyForm.description||'').trim()});showApply.value=false;uni.showToast({title:'申请已提交',icon:'none'});await loadApplies();tab.value='applies'}catch(error){uni.showToast({title:error?.message||'提交失败',icon:'none'})}finally{loading.value=false}} async function cancelRoom(i){loading.value=true;try{await cancelScheduledMeeting(i.meeting_id||i.id);await loadPage('rooms',true)}catch{}finally{loading.value=false}}
onMounted(async()=>{await load();try{realtimeUnsubscribe=await realtime.subscribe(`user:${getIMUserID()}`,event=>{const type=String(event?.type||'');if(!type.startsWith('meeting.'))return;void loadPage(tab.value,true)})}catch(error){console.warn('[Meeting] list realtime subscription failed:',error)}})
onUnmounted(()=>{realtimeUnsubscribe?.();realtimeUnsubscribe=null})
</script>
<style scoped>
.page{min-height:100vh;padding:0 16px calc(20px + env(safe-area-inset-bottom));box-sizing:border-box;color:#1c1c1e;background:#f2f3f5}
.status-bar{width:auto;min-height:env(safe-area-inset-top,0px);margin:0 -16px;flex-shrink:0;background:#f2f3f5}
.topbar{display:flex;align-items:flex-start;gap:10px;margin-bottom:16px;padding-top:10px}
.back-btn{display:flex;align-items:center;justify-content:center;width:44px;height:44px;flex-shrink:0;border-radius:22px;background:#fff;box-shadow:0 0 0 1px rgb(16 24 40 / .06),0 1px 2px rgb(16 24 40 / .06)}
.hero{min-width:0;padding-top:2px}
.brand{display:block;color:#2f7cff;font-size:11px;letter-spacing:.16em;font-weight:700}
.title{display:block;margin-top:4px;font-size:22px;font-weight:600;line-height:28px}
.sub{display:block;margin-top:3px;color:#8b919a;font-size:11px}
.quick-actions{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:12px}
.action-card{min-height:118px;padding:16px;border-radius:16px;background:#fff;box-shadow:0 0 0 1px rgb(16 24 40 / .06),0 1px 2px rgb(16 24 40 / .06);box-sizing:border-box}
.primary-card{display:flex;grid-column:1 / -1;min-height:76px;align-items:center;gap:12px;color:#fff;background:#2f7cff;box-shadow:0 0 0 1px rgb(47 124 255 / .18),0 8px 18px rgb(47 124 255 / .22)}
.icon-well{display:flex;align-items:center;justify-content:center;width:40px;height:40px;border-radius:20px;background:#eaf2ff}
.primary-well{width:44px;height:44px;border-radius:12px;background:rgba(255,255,255,.15)}
.icon-16{width:16px;height:16px}.icon-18{width:18px;height:18px}.icon-20{width:20px;height:20px}.icon-24{width:24px;height:24px}
.invert{filter:brightness(0) invert(1)}
.action-copy{min-width:0}
.action-title,.action-hint{display:block}
.action-title{margin-top:12px;font-size:15px;font-weight:700}
.primary-card .action-title{margin-top:0;font-size:16px}
.action-hint{margin-top:4px;color:#8b919a;font-size:12px}
.primary-card .action-hint{color:rgba(255,255,255,.8)}
.section-head{display:flex;align-items:flex-end;justify-content:space-between;margin:28px 4px 12px;font-size:16px;font-weight:700}
.section-link{color:#2f7cff;font-size:12px;font-weight:500}
.tabs{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:0;padding:4px;border-radius:999px;background:#fff;box-shadow:0 0 0 1px rgb(16 24 40 / .06)}
.apply-card{min-height:96px}
.status-apply-pending{color:#2f7cff;background:#e8f1ff}
.status-apply-approved{color:#34c759;background:#34c75926}
.status-apply-rejected{color:#ff3b30;background:#ffe8e6}
.perm-list{display:flex;flex-direction:column;gap:10px;margin-top:8px}
.perm-row{display:flex;align-items:center;gap:12px;padding:14px 16px;border-radius:16px;background:#fff;box-shadow:0 0 0 1px rgb(16 24 40 / .06)}
.perm-row.locked{opacity:.55}
.perm-check{display:flex;align-items:center;justify-content:center;width:22px;height:22px;border-radius:6px;background:#e8f1ff;color:#2f7cff;font-size:14px}
.perm-check.on{background:#2f7cff;color:#fff}
.perm-copy{min-width:0}
.perm-name{display:block;font-size:15px;font-weight:700}
.perm-hint{display:block;margin-top:4px;color:#8b919a;font-size:12px}
.textarea{width:100%;min-height:96px;margin-top:10px;padding:12px 16px;border:0;border-radius:12px;background:#fff;box-shadow:0 0 0 1px rgb(16 24 40 / .06);box-sizing:border-box;font-size:15px}
.picker-value{display:flex;align-items:center}
.tab-btn{display:flex;align-items:center;justify-content:center;gap:6px;height:36px;border-radius:999px;color:#8b919a}
.tab-btn.active{color:#2f7cff;background:#e8f1ff}
.tab-label{font-size:13px;font-weight:600}
.tab-count{min-width:18px;height:18px;padding:0 6px;border-radius:9px;color:#8b919a;background:#f2f3f5;text-align:center;font-size:11px;line-height:18px}
.tab-btn.active .tab-count{color:#fff;background:#2f7cff}
.room-list{height:calc(100vh - 390px);margin-top:12px}
.list-card,.empty-card{overflow:hidden;border-radius:16px;background:#fff;box-shadow:0 0 0 1px rgb(16 24 40 / .06),0 1px 2px rgb(16 24 40 / .06)}
.room-item{display:flex;align-items:flex-start;gap:8px;padding:14px 16px;border-bottom:1px solid #e6e8ec}
.room-item.last{border-bottom:0}
.room-main{min-width:0;flex:1}
.room-topline{display:flex;align-items:center;gap:8px}
.room-title{min-width:0;flex:1;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;font-size:15px;font-weight:700}
.room-status{flex-shrink:0;padding:2px 6px;border-radius:999px;color:#8b919a;background:#f2f3f5;font-size:10px}
.status-active{color:#34c759;background:#34c75926}
.status-created,.status-scheduled{color:#2f7cff;background:#e8f1ff}
.status-ended{color:#8b919a;background:#f2f3f5}
.status-cancelled,.status-expired{color:#ff3b30;background:#ffe8e6}
.room-meta{display:block;margin-top:4px;color:#8b919a;font-size:12px}
.room-time-grid{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:2px 12px;margin-top:8px}
.room-time-grid text{overflow:hidden;color:#8b919a;font-size:11px;text-overflow:ellipsis;white-space:nowrap}
.room-links{display:flex;gap:14px;margin-top:10px}
.room-link{color:#2f7cff;font-size:12px;font-weight:600}
.room-link.muted{color:#8b919a;font-weight:500}
.copy-btn{display:flex;align-items:center;justify-content:center;width:36px;height:36px;flex-shrink:0}
.empty{padding:28px 0;color:#8b919a;text-align:center;font-size:13px}
.empty-card{padding:36px 16px 28px;text-align:center}
.subpage{position:fixed;inset:0;z-index:40;display:flex;padding:0 24px calc(20px + env(safe-area-inset-bottom));flex-direction:column;background:#f2f3f5;box-sizing:border-box}
.subpage .status-bar{margin:0 -24px}
.code-card{margin-top:8px;padding:24px 16px;border-radius:16px;background:#fff;box-shadow:0 0 0 1px rgb(16 24 40 / .06);text-align:center}
.code-label{display:block;color:#8b919a;font-size:12px}
.code-value{display:block;margin-top:8px;min-height:40px;font-size:28px;font-weight:600;letter-spacing:.12em;font-variant-numeric:tabular-nums}
.code-count{display:block;margin-top:6px;color:#8b919a;font-size:11px}
.field-label{display:block;margin:16px 0 6px;color:#8b919a;font-size:12px}
.input{width:100%;height:48px;margin-top:10px;padding:0 16px;border:0;border-radius:12px;background:#fff;box-shadow:0 0 0 1px rgb(16 24 40 / .06);box-sizing:border-box;font-size:15px}
.field-row{display:flex;gap:8px}.field-row .input{min-width:0;flex:1}
.hint-card{margin-top:16px;padding:16px;border-radius:16px;background:#fff;box-shadow:0 0 0 1px rgb(16 24 40 / .06)}
.hint-title{display:block;color:#8b919a;font-size:12px}
.hint-copy{display:block;margin-top:8px;color:#8b919a;font-size:12px;line-height:18px}
.primary-btn{width:100%;height:48px;margin-top:16px;border:0;border-radius:16px;color:#fff;background:#2f7cff;font-size:16px;line-height:48px;box-shadow:0 0 0 1px rgb(47 124 255 / .18),0 8px 18px rgb(47 124 255 / .22)}
.primary-btn[disabled]{opacity:.4}
</style>
