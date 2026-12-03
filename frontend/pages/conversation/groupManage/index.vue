<template>
  <view class="page-container reference-subpage">
    <NavBar title="群管理" />

    <view v-if="contextError" class="context-error-state">
      <text class="state-title">群管理暂时不可用</text>
      <text class="state-description">{{ contextError }}</text>
      <button class="state-retry" @click="retryContextLoad">重新验证</button>
    </view>
    <view v-else-if="roleStatus === 'loading'" class="loading-state">正在验证管理权限...</view>

    <scroll-view v-else-if="canManage" class="manage-scroll" scroll-y>
      <view class="manage-intro"><view><text class="manage-title">群聊规则</text><text class="manage-desc">{{ isOwner ? '你是群主，可管理全部群聊规则与角色。' : '你是管理员，可维护群聊基础秩序。' }}</text></view><text class="role-pill">{{ isOwner ? '群主' : '管理员' }}</text></view>
      <view class="menu-section">
        <picker
          :range="joinModeOptions"
          range-key="label"
          :value="joinMode"
          :disabled="Boolean(settingPending)"
          @change="changeJoinMode"
        >
          <view class="setting-item">
            <view class="setting-main"><view class="setting-icon"><image src="/static/icons/reference-users-blue.png" mode="aspectFit" /></view><view class="setting-copy">
              <text class="setting-label">进群方式</text>
              <text class="setting-desc">直接加入、管理员审核或禁止申请</text>
            </view></view>
            <view class="setting-end"><text class="setting-value">{{ joinModeOptions[joinMode].label }}</text><image src="/static/icons/reference-chevron-right.png" mode="aspectFit" /></view>
          </view>
        </picker>
        <view class="setting-item">
          <view class="setting-main"><view class="setting-icon"><image src="/static/icons/reference-user-plus-blue.png" mode="aspectFit" /></view><view class="setting-copy">
            <text class="setting-label">禁止群内直接添加好友</text>
            <text class="setting-desc">隐藏群内身份和添加入口；知道完整 LINKX号或账号仍可精确搜索</text>
          </view></view>
          <switch :checked="isMemberFriendAddDisabled" :disabled="Boolean(settingPending)" color="#1558FF" @change="toggleMemberFriendAdd" />
        </view>
        <view class="setting-item">
          <view class="setting-main"><view class="setting-icon"><image src="/static/icons/reference-bell-off-blue.png" mode="aspectFit" /></view><view class="setting-copy"><text class="setting-label">全员禁言</text><text class="setting-desc">开启后仅群主和管理员可以发言</text></view></view>
          <switch :checked="isMuteAll" :disabled="Boolean(settingPending)" color="#1558FF" @change="toggleMuteAll" />
        </view>
        <view v-if="isOwner" class="menu-item" @click="goSetAdmin">
          <view class="setting-main"><view class="setting-icon"><image src="/static/icons/reference-shield-blue.png" mode="aspectFit" /></view><view class="setting-copy"><text class="menu-text">设置管理员</text><text class="setting-desc">授予普通成员群聊管理权限</text></view></view>
          <image class="menu-chevron" src="/static/icons/reference-chevron-right.png" mode="aspectFit" />
        </view>
        <view v-if="isOwner" class="menu-item" @click="goTransferOwner">
          <view class="setting-main"><view class="setting-icon"><image src="/static/icons/reference-users-indigo.png" mode="aspectFit" /></view><view class="setting-copy"><text class="menu-text">转让群主</text><text class="setting-desc">转让后你将变为普通群成员</text></view></view>
          <image class="menu-chevron" src="/static/icons/reference-chevron-right.png" mode="aspectFit" />
        </view>
      </view>

      <view v-if="canManage && adminList.length > 0" class="menu-section">
        <view class="section-heading"><text class="section-title">管理员（{{ adminList.length }}）</text><text v-if="isOwner" class="section-tip">长按可取消</text></view>
        <view
          v-for="admin in adminList"
          :key="admin.userID"
          class="member-item"
          @longpress="onAdminLongPress(admin)"
        >
          <MyAvatar :src="admin.faceURL" :name="memberDisplayName(admin)" :size="88" />
          <view class="member-info">
            <text class="member-name">{{ memberDisplayName(admin) }}</text>
          </view>
          <text class="role-tag admin">管理员</text>
        </view>
      </view>
    </scroll-view>
  </view>
</template>

