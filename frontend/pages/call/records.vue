<template>
  <view class="page-container call-record-page">
    <NavBar title="通话记录" />

    <view class="record-controls"><view class="record-filters"><text v-for="item in filterOptions" :key="item.value" :class="{ active: filter === item.value }" @click="filter = item.value">{{ item.label }}</text></view></view>

    <scroll-view
      class="record-list"
      scroll-y
      refresher-enabled
      :refresher-triggered="refreshing"
      @refresherrefresh="refreshRecords"
      @scrolltolower="loadMore"
    >
      <view class="records-card">
        <view v-if="loadError && records.length === 0" class="record-error"><view>!</view><text>通话记录加载失败</text><button @click="loadRecords(true)">重新加载</button></view>
        <EmptyState v-else-if="filteredRecords.length === 0 && !loading" :text="filter === 'all' ? '暂无通话记录' : '该分类暂无记录'" />

        <view v-for="record in filteredRecords" :key="record.id" class="record-item">
          <view class="direction-icon" :class="{ missed: isMissed(record), incoming: isIncoming(record) && !isMissed(record) }">
            <image :src="getDirectionIcon(record)" mode="aspectFit" aria-hidden="true" />
          </view>

          <view class="record-info">
            <text class="peer-name">{{ getPeerName(record) }}</text>
            <view class="record-detail"><text :class="['status-text', { failed: isMissed(record), active: Number(record.status) === 1 }]">{{ getStatusText(record) }}</text><text class="separator">·</text><text>{{ record.call_type === 'c100' ? '视频通话' : '语音通话' }}</text></view>
            <text class="record-time">{{ formatTime(record.created_at) }}</text>
          </view>
          <view class="record-trailing"><view v-if="canCallBack(record)" class="callback" :aria-label="record.call_type === 'c100' ? '回拨视频通话' : '回拨语音通话'" @click.stop="callBack(record)"><image :src="record.call_type === 'c100' ? '/static/icons/reference-video.png' : '/static/icons/reference-phone.png'" mode="aspectFit" aria-hidden="true" /></view></view>
        </view>

        <view v-if="loading" class="list-tip">加载中...</view>
        <view v-else-if="records.length > 0 && !hasMore" class="list-tip">没有更多记录了</view>
      </view>
    </scroll-view>
  </view>
</template>

<script setup>
import { computed, ref } from 'vue'
import { storeToRefs } from 'pinia'
import { onLoad } from '@dcloudio/uni-app'
import { getCallRecords } from '../../api/call.js'
import { useCallStore } from '../../store/call.js'
import { useUserStore } from '../../store/user.js'
import { useContactStore } from '../../store/contact.js'
import NavBar from '../../components/NavBar/index.vue'
import EmptyState from '../../components/EmptyState/index.vue'
import { isOfficialCustomerService } from '../../utils/storage.js'
import { accessErrorMessage, localCallAccessDenied } from '../../utils/accessError.js'

const PAGE_SIZE = 20
const records = ref([])
const page = ref(1)
const loading = ref(false)
const refreshing = ref(false)
const hasMore = ref(true)
const loadError = ref(false)
const filter = ref('all')
const filterOptions = [{ label: '全部', value: 'all' }, { label: '未接', value: 'missed' }, { label: '语音', value: 'audio' }, { label: '视频', value: 'video' }]
const filteredRecords = computed(() => {
  if (filter.value === 'missed') return records.value.filter((record) => [0, 2, 3].includes(Number(record.status)))
  if (filter.value === 'audio') return records.value.filter((record) => record.call_type !== 'c100')
  if (filter.value === 'video') return records.value.filter((record) => record.call_type === 'c100')
  return records.value
})
const callStore = useCallStore()
const contactStore = useContactStore()
const { selfInfo } = storeToRefs(useUserStore())
const { friendList } = storeToRefs(contactStore)

onLoad(() => {
  Promise.allSettled([
    contactStore.getFriendList(),
    contactStore.getBlackList(),
    loadRecords(true),
  ])
})

