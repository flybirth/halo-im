<template>
  <view class="page-container">
    <NavBar title="新的申请" back-label="返回" />

    <view class="request-controls">
      <view class="tabs">
        <view class="tab-item" :class="{ active: activeTab === 'friend' }" hover-class="tab-hover" @click="activeTab = 'friend'">
          <text>好友申请</text>
          <text v-if="friendPendingCount > 0" class="tab-badge">{{ friendPendingCount > 99 ? '99+' : friendPendingCount }}</text>
        </view>
        <view class="tab-item" :class="{ active: activeTab === 'group' }" hover-class="tab-hover" @click="activeTab = 'group'">
          <text>入群申请</text>
          <text v-if="groupPendingCount > 0" class="tab-badge">{{ groupPendingCount > 99 ? '99+' : groupPendingCount }}</text>
        </view>
      </view>

      <view class="direction-tabs">
        <text class="direction-item" :class="{ active: direction === 'received' }" @click="direction = 'received'">收到的</text>
        <text class="direction-item" :class="{ active: direction === 'sent' }" @click="direction = 'sent'">我发出的</text>
      </view>
    </view>

    <scroll-view class="app-list" scroll-y>
      <view class="app-list-content">
        <view v-if="loading" class="application-state"><view class="state-loading" /><text>正在同步申请...</text></view>
        <view v-else-if="loadError" class="application-state error"><text>{{ loadError }}</text><button @click="loadApplications">重新加载</button></view>
        <view v-else-if="applications.length === 0" class="empty-wrap"><EmptyState text="暂无申请" hint="新的好友和群聊申请会出现在这里" /></view>

        <view v-for="app in applications" :key="applicationKey(app)" class="app-item">
          <view class="app-main">
            <MyAvatar :src="applicationAvatar(app)" :name="applicationName(app)" :size="96" :round="false" />
            <view class="app-info">
              <text class="app-name text-ellipsis">{{ applicationName(app) }}</text>
              <text v-if="activeTab === 'group' && direction === 'received'" class="app-context text-ellipsis">申请加入 {{ app.groupName || app.groupID }}</text>
              <text v-else-if="activeTab === 'group'" class="app-context text-ellipsis">申请群聊 {{ app.groupName || app.groupID }}</text>
              <text v-else class="app-context text-ellipsis">{{ direction === 'received' ? '希望添加你为好友' : '你发出的好友申请' }}</text>
            </view>
            <view class="app-status" :class="applicationStatusClass(app)"><view class="status-dot" /><text>{{ applicationStatusText(app) }}</text></view>
          </view>

          <view class="request-copy">
            <image src="/static/icons/reference-mail-blue.png" mode="aspectFit" />
            <text class="text-ellipsis">{{ app.reqMsg || defaultRequestMessage }}</text>
          </view>

          <view class="app-footer">
            <text class="app-time">{{ applicationTime(app) }}</text>
            <view v-if="isApplicationActionable(app)" class="app-actions">
              <button class="btn-reject" :disabled="isProcessing(app)" @click.stop="handleReject(app)">拒绝</button>
              <button class="btn-accept" :disabled="isProcessing(app)" @click.stop="handleAccept(app)">{{ isProcessing(app) ? '处理中' : '同意申请' }}</button>
            </view>
          </view>
        </view>
      </view>
    </scroll-view>
  </view>
</template>

<script setup>
import { computed, ref } from 'vue'
import { onLoad, onShow } from '@dcloudio/uni-app'
import { storeToRefs } from 'pinia'
import {
  acceptFriendApplication,
  refuseFriendApplication,
  acceptGroupApplication,
  refuseGroupApplication,
} from '@/composables/useIMSDK.js'
import { useContactStore } from '../../../store/contact.js'
import { reconcileApprovedMember } from '../../../api/group.js'
import { applicationTimestamp, compareApplications } from '../../../utils/application.mjs'
import NavBar from '../../../components/NavBar/index.vue'
import MyAvatar from '../../../components/MyAvatar/index.vue'
import EmptyState from '../../../components/EmptyState/index.vue'

const contactStore = useContactStore()
const {
  recvFriendApplications,
  sentFriendApplications,
  recvGroupApplications,
  sentGroupApplications,
} = storeToRefs(contactStore)
const activeTab = ref('friend')
const direction = ref('received')
const processingKey = ref('')
const confirmationKey = ref('')
const handledApplicationKeys = new Set()
const loading = ref(false)
const loadError = ref('')