<script setup>
import { computed, ref, watch } from 'vue'
import { onLoad, onShow } from '@dcloudio/uni-app'
import { getGroupMemberList } from '@/composables/useIMSDK.js'
import { storeToRefs } from 'pinia'
import { useConversationStore } from '../../../store/conversation.js'
import * as groupApi from '../../../api/group.js'
import {
  groupMemberDisplayName,
  isGroupDiscoveryDisabled,
  parseGroupMemberPolicy,
} from '../../../utils/groupMemberPolicy.js'
import { resolveGroupManageRoleState } from '../../../utils/groupManagePermission.mjs'
import NavBar from '../../../components/NavBar/index.vue'
import MyAvatar from '../../../components/MyAvatar/index.vue'

const conversationStore = useConversationStore()
const { currentGroup, currentMemberInGroup } = storeToRefs(conversationStore)
const isMuteAll = ref(false)
const adminList = ref([])
const joinMode = ref(0)
const isMemberFriendAddDisabled = ref(false)
const activeGroupID = ref('')
const roleStatus = ref('loading')
const contextError = ref('')
const settingPending = ref('')
const groupMemberPolicies = ref(new Map())
const groupPolicyDisabled = ref(null)
const joinModeOptions = [
  { label: '允许直接加入' },
  { label: '需要管理员审核' },
  { label: '禁止主动申请' },
]
const canManage = computed(() => roleStatus.value === 'ready' && Number(currentMemberInGroup.value?.roleLevel || 0) >= 60)
const isOwner = computed(() => canManage.value && Number(currentMemberInGroup.value?.roleLevel || 0) === 100)
const groupDiscoveryDisabled = computed(() => isGroupDiscoveryDisabled(
  currentGroup.value,
  groupPolicyDisabled.value,
))

function requireManagePermission(showFeedback = true) {
  const allowed = canManage.value && currentGroup.value?.groupID === activeGroupID.value
  if (allowed) return true
  if (showFeedback) uni.showToast({ title: '管理权限已失效', icon: 'none' })
  return false
}

function requireOwnerPermission(showFeedback = true) {
  const allowed = requireManagePermission(false) && isOwner.value
  if (allowed) return true
  if (showFeedback) uni.showToast({ title: '仅群主可以执行此操作', icon: 'none' })
  return false
}

async function initializeContext(query = {}) {
  roleStatus.value = 'loading'
  contextError.value = ''
  adminList.value = []
  activeGroupID.value = query.groupID || query.group_id || activeGroupID.value || currentGroup.value?.groupID || ''
  if (!activeGroupID.value) {
    roleStatus.value = 'error'
    contextError.value = '群聊信息已失效，请返回后重新进入'
    return
  }

  if (currentGroup.value?.groupID !== activeGroupID.value) currentGroup.value = null
  currentMemberInGroup.value = null
  await Promise.allSettled([
    conversationStore.getCurrentGroup(activeGroupID.value),
    conversationStore.getCurrentMemberInGroup(activeGroupID.value),
  ])

  if (currentGroup.value?.groupID !== activeGroupID.value) {
    roleStatus.value = 'error'
    contextError.value = '群信息加载失败，请检查网络后重试'
    return
  }
  if (Number(currentMemberInGroup.value?.roleLevel || 0) < 60) {
    roleStatus.value = 'forbidden'
    contextError.value = '当前账号没有群管理权限'
    return
  }
  roleStatus.value = 'ready'
  await Promise.allSettled([loadAdmins(), loadMemberPolicies(activeGroupID.value)])
}

async function retryContextLoad() {
  await initializeContext({ groupID: activeGroupID.value })
}

onLoad((query) => initializeContext(query))

onShow(async () => {
  if (!activeGroupID.value) return
  await conversationStore.getCurrentMemberInGroup(activeGroupID.value)
  if (requireManagePermission(false)) loadAdmins()
})

watch(
  () => currentGroup.value,
  (group) => {
    if (!group) return
    const openImJoinMode = Number(group.needVerification ?? 2)
    joinMode.value = openImJoinMode === 2 ? 0 : (openImJoinMode === 1 ? 1 : 2)
    if (groupPolicyDisabled.value === null) {
      isMemberFriendAddDisabled.value = Number(group.applyMemberFriend ?? 0) === 1
    }
    isMuteAll.value = group.status === 3
  },
  { immediate: true, deep: true },
)