async function loadRecords(reset = false) {
  if (loading.value) return
  if (!reset && !hasMore.value) return
  loading.value = true
  loadError.value = false
  if (reset) {
    page.value = 1
    hasMore.value = true
  }
  try {
    const response = await getCallRecords({ page: page.value, pageSize: PAGE_SIZE })
    const list = Array.isArray(response.data?.records) ? response.data.records : []
    records.value = reset ? list : [...records.value, ...list]
    const total = Number(response.data?.total || 0)
    hasMore.value = records.value.length < total && list.length >= PAGE_SIZE
    if (list.length > 0) page.value += 1
  } catch (error) {
    loadError.value = true
    console.warn('[CallRecords] load failed:', error)
  } finally {
    loading.value = false
    refreshing.value = false
  }
}

function refreshRecords() {
  if (loading.value) {
    refreshing.value = false
    return
  }
  refreshing.value = true
  loadRecords(true)
}

function loadMore() {
  loadRecords(false)
}

function getSelfID() {
  return selfInfo.value.userID || selfInfo.value.user_id || ''
}

function isIncoming(record) {
  return record.receiver_id === getSelfID()
}

function isMissed(record) {
  return [0, 2, 3].includes(Number(record.status))
}

function getDirectionIcon(record) {
  if (isMissed(record)) return '/static/icons/reference-phone-missed-red.png'
  return isIncoming(record) ? '/static/icons/reference-phone-incoming-green.png' : '/static/icons/reference-phone-outgoing-blue.png'
}

function getPeerID(record) {
  return isIncoming(record) ? record.caller_id : record.receiver_id
}

function getPeerName(record) {
  const nickname = isIncoming(record) ? record.caller_nickname : record.receiver_nickname
  if (nickname) return nickname
  const peerID = getPeerID(record)
  const friend = friendList.value.find((item) => (item.friendUserID || item.userID) === peerID)
  return friend?.remark || friend?.nickname || 'LINKX 用户'
}

function getStatusText(record) {
  const status = Number(record.status)
  const reason = String(record.end_reason || '')
  if (reason === 'busy') return isIncoming(record) ? '忙线未接' : '对方忙线'
  if (reason === 'no_reply') return isIncoming(record) ? '未接来电' : '无人接听'
  if (reason === 'connection_lost') return '网络中断'
  if (status === 0) return isIncoming(record) ? '未接来电' : '对方未接听'
  if (status === 1) return '通话中'
  if (status === 2) return isIncoming(record) ? '已拒绝' : '对方已拒绝'
  if (status === 3) return isIncoming(record) ? '对方已取消' : '已取消'
  if (status === 4) return Number(record.duration) > 0 ? `通话 ${formatDuration(record.duration)}` : '通话已结束'
  return '未知状态'
}

function canCallBack(record) {
  const peerID = getPeerID(record)
  return Boolean(peerID)
    && !String(record.room_name || '').startsWith('call_group_')
    && !localCallAccessDenied(peerID, {
      friendList: contactStore.friendList,
      blackList: contactStore.blackList,
      official: isOfficialCustomerService(peerID),
    })
}

async function callBack(record) {
  if (!canCallBack(record)) return
  try {
    await callStore.startOutgoing({
      userID: getPeerID(record),
      nickname: getPeerName(record),
      faceURL: '',
    }, record.call_type === 'c100' ? 'c100' : 'c101')
  } catch (error) {
    const message = accessErrorMessage(error) || error?.message
    if (message) uni.showToast({ title: message, icon: 'none' })
    console.warn('[CallRecords] callback failed:', error)
  }
}

function formatDuration(seconds) {
  const value = Math.max(0, Number(seconds) || 0)
  const minutes = Math.floor(value / 60)
  const remaining = value % 60
  if (minutes === 0) return `${remaining}秒`
  return `${minutes}分${remaining > 0 ? `${remaining}秒` : ''}`
}