const applications = computed(() => {
  let source
  if (activeTab.value === 'friend') {
    source = direction.value === 'sent' ? sentFriendApplications.value : recvFriendApplications.value
  } else {
    source = direction.value === 'sent' ? sentGroupApplications.value : recvGroupApplications.value
  }
  return [...source].sort((left, right) => compareApplications(left, right, activeTab.value))
})

const friendPendingCount = computed(() => {
  return recvFriendApplications.value.filter((app) => Number(app.handleResult) === 0).length
})

const groupPendingCount = computed(() => {
  return recvGroupApplications.value.filter((app) => Number(app.handleResult) === 0).length
})

const defaultRequestMessage = computed(() => {
  if (activeTab.value === 'group') return '申请加入群聊'
  return direction.value === 'sent' ? '已申请添加对方为好友' : '请求添加你为好友'
})

onLoad((options) => {
  if (options?.tab === 'group') activeTab.value = 'group'
})

onShow(loadApplications)

async function loadApplications() {
  if (loading.value) return
  loading.value = true
  loadError.value = ''
  const results = await Promise.allSettled([contactStore.getFriendApplicationList(), contactStore.getGroupApplicationList()])
  if (results.every((item) => item.status === 'rejected')) loadError.value = '申请列表加载失败，请检查网络后重试'
  loading.value = false
}

function applicationKey(app) {
  if (activeTab.value === 'friend') return `${direction.value}_${app.fromUserID}_${app.toUserID}_${app.createTime}`
  return `${direction.value}_${contactStore.applicationIdentity(app)}`
}

function optimisticallyResolveGroupApplication(app, handleResult) {
  contactStore.resolveGroupApplication(app, handleResult)
}

const wait = (duration) => new Promise((resolve) => setTimeout(resolve, duration))

async function confirmGroupApplicationResult(app, expectedResult, originalError = null) {
  if (Number(expectedResult) === 1) {
    try {
      const response = await reconcileApprovedMember({
        group_id: app.groupID,
        user_id: app.userID,
      }, { silent: true })
      if (response?.data?.joined) {
        optimisticallyResolveGroupApplication(app, expectedResult)
        return true
      }
    } catch {
      // The webhook remains the primary projection path. Continue by asking
      // the SDK for the authoritative application state.
    }
  }

  for (const delay of [0, 180, 420]) {
    if (delay) await wait(delay)
    try {
      await contactStore.getGroupApplicationList()
      const identity = contactStore.applicationIdentity(app)
      const exact = recvGroupApplications.value.find((item) => (
        contactStore.applicationIdentity(item) === identity
      ))
      const requestTime = applicationTimestamp(app, 'group')
      const latest = exact || (requestTime > 0
        ? recvGroupApplications.value
          .filter((item) => (
            item.groupID === app.groupID
            && item.userID === app.userID
            && applicationTimestamp(item, 'group') >= requestTime
          ))
          .sort((left, right) => (
            applicationTimestamp(right, 'group')
            - applicationTimestamp(left, 'group')
          ))[0]
        : null)
      if (Number(latest?.handleResult) === Number(expectedResult)) return true
    } catch {
    }
  }

  if (originalError) throw originalError
  return false
}

function applicationAvatar(app) {
  if (activeTab.value === 'friend') {
    return direction.value === 'sent' ? app.toFaceURL : app.fromFaceURL
  }
  return direction.value === 'sent' ? app.groupFaceURL : app.userFaceURL
}

function applicationName(app) {
  if (activeTab.value === 'friend') {
    return direction.value === 'sent'
      ? app.toNickname || app.toUserID
      : app.fromNickname || app.fromUserID
  }
  return direction.value === 'sent'
    ? app.groupName || app.groupID
    : app.nickname || app.userID
}

function isProcessing(app) {
  const key = applicationKey(app)
  return processingKey.value === key || confirmationKey.value === key
}

function isApplicationActionable(app) {
  const key = applicationKey(app)
  return direction.value === 'received'
    && Number(app?.handleResult) === 0
    && !handledApplicationKeys.has(key)
}

function canProcessApplication(app) {
  return isApplicationActionable(app)
    && !processingKey.value
    && !confirmationKey.value
}

function applicationStatusText(app) {
  const result = Number(app.handleResult)
  if (result === 0) return direction.value === 'sent' ? '等待处理' : '待处理'
  if (result === 1) return '已同意'
  return '已拒绝'
}

function applicationStatusClass(app) {
  const result = Number(app.handleResult)
  if (result === 0) return 'pending'
  if (result === 1) return 'accepted'
  return 'rejected'
}