watch(
  [() => currentMemberInGroup.value?.roleLevel, () => currentGroup.value?.groupID],
  ([roleLevel, groupID]) => {
    if (!activeGroupID.value) return
    const nextStatus = resolveGroupManageRoleState(roleLevel, groupID, activeGroupID.value)
    roleStatus.value = nextStatus
    if (nextStatus === 'forbidden') {
      roleStatus.value = 'forbidden'
      contextError.value = '群管理权限已变更，请返回后重新进入'
      adminList.value = []
    } else {
      contextError.value = ''
    }
  },
)

async function loadAdmins() {
  if (!requireManagePermission(false)) return
  try {
    // filter=2 只获取管理员
    const res = await getGroupMemberList({
      groupID: currentGroup.value.groupID,
      filter: 4,
      offset: 0,
      count: 100,
    })
    const list = res?.data
    if (!Array.isArray(list)) throw new Error('invalid administrator response')
    adminList.value = list.filter((member) => Number(member?.roleLevel || 0) === 60)
  } catch {
    adminList.value = []
  }
}

async function loadMemberPolicies(groupID) {
  const previousPolicy = groupPolicyDisabled.value
  try {
    const parsed = parseGroupMemberPolicy(await groupApi.getGroupMembers(groupID, 1, 500))
    groupMemberPolicies.value = parsed.map
    groupPolicyDisabled.value = parsed.disabled
    if (parsed.disabled !== null) isMemberFriendAddDisabled.value = parsed.disabled
  } catch {
    groupMemberPolicies.value = new Map()
    // Preserve a known successful switch state if the refresh request fails;
    // otherwise an old OpenIM field could briefly make the UI show the wrong
    // policy after the administrator has just changed it.
    groupPolicyDisabled.value = previousPolicy
  }
}

function memberDisplayName(member) {
  return groupMemberDisplayName(member, groupMemberPolicies.value, groupDiscoveryDisabled.value)
}

function groupMembersModeUrl(mode) {
  const groupID = encodeURIComponent(activeGroupID.value || '')
  return `/pages/conversation/groupMembers/index?mode=${mode}&groupID=${groupID}`
}

function goTransferOwner() {
  if (!requireOwnerPermission()) return
  uni.navigateTo({ url: groupMembersModeUrl('transfer') })
}

function goSetAdmin() {
  if (!requireOwnerPermission()) return
  uni.navigateTo({ url: groupMembersModeUrl('setAdmin') })
}

async function toggleMuteAll(e) {
  if (settingPending.value || !requireManagePermission()) return
  const nextValue = e.detail.value
  const previousValue = isMuteAll.value
  settingPending.value = 'mute'
  try {
    await groupApi.setAllMute({
      group_id: currentGroup.value.groupID,
      is_muted: nextValue,
    })
    await conversationStore.getCurrentGroup(currentGroup.value.groupID)
    isMuteAll.value = nextValue
    uni.showToast({ title: nextValue ? '已开启全员禁言' : '已关闭全员禁言', icon: 'success' })
  } catch (error) {
    isMuteAll.value = previousValue
    uni.showToast({ title: error?.message || '全员禁言设置失败', icon: 'none' })
  } finally { settingPending.value = '' }
}

async function changeJoinMode(e) {
  if (settingPending.value || !requireManagePermission()) return
  const nextMode = Number(e.detail.value)
  const previousMode = joinMode.value
  settingPending.value = 'join'
  try {
    await groupApi.setJoinApproval({
      group_id: currentGroup.value.groupID,
      join_mode: nextMode,
    })
    joinMode.value = nextMode
    currentGroup.value = {
      ...currentGroup.value,
      needVerification: [2, 1, 0][nextMode],
    }
    uni.showToast({ title: '进群方式已更新', icon: 'success' })
  } catch (error) {
    joinMode.value = previousMode
    uni.showToast({ title: '设置失败', icon: 'none' })
  } finally { settingPending.value = '' }
}

async function toggleMemberFriendAdd(e) {
  if (settingPending.value || !requireManagePermission()) return
  const nextDisabled = e.detail.value
  const previousDisabled = isMemberFriendAddDisabled.value
  settingPending.value = 'friend'
  try {
    await groupApi.setMemberFriendAdd({
      group_id: currentGroup.value.groupID,
      allow: nextDisabled ? 0 : 1,
    })
    isMemberFriendAddDisabled.value = nextDisabled
    groupPolicyDisabled.value = nextDisabled
    await loadMemberPolicies(currentGroup.value.groupID)
    uni.showToast({ title: nextDisabled ? '已禁止群内加好友' : '已允许群内加好友', icon: 'success' })
  } catch (error) {
    isMemberFriendAddDisabled.value = previousDisabled
    uni.showToast({ title: '设置失败', icon: 'none' })
  } finally { settingPending.value = '' }
}