function formatTime(value) {
  if (!value) return ''
  const date = new Date(String(value).replace(/-/g, '/'))
  if (Number.isNaN(date.getTime())) return value
  const now = new Date()
  const sameDay = date.toDateString() === now.toDateString()
  const pad = (number) => String(number).padStart(2, '0')
  const time = `${pad(date.getHours())}:${pad(date.getMinutes())}`
  if (sameDay) return `今天 ${time}`
  const yesterday = new Date(now)
  yesterday.setDate(now.getDate() - 1)
  if (date.toDateString() === yesterday.toDateString()) return `昨天 ${time}`
  if (date.getFullYear() === now.getFullYear()) return `${pad(date.getMonth() + 1)}-${pad(date.getDate())} ${time}`
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())} ${time}`
}
</script>

<style scoped>
.call-record-page { height:100vh; height:100dvh; display:flex; flex-direction:column; overflow:hidden; background:linear-gradient(180deg,#ebf3ff 0,#f4f8fd 42%,#f7fafc 100%); }
.record-controls { padding:16px 16px 8px; }
.record-filters { display:grid; padding:4px; grid-template-columns:repeat(4,minmax(0,1fr)); gap:4px; border:1px solid rgba(219,234,254,.9); border-radius:16px; background:rgba(255,255,255,.72); }
.record-filters text { display:flex; min-height:40px; align-items:center; justify-content:center; border-radius:12px; color:#64748b; font-size:13px; font-weight:600; transition:color .15s ease,background-color .15s ease,transform .15s ease; }
.record-filters text:active { transform:scale(.98); }
.record-filters text.active { color:#2563eb; background:#fff; box-shadow:0 1px 3px rgba(15,23,42,.08); }
.record-list { flex:1; min-height:0; padding:8px 16px calc(24px + env(safe-area-inset-bottom)); box-sizing:border-box; }
.records-card { padding:20px; border:1px solid #f1f5f9; border-radius:32px; background:#fff; box-shadow:0 25px 50px -12px rgba(15,23,42,.10); box-sizing:border-box; }
.record-item { display:flex; min-height:64px; margin-bottom:8px; padding:12px; align-items:center; border-radius:16px; background:#f8fafc; box-sizing:border-box; transition:background-color .15s ease,transform .15s ease; }
.record-item:last-of-type { margin-bottom:0; }
.record-item:active { transform:scale(.995); background:#f1f5f9; }
.direction-icon { display:flex; width:36px; height:36px; margin-right:12px; align-items:center; justify-content:center; flex:0 0 36px; border-radius:50%; background:#dbeafe; }
.direction-icon.incoming { background:#d1fae5; }
.direction-icon.missed { background:#ffe4e6; }
.direction-icon image { display:block; width:17px; height:17px; }
.record-info { flex:1; min-width:0; }
.peer-name { display:block; overflow:hidden; color:#0f172a; font-size:14px; font-weight:600; line-height:20px; text-overflow:ellipsis; white-space:nowrap; }
.record-detail { display:flex; margin-top:1px; align-items:center; overflow:hidden; color:#94a3b8; font-size:12px; line-height:18px; white-space:nowrap; }
.status-text.failed { color:#e11d48; }
.status-text.active { color:#059669; }
.separator { margin:0 5px; color:#cbd5e1; }
.record-trailing { display:flex; margin-left:10px; align-items:center; gap:8px; flex:0 0 auto; }
.record-time { display:block; margin-top:1px; color:#94a3b8; font-size:11px; line-height:16px; white-space:nowrap; }
.callback { display:flex; width:36px; height:36px; align-items:center; justify-content:center; border-radius:50%; background:#eff6ff; transition:transform .15s ease,background-color .15s ease; }
.callback:active { transform:scale(.92); background:#dbeafe; }
.callback image { width:17px; height:17px; }
.list-tip { padding:18px 0 2px; color:#94a3b8; font-size:12px; text-align:center; }
.record-error { min-height:240px; display:flex; align-items:center; justify-content:center; flex-direction:column; color:#64748b; }.record-error view { display:flex; width:40px; height:40px; align-items:center; justify-content:center; border-radius:14px; color:#2563eb; background:#eff6ff; font-size:18px; font-weight:600; }.record-error text { margin-top:12px; font-size:13px; }.record-error button { height:40px; min-height:40px; margin-top:18px; padding:0 20px; border:0; border-radius:12px; color:#fff; background:#2563eb; font-size:13px; line-height:40px; }
@media (orientation:landscape) and (max-height:500px) { .record-controls { width:320px; padding:8px 24px 6px; box-sizing:border-box; }.record-list { padding:0 24px 12px; }.records-card { padding:12px; display:grid; grid-template-columns:repeat(2,minmax(0,1fr)); gap:8px; border-radius:24px; }.record-item { min-height:58px; margin:0; padding:10px; }.record-time { display:none; }.list-tip,.record-error { grid-column:1 / -1; } }
</style>