function applicationTime(app) {
  const raw = applicationTimestamp(app, activeTab.value)
  if (!raw) return '时间未知'
  const date = new Date(raw)
  if (Number.isNaN(date.getTime())) return '时间未知'
  const now = new Date()
  const sameYear = date.getFullYear() === now.getFullYear()
  const datePart = `${sameYear ? '' : `${date.getFullYear()}年`}${date.getMonth() + 1}月${date.getDate()}日`
  const timePart = `${String(date.getHours()).padStart(2, '0')}:${String(date.getMinutes()).padStart(2, '0')}`
  return `${datePart} ${timePart}`
}

async function handleAccept(app) {
  if (!canProcessApplication(app)) return
  const key = applicationKey(app)
  processingKey.value = key
  try {
    if (activeTab.value === 'friend') {
      await acceptFriendApplication({
        toUserID: app.fromUserID,
        handleMsg: '已同意',
      })
      await Promise.all([
        contactStore.getFriendApplicationList(),
        contactStore.getFriendList(),
      ])
    } else {
      await acceptGroupApplication({
        groupID: app.groupID,
        fromUserID: app.userID,
        handleMsg: '已同意',
      })
      optimisticallyResolveGroupApplication(app, 1)
      await Promise.allSettled([
        confirmGroupApplicationResult(app, 1),
        contactStore.getGroupList(),
      ])
    }
    handledApplicationKeys.add(key)
    uni.showToast({ title: '已同意', icon: 'success' })
  } catch (e) {
    if (activeTab.value === 'group') {
      try {
        if (await confirmGroupApplicationResult(app, 1, e)) {
          handledApplicationKeys.add(key)
          uni.showToast({ title: '已同意', icon: 'success' })
          return
        }
      } catch {
      }
    }
    uni.showToast({ title: e?.errMsg || e?.message || '操作失败', icon: 'none' })
  } finally {
    processingKey.value = ''
  }
}

function handleReject(app) {
  if (!canProcessApplication(app)) return
  const key = applicationKey(app)
  confirmationKey.value = key
  const name = applicationName(app)
  uni.showModal({
    title: '拒绝这条申请？',
    content: `将拒绝 ${name} 的申请。`,
    confirmText: '拒绝',
    confirmColor: '#c83f49',
    complete: ({ confirm }) => {
      confirmationKey.value = ''
      if (confirm) submitReject(app)
    },
  })
}

async function submitReject(app) {
  if (!canProcessApplication(app)) return
  const key = applicationKey(app)
  processingKey.value = key
  try {
    if (activeTab.value === 'friend') {
      await refuseFriendApplication({
        toUserID: app.fromUserID,
        handleMsg: '已拒绝',
      })
      await contactStore.getFriendApplicationList()
    } else {
      await refuseGroupApplication({
        groupID: app.groupID,
        fromUserID: app.userID,
        handleMsg: '已拒绝',
      })
      optimisticallyResolveGroupApplication(app, -1)
      await Promise.allSettled([confirmGroupApplicationResult(app, -1)])
    }
    handledApplicationKeys.add(key)
    uni.showToast({ title: '已拒绝', icon: 'none' })
  } catch (e) {
    if (activeTab.value === 'group') {
      try {
        if (await confirmGroupApplicationResult(app, -1, e)) {
          handledApplicationKeys.add(key)
          uni.showToast({ title: '已拒绝', icon: 'none' })
          return
        }
      } catch {
      }
    }
    uni.showToast({ title: e?.errMsg || e?.message || '操作失败', icon: 'none' })
  } finally {
    processingKey.value = ''
  }
}
</script>