function onAdminLongPress(admin) {
  if (!requireOwnerPermission()) return
  uni.showActionSheet({
    itemList: ['取消管理员'],
    success: async (res) => {
      if (res.tapIndex === 0) {
        uni.showModal({
          title: '取消管理员',
          content: `确定取消 ${memberDisplayName(admin)} 的管理员身份吗？`,
          success: async (modalRes) => {
            if (modalRes.confirm) {
              if (!requireOwnerPermission()) return
              try {
                await groupApi.setAdmin({
                  group_id: currentGroup.value.groupID,
                  user_id: admin.userID,
                  is_admin: 0,
                })
                await loadAdmins()
                uni.showToast({ title: '已取消', icon: 'success' })
              } catch (e) {
                uni.showToast({ title: '操作失败', icon: 'none' })
              }
            }
          },
        })
      }
    },
  })
}
</script>

<style scoped>
.context-error-state,
.loading-state {
  display: flex;
  min-height: 220px;
  padding: 24px;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  text-align: center;
}
.loading-state { color: var(--im-muted); font-size: 14px; }
.state-title { color: var(--im-ink); font-size: 17px; font-weight: 600; }
.state-description { margin-top: 8px; color: var(--im-muted); font-size: 14px; }
.state-retry { min-width: 112px; min-height: 44px; margin-top: 18px; padding: 0 20px; border: 0; border-radius: 14px; color: #fff; background: var(--im-primary); font-size: 15px; line-height: 44px; }
.state-retry::after { border: 0; }
.manage-intro { display: flex; align-items: center; justify-content: space-between; padding: 28rpx 30rpx 6rpx; }.manage-title,.manage-desc { display: block; }.manage-title { color: var(--im-ink); font-size: 35rpx; font-weight: 550; }.manage-desc { margin-top: 7rpx; color: var(--im-muted); font-size: 21rpx; }.role-pill { padding: 8rpx 16rpx; border-radius: 999rpx; color: var(--im-primary); background: var(--im-primary-soft); font-size: 21rpx; font-weight: 550; }

.menu-section {
  overflow: hidden;
  background: rgba(255,255,255,.92);
  margin: 20rpx 24rpx;
  border: 1rpx solid rgba(23,71,255,.07);
  border-radius: 30rpx;
  box-shadow: 0 12rpx 34rpx rgba(7,38,112,.045);
}

.section-title {
  display: block;
  font-size: 26rpx;
  color: #74829b;
  padding: 20rpx 30rpx 8rpx;
}

.menu-item {
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 28rpx 30rpx;
  border-bottom: 1rpx solid #f3f7ff;
}

.menu-item:last-child {
  border-bottom: none;
}

.setting-item {
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 28rpx 30rpx;
  border-bottom: 1rpx solid #f3f7ff;
}

.setting-label {
  font-size: 30rpx;
  color: #0d1d3b;
  flex: 1;
}

.setting-copy {
  display: flex;
  flex: 1;
  min-width: 0;
  flex-direction: column;
}

.setting-desc {
  margin-top: 6rpx;
  color: #74829b;
  font-size: 22rpx;
}

.setting-value {
  margin-left: 20rpx;
  color: #74829b;
  font-size: 26rpx;
}

.menu-text {
  font-size: 30rpx;
  color: #0d1d3b;
  flex: 1;
}

.menu-arrow {
  font-size: 32rpx;
  color: #b9c5d9;
}

.member-item {
  display: flex;
  align-items: center;
  padding: 20rpx 30rpx;
  border-bottom: 1rpx solid #f3f7ff;
}

.member-item:last-child {
  border-bottom: none;
}

.member-info {
  flex: 1;
  margin-left: 16rpx;
}

.member-name {
  font-size: 28rpx;
  color: #0d1d3b;
}

.role-tag {
  font-size: 22rpx;
  padding: 2rpx 12rpx;
  border-radius: 8rpx;
}

.role-tag.admin {
  background: #e8f0fe;
  color: var(--im-primary);
}
@media (orientation: landscape) and (max-height: 500px) { .page-container { overflow-y: auto; }.manage-intro { padding: 8px 28px 2px; }.manage-title { font-size: 21px; }.manage-desc { margin-top: 2px; font-size: 12px; }.menu-section { margin: 7px 24px; }.setting-item,.menu-item { min-height: 54px; padding: 7px 18px; }.setting-label,.menu-text { font-size: 15px; }.setting-desc { margin-top: 2px; font-size: 12px; } }

/* Reference settings-card structure, wired to LINKX permission checks. */
.reference-subpage { height:100vh; height:100dvh; min-height:0; overflow:hidden; background:linear-gradient(180deg,#ebf3ff 0,#f4f8fd 42%,#f7fafc 100%); animation:reference-manage-enter .2s ease-out both; }
.manage-scroll { flex:1; min-height:0; box-sizing:border-box; }
.manage-intro { min-height:82px; margin:16px 16px 0; padding:16px 18px; border:1px solid rgba(255,255,255,.9); border-radius:24px; background:#fff; box-shadow:0 1px 3px rgba(15,23,42,.06); box-sizing:border-box; }
.manage-title { color:#0f172a; font-size:17px; font-weight:600; line-height:24px; }
.manage-desc { max-width:250px; margin-top:3px; color:#94a3b8; font-size:11px; line-height:16px; }
.role-pill { padding:4px 10px; border:1px solid #bfdbfe; border-radius:999px; color:#2563eb; background:#eff6ff; font-size:11px; font-weight:600; line-height:17px; }
.menu-section { margin:16px 16px 0; overflow:hidden; border:1px solid rgba(255,255,255,.9); border-radius:24px; background:#fff; box-shadow:0 1px 3px rgba(15,23,42,.06); }
.setting-item,.menu-item { display:flex; min-height:68px; padding:12px 16px; align-items:center; justify-content:space-between; border-bottom:1px solid #f1f5f9; box-sizing:border-box; }
.setting-item:last-child,.menu-item:last-child { border-bottom:0; }
.setting-main { display:flex; min-width:0; flex:1; align-items:center; }
.setting-icon { display:flex; width:40px; height:40px; margin-right:12px; align-items:center; justify-content:center; flex:0 0 40px; border-radius:14px; background:#eff6ff; }
.setting-icon image { width:19px; height:19px; }
.setting-copy { min-width:0; }
.setting-label,.menu-text { display:block; color:#1e293b; font-size:13px; font-weight:600; line-height:18px; }
.setting-desc { display:block; margin-top:2px; color:#94a3b8; font-size:11px; line-height:16px; }
.setting-end { display:flex; max-width:42%; margin-left:8px; align-items:center; }
.setting-end image,.menu-chevron { width:16px; height:16px; flex:0 0 16px; }
.setting-value { max-width:150px; margin:0 2px 0 0; overflow:hidden; color:#64748b; font-size:11px; font-weight:500; line-height:16px; text-overflow:ellipsis; white-space:nowrap; }
.setting-item :deep(.uni-switch-input) { transform:scale(.82); transform-origin:right center; }
.section-heading { display:flex; padding:14px 16px 8px; align-items:center; justify-content:space-between; }
.section-title { padding:0; color:#1e293b; font-size:12px; font-weight:600; line-height:18px; }
.section-tip { color:#94a3b8; font-size:10px; line-height:16px; }
.member-item { min-height:64px; padding:10px 16px; border-bottom:1px solid #f1f5f9; background:#fff; box-sizing:border-box; }
.member-item :deep(.avatar-wrapper),.member-item :deep(.avatar-img),.member-item :deep(.avatar-default) { width:44px!important; height:44px!important; border-radius:14px!important; }
.member-item :deep(.avatar-default) { font-size:15px!important; }
.member-info { min-width:0; margin-left:12px; }
.member-name { display:block; overflow:hidden; color:#1e293b; font-size:13px; font-weight:600; line-height:18px; text-overflow:ellipsis; white-space:nowrap; }
.role-tag { padding:2px 8px; border-radius:999px; font-size:10px; font-weight:600; line-height:16px; }
.role-tag.admin { color:#2563eb; background:#eff6ff; }
.menu-section:last-child { margin-bottom:calc(24px + env(safe-area-inset-bottom)); }
@keyframes reference-manage-enter { from { opacity:.65; transform:translateX(12px); } to { opacity:1; transform:translateX(0); } }
@media (orientation:landscape) and (max-height:500px) { .reference-subpage { overflow:hidden; }.manage-scroll { padding:8px 20px 12px; }.manage-intro,.menu-section { margin:0 0 8px; }.manage-intro { min-height:62px; padding:9px 14px; }.menu-section { display:grid; grid-template-columns:repeat(2,minmax(0,1fr)); }.setting-item,.menu-item { min-height:58px; padding:8px 12px; }.section-heading { grid-column:1/-1; }.member-item { min-height:58px; } }
</style>