<style scoped>
.page-container { display: flex; flex-direction: column; height: 100vh; height: 100dvh; overflow: hidden; color: var(--im-ink); background: linear-gradient(180deg, #ebf3ff 0%, #f4f8fd 44%, #f7fafc 100%); }
.request-controls { padding: 16px 16px 8px; }
.application-state { min-height: 220px; display: flex; align-items: center; justify-content: center; flex-direction: column; gap: 12px; color: #64748b; font-size: 13px; }
.application-state button { min-width: 96px; min-height: 40px; margin: 0; border: 0; border-radius: 12px; color: #fff; background: #2563eb; font-size: 12px; line-height: 40px; }
.state-loading { width: 24px; height: 24px; border: 3px solid #dbeafe; border-top-color: #2563eb; border-radius: 50%; animation: state-spin .8s linear infinite; }
@keyframes state-spin { to { transform: rotate(360deg); } }
.tabs {
  padding: 4px;
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 4px;
  border: 1px solid rgba(219, 234, 254, .9);
  border-radius: 16px;
  background: rgba(255, 255, 255, .72);
}

.tab-item {
  position: relative;
  min-height: 40px;
  display: flex;
  align-items: center;
  justify-content: center;
  gap: 6px;
  border-radius: 12px;
  text-align: center;
  color: #64748b;
  font-size: 13px;
  font-weight: 600;
  transition: color .15s ease, background-color .15s ease, transform .15s ease;
}

.tab-item.active {
  color: #2563eb;
  background: #fff;
  box-shadow: 0 1px 3px rgba(15, 23, 42, .08);
}

.tab-item.active::after { display: none; }
.tab-hover { transform: scale(.99); }

.tab-badge {
  display: inline-block;
  min-width: 18px;
  height: 18px;
  padding: 0 5px;
  border-radius: 9px;
  color: #ffffff;
  background: #ee0a24;
  font-size: 10px;
  font-weight: 600;
  line-height: 18px;
}

.direction-tabs {
  display: flex;
  gap: 8px;
  margin-top: 12px;
}

.direction-item {
  min-height: 32px;
  padding: 0 14px;
  display: flex;
  align-items: center;
  border: 1px solid #e2e8f0;
  border-radius: 999px;
  color: #64748b;
  background: rgba(255, 255, 255, .76);
  font-size: 12px;
  font-weight: 600;
}

.direction-item.active {
  color: #2563eb;
  border-color: #bfdbfe;
  background: #eff6ff;
  box-shadow: none;
}

.app-list { flex: 1; min-height: 0; }
.app-list :deep(.uni-scroll-view-content) { padding-bottom: calc(32px + env(safe-area-inset-bottom)); box-sizing: border-box; }
.app-list-content { padding: 0 16px 32px; }
.empty-wrap :deep(.empty-state) { padding: 76px 20px; }

.app-item {
  margin-bottom: 12px;
  padding: 16px;
  border: 1px solid rgba(255, 255, 255, .9);
  border-radius: 24px;
  background: #fff;
  box-shadow: 0 1px 3px rgba(15, 23, 42, .08);
}
.app-main { display: flex; align-items: center; }
.app-main :deep(.avatar-wrapper), .app-main :deep(.avatar-img), .app-main :deep(.avatar-default) { width: 48px !important; height: 48px !important; border-radius: 16px !important; box-shadow: 0 1px 3px rgba(15, 23, 42, .1) !important; }
.app-info { min-width: 0; flex: 1; margin-left: 12px; display: flex; flex-direction: column; }
.app-name { overflow: hidden; color: #0f172a; font-size: 14px; font-weight: 600; line-height: 20px; text-overflow: ellipsis; white-space: nowrap; }
.app-context { display: block; margin-top: 2px; overflow: hidden; color: #94a3b8; font-size: 12px; line-height: 17px; text-overflow: ellipsis; white-space: nowrap; }
.app-status { display: flex; align-items: center; gap: 4px; flex-shrink: 0; margin-left: 8px; padding: 3px 7px; border-radius: 999px; font-size: 10px; line-height: 15px; }
.status-dot { width: 5px; height: 5px; border-radius: 50%; background: currentColor; }
.app-status.accepted { color: #167a55; background: #e9f8f1; }
.app-status.pending { color: #a26a0c; background: #fff6df; }
.app-status.rejected { color: #7a8699; background: #edf1f7; }
.request-copy { min-height: 42px; margin-top: 12px; padding: 10px 12px; display: flex; align-items: center; border-radius: 12px; color: #475569; background: #f8fafc; font-size: 12px; box-sizing: border-box; }
.request-copy image { width: 16px; height: 16px; margin-right: 8px; flex: 0 0 16px; }
.request-copy text { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.app-footer { display: flex; align-items: center; justify-content: space-between; min-height: 40px; margin-top: 8px; }
.app-time { color: #94a3b8; font-size: 11px; }
.app-actions { display: flex; gap: 8px; }
.btn-accept,.btn-reject { min-width: 76px; min-height: 40px; margin: 0; padding: 0 14px; border-radius: 12px; font-size: 12px; font-weight: 600; line-height: 40px; }
.btn-accept::after,.btn-reject::after { border: 0; }
.btn-accept { border: 0; color: #fff; background: #2563eb; box-shadow: 0 1px 2px rgba(37, 99, 235, .2); }
.btn-reject { min-width: 58px; border: 1px solid #e2e8f0; color: #475569; background: #fff; }
.btn-accept[disabled],.btn-reject[disabled] { opacity: .5; }
@media (orientation: landscape) and (max-height: 500px) {
  .request-controls { width: 280px; padding: 12px 16px; box-sizing: border-box; }
  .app-list-content { padding: 0 16px 20px; display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 10px; }
  .app-item { margin: 0; }
}
</style>
