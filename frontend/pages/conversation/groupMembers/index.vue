<template>
  <view class="page-container reference-subpage">
    <NavBar :title="pageTitle" />

    <view v-if="contextError" class="context-error-state">
      <text class="state-title">群成员暂时不可用</text>
      <text class="state-description">{{ contextError }}</text>
      <button class="state-retry" @click="retryLoadMembers">{{ activeGroupID ? '重新加载' : '返回' }}</button>
    </view>

    <template v-else>
    <view v-if="mode !== 'invite'" class="members-overview"><view><text class="overview-title">{{ mode === 'normal' ? '群组成员' : pageTitle }}</text><text class="overview-desc">{{ mode === 'normal' ? `${members.length} 位成员共同参与当前群聊` : '搜索并选择符合条件的成员' }}</text></view><text class="overview-count">{{ filteredMembers.length }}</text></view>
    <view v-if="mode !== 'invite'" class="member-filter"><image class="filter-icon" src="/static/icons/reference-search.png" mode="aspectFit" /><input v-model="memberKeyword" placeholder="搜索群昵称" confirm-type="search" /><text v-if="memberKeyword" @click="memberKeyword = ''">×</text></view>
    <!-- 邀请模式：搜索框 -->
    <view v-if="mode === 'invite'" class="search-bar">
      <input
        v-model="searchKeyword"
        class="search-input"
        placeholder="输入 LINKX号或昵称搜索"
        confirm-type="search"
        @confirm="searchUserApi"
      />
      <text class="search-btn" @click="searchUserApi">搜索</text>
    </view>

    <!-- 邀请模式：搜索结果 -->
    <scroll-view v-if="mode === 'invite'" class="search-result invite-list" scroll-y>
      <view v-if="inviteLoading" class="loading-state">正在加载好友列表...</view>
      <view v-else-if="inviteLoadError" class="loading-state"><text>好友列表加载失败</text><button class="state-retry" @click="loadInviteFriends">重新加载</button></view>
      <EmptyState v-else-if="filteredInviteFriends.length === 0 && searchResult.length === 0" :text="inviteKeyword ? '没有匹配的可邀请好友' : '暂无可邀请好友'" />
      <view v-for="friend in filteredInviteFriends" :key="inviteUserId(friend)" class="member-item" :class="{ selected: isInviteSelected(friend) }" @click="toggleInvite(friend)">
        <MyAvatar :src="friend.faceURL" :name="inviteDisplayName(friend)" :user-id="inviteUserId(friend)" :size="88" />
        <view class="member-info"><view class="member-name">{{ inviteDisplayName(friend) }}</view><view class="member-id">好友</view></view>
        <text class="invite-btn">{{ isInviteSelected(friend) ? '已选择' : '选择' }}</text>
      </view>
      <view v-for="user in searchResult" :key="user.user_id" class="member-item" :class="{ selected: isInviteSelected(user) }" @click="toggleInvite(user)">
        <MyAvatar :src="user.avatar" :name="user.nickname" :size="88" />
        <view class="member-info"><view class="member-name">{{ user.nickname }}</view><view class="member-id">搜索结果</view></view>
        <text class="invite-btn">{{ isInviteSelected(user) ? '已选择' : '选择' }}</text>
      </view>
    </scroll-view>
    <view v-if="mode === 'invite'" class="invite-footer"><text>已选择 {{ selectedInviteUsers.length }} 人</text><button :disabled="!selectedInviteUsers.length || inviting" @click="confirmInvite">{{ inviting ? '邀请中...' : '确认邀请' }}</button></view>

    <!-- 转让模式：提示 -->
    <view v-if="mode === 'transfer'" class="tip-bar">
      <text class="tip-text">选择一位成员转让群主</text>
    </view>

    <!-- 设置管理员模式：提示 -->
    <view v-if="mode === 'setAdmin'" class="tip-bar">
      <text class="tip-text">点击普通成员可设为管理员，点击管理员可取消</text>
    </view>

    <scroll-view class="member-list" scroll-y v-if="mode !== 'invite'">
      <view v-if="loading" class="loading-state">正在加载群成员...</view>
      <view v-else-if="filteredMembers.length === 0">
        <EmptyState :text="memberKeyword ? '没有匹配的群成员' : '暂无成员'" />
      </view>

      <view
        v-for="member in filteredMembers"
        :key="member.userID"
        class="member-item"
        @click="onMemberClick(member)"
        @longpress="onLongPress(member)"
      >
        <MyAvatar :src="member.faceURL" :name="memberDisplayName(member)" :size="88" />
        <view class="member-info">
          <view><text class="member-name">{{ memberDisplayName(member) }}</text><text class="member-id">{{ memberRoleLabel(member) }}</text></view>
          <view class="member-badges"><text v-if="memberRole(member) === 100" class="role-tag owner">群主</text><text v-else-if="memberRole(member) === 60" class="role-tag admin">管理员</text><text v-if="isMemberMuted(member)" class="role-tag muted">禁言中</text></view>
        </view>
      </view>
    </scroll-view>
    </template>
  </view>
</template>

<script setup>
import { ref, computed, watch } from 'vue'
import { onLoad } from '@dcloudio/uni-app'
import {
  getGroupMemberList,
  getUsersInfo,
} from '@/composables/useIMSDK.js'
import { searchByGroup } from '../../../api/user.js'
import { accessErrorMessage } from '../../../utils/accessError.js'
import { storeToRefs } from 'pinia'
import { useConversationStore } from '../../../store/conversation.js'
import { useContactStore } from '../../../store/contact.js'
import * as groupApi from '../../../api/group.js'
import {
  canOpenGroupMemberProfile,
  groupMemberDisplayName,
  groupMemberSearchText,
  isGroupDiscoveryDisabled,
  parseGroupMemberPolicy,
} from '../../../utils/groupMemberPolicy.js'
import NavBar from '../../../components/NavBar/index.vue'
import MyAvatar from '../../../components/MyAvatar/index.vue'
import EmptyState from '../../../components/EmptyState/index.vue'

const conversationStore = useConversationStore()
const contactStore = useContactStore()
const { friendList } = storeToRefs(contactStore)
const { currentGroup, currentMemberInGroup } = storeToRefs(conversationStore)

const members = ref([])
const loading = ref(true)
const mode = ref('normal') // normal | invite | transfer | setAdmin
const searchKeyword = ref('')
const searchResult = ref([])
const inviteKeyword = ref('')
const inviteLoading = ref(false)
const inviteLoadError = ref(false)
const inviting = ref(false)
const selectedInviteUsers = ref([])
const memberKeyword = ref('')
const activeGroupID = ref('')
const contextError = ref('')
const roleUpdatingUserID = ref('')
const groupMemberPolicies = ref(new Map())
const groupPolicyDisabled = ref(null)
const groupDiscoveryDisabled = computed(() => isGroupDiscoveryDisabled(
  currentGroup.value,
  groupPolicyDisabled.value,
))
const filteredMembers = computed(() => {
  const keyword = memberKeyword.value.trim().toLowerCase()
  if (!keyword) return members.value
  return members.value.filter((member) => groupMemberSearchText(
    member,
    groupMemberPolicies.value,
    groupDiscoveryDisabled.value,
  ).includes(keyword))
})
const inviteIDsInGroup = computed(() => new Set(members.value.map((m) => String(m.userID || m.user_id || ''))))
const filteredInviteFriends = computed(() => {
  const keyword = inviteKeyword.value.trim().toLowerCase()
  return friendList.value.filter((friend) => {
    const id = inviteUserId(friend)
    if (!id || inviteIDsInGroup.value.has(id)) return false
    return !keyword || [friend.remark, friend.nickname, id].some((v) => String(v || '').toLowerCase().includes(keyword))
  })
})
const friendIDs = computed(() => new Set(friendList.value.map(inviteUserId).filter(Boolean)))

const pageTitle = computed(() => {
  if (mode.value === 'invite') return '邀请成员'
  if (mode.value === 'transfer') return '转让群主'
  if (mode.value === 'setAdmin') return '设置群管理员'
  return '群成员'
})

function roleAllowsMode(targetMode, roleLevel) {
  const role = Number(roleLevel || 0)
  if (targetMode === 'normal') return true
  if (targetMode === 'invite') return role > 0
  if (targetMode === 'transfer' || targetMode === 'setAdmin') return role === 100
  return false
}

function requireModePermission(showFeedback = true) {
  if (roleAllowsMode(mode.value, currentMemberInGroup.value?.roleLevel)) return true
  contextError.value = '当前账号没有权限执行此群成员操作'
  if (showFeedback) uni.showToast({ title: '权限已变更，请返回重试', icon: 'none' })
  return false
}

function canManageMember(member) {
  const myRole = Number(currentMemberInGroup.value?.roleLevel || 0)
  const targetRole = Number(member?.roleLevel || 0)
  return mode.value === 'normal' && myRole >= 60 && targetRole < myRole
}

function memberRole(member) {
  return Number(member?.roleLevel || 0)
}

function memberRoleLabel(member) {
  const role = memberRole(member)
  if (role === 100) return '群主'
  if (role === 60) return '群管理员'
  return '群成员'
}

function memberDisplayName(member) {
  return groupMemberDisplayName(member, groupMemberPolicies.value, groupDiscoveryDisabled.value)
}

function canOpenMemberProfile(member) {
  if (groupPolicyDisabled.value === null) return false
  return canOpenGroupMemberProfile(member, groupMemberPolicies.value, groupDiscoveryDisabled.value)
}

watch(
  () => currentMemberInGroup.value?.roleLevel,
  () => {
    if (activeGroupID.value && mode.value !== 'normal') requireModePermission(false)
  },
)

onLoad(async (query) => {
  mode.value = ['normal', 'invite', 'transfer', 'setAdmin'].includes(query.mode) ? query.mode : 'normal'
  activeGroupID.value = query.groupID || query.group_id || currentGroup.value?.groupID || ''
  if (!activeGroupID.value) {
    loading.value = false
    contextError.value = '群聊信息已失效，请返回后重新进入'
    return
  }
  if (currentGroup.value?.groupID !== activeGroupID.value) currentGroup.value = null
  currentMemberInGroup.value = null
  await Promise.allSettled([
    conversationStore.getCurrentGroup(activeGroupID.value),
    conversationStore.getCurrentMemberInGroup(activeGroupID.value),
  ])
  if (!requireModePermission(false)) {
    loading.value = false
    return
  }
  await loadMembers()
  if (mode.value === 'invite') await loadInviteFriends()
})

async function loadInviteFriends() {
  inviteLoading.value = true
  inviteLoadError.value = false
  try { await contactStore.getFriendList() } catch { inviteLoadError.value = true } finally { inviteLoading.value = false }
}
function inviteUserId(user) { return String(user?.friendUserID || user?.userID || user?.user_id || '') }
function inviteDisplayName(user) { return user?.remark || user?.nickname || inviteUserId(user) }
function isInviteSelected(user) { return selectedInviteUsers.value.some((item) => inviteUserId(item) === inviteUserId(user)) }
function toggleInvite(user) {
  const id = inviteUserId(user); if (!id || inviteIDsInGroup.value.has(id)) return
  const index = selectedInviteUsers.value.findIndex((item) => inviteUserId(item) === id)
  if (index >= 0) selectedInviteUsers.value.splice(index, 1)
  else selectedInviteUsers.value.push(user)
}

async function loadMembers() {
  if (!activeGroupID.value) return
  loading.value = true
  contextError.value = ''
  groupMemberPolicies.value = new Map()
  groupPolicyDisabled.value = null
  try {
    const [sdkResult, policyResult] = await Promise.allSettled([
      getGroupMemberList({
        groupID: activeGroupID.value,
        filter: 0,
        offset: 0,
        count: 500,
      }),
      groupApi.getGroupMembers(activeGroupID.value, 1, 500),
    ])
    if (sdkResult.status !== 'fulfilled') throw sdkResult.reason
    const data = sdkResult.value?.data || sdkResult.value
    if (!Array.isArray(data)) throw new Error('invalid group member response')
    members.value = data
    if (policyResult.status === 'fulfilled') {
      const parsed = parseGroupMemberPolicy(policyResult.value)
      groupMemberPolicies.value = parsed.map
      groupPolicyDisabled.value = parsed.disabled
    }
  } catch {
    contextError.value = '群成员加载失败，请检查网络后重试'
  } finally {
    loading.value = false
  }
}

async function retryLoadMembers() {
  if (!activeGroupID.value) {
    uni.navigateBack()
    return
  }
  if (mode.value !== 'normal') {
    loading.value = true
    contextError.value = ''
    currentMemberInGroup.value = null
    await conversationStore.getCurrentMemberInGroup(activeGroupID.value)
    if (!requireModePermission(false)) {
      loading.value = false
      return
    }
  }
  await loadMembers()
}

function onMemberClick(member) {
  if (mode.value === 'transfer') {
    if (!requireModePermission()) return
    confirmTransfer(member)
  } else if (mode.value === 'setAdmin') {
    if (!requireModePermission()) return
    confirmSetAdmin(member)
  } else if (mode.value === 'normal' && canOpenMemberProfile(member)) {
    uni.navigateTo({
      url: `/pages/common/userCard/index?user_id=${encodeURIComponent(member.userID)}&source=group&group_id=${encodeURIComponent(activeGroupID.value)}`,
    })
  }
}

// 搜索用户（邀请模式）
async function searchUserApi() {
  if (!requireModePermission()) return
  inviteKeyword.value = searchKeyword.value
  if (!searchKeyword.value.trim()) { searchResult.value = []; return }
  searchResult.value = []
  try {
    const res = await searchByGroup(searchKeyword.value.trim(), activeGroupID.value, { silent: true })
     const users = res.data || []
    if (users.length > 0) {
      searchResult.value = users.filter((user) => !inviteIDsInGroup.value.has(inviteUserId(user)) && !friendIDs.value.has(inviteUserId(user)))
    } else {
      uni.showToast({ title: '未找到该用户', icon: 'none' })
    }
  } catch (e) {
    uni.showToast({ title: accessErrorMessage(e) || e.message || '搜索失败', icon: 'none' })
  }
}

// 邀请成员
async function confirmInvite() {
  if (!requireModePermission()) return
  if (inviting.value || !selectedInviteUsers.value.length) return
  inviting.value = true
  const targets = [...selectedInviteUsers.value]
  const failed = []
  let succeeded = 0
  try {
    for (const user of targets) {
      try {
        await groupApi.addMember({ group_id: activeGroupID.value, user_id: inviteUserId(user) })
        succeeded += 1
      } catch (error) {
        failed.push({ user, reason: error?.message || '邀请失败' })
      }
    }
    selectedInviteUsers.value = failed.map((item) => item.user)
    await Promise.allSettled([loadMembers(), conversationStore.getCurrentGroup(activeGroupID.value)])
    if (!failed.length) {
      searchResult.value = []; searchKeyword.value = ''; inviteKeyword.value = ''
      uni.showToast({ title: `已邀请 ${succeeded} 人`, icon: 'success' })
    } else {
      const detail = failed.slice(0, 3).map((item) => `${inviteDisplayName(item.user)}：${item.reason}`).join('\n')
      uni.showModal({ title: `成功 ${succeeded} 人，失败 ${failed.length} 人`, content: detail, showCancel: false })
    }
  } finally {
    inviting.value = false
  }
}

// 转让群主
function confirmTransfer(member) {
  if (!requireModePermission()) return
  if (Number(member?.roleLevel || 0) === 100) {
    uni.showToast({ title: '不能转让给自己', icon: 'none' })
    return
  }
  uni.showModal({
    title: '转让群主',
    content: `确定将群主转让给 ${memberDisplayName(member)} 吗？`,
    success: async (res) => {
      if (res.confirm) {
        if (!requireModePermission()) return
        try {
          await groupApi.transferOwner({
            group_id: activeGroupID.value,
            user_id: member.userID,
          })
          // 刷新群信息和当前用户角色
          await conversationStore.getCurrentGroup(activeGroupID.value)
          await conversationStore.getCurrentMemberInGroup(activeGroupID.value)
          uni.showToast({ title: '已转让', icon: 'success' })
          setTimeout(() => {
            uni.navigateBack({ delta: 2 })
          }, 500)
        } catch (e) {
          uni.showToast({ title: e.message || '转让失败', icon: 'none' })
        }
      }
    },
  })
}

function confirmSetAdmin(member) {
  if (!requireModePermission()) return
  const role = Number(member?.roleLevel || 0)
  if (role === 100) {
    uni.showToast({ title: '不能修改群主角色', icon: 'none' })
    return
  }
  if (roleUpdatingUserID.value) return
  const isAdmin = role === 60
  const nextAdminValue = isAdmin ? 0 : 1
  const actionLabel = isAdmin ? '取消管理员' : '设置管理员'
  uni.showModal({
    title: actionLabel,
    content: isAdmin
      ? `确定取消 ${memberDisplayName(member)} 的管理员身份吗？`
      : `确定设置 ${memberDisplayName(member)} 为管理员吗？`,
    success: async (res) => {
      if (res.confirm) {
        if (!requireModePermission()) return
        roleUpdatingUserID.value = member.userID
        try {
          await groupApi.setAdmin({
            group_id: activeGroupID.value,
            user_id: member.userID,
            is_admin: nextAdminValue,
          })
          await loadMembers()
          uni.showToast({ title: isAdmin ? '已取消管理员' : '设置管理员成功', icon: 'success' })
        } catch (e) {
          uni.showToast({ title: e.message || `${actionLabel}失败`, icon: 'none' })
        } finally {
          roleUpdatingUserID.value = ''
        }
      }
    },
  })
}

// 长按管理成员
function onLongPress(member) {
  if (!canManageMember(member)) return

  const muted = isMemberMuted(member)
  const actions = muted
    ? [{ label: '解除禁言', type: 'unmute' }, { label: '移出群聊', type: 'remove' }]
    : [
        { label: '禁言10分钟', type: 'mute', seconds: 600 },
        { label: '禁言1小时', type: 'mute', seconds: 3600 },
        { label: '禁言24小时', type: 'mute', seconds: 86400 },
        { label: '移出群聊', type: 'remove' },
      ]

  uni.showActionSheet({
    itemList: actions.map(item => item.label),
    success: async (res) => {
      const action = actions[res.tapIndex]
      if (!action || !canManageMember(member)) {
        if (action) uni.showToast({ title: '权限已变更，操作已取消', icon: 'none' })
        return
      }
      if (action.type === 'remove') {
        confirmRemoveMember(member)
        return
      }
      await applyMemberMute(member, action)
    },
  })
}

function confirmRemoveMember(member) {
  uni.showModal({
    title: '移出群聊',
    content: `移出后，${memberDisplayName(member)} 将无法继续查看或参与本群。确认移出吗？`,
    confirmText: '移出',
    confirmColor: '#c83f49',
    cancelText: '取消',
    success: async (res) => {
      if (!res.confirm) return
      if (!canManageMember(member)) {
        uni.showToast({ title: '权限已变更，操作已取消', icon: 'none' })
        return
      }
      try {
        await groupApi.removeMember({
          group_id: activeGroupID.value,
          user_id: member.userID,
        })
        members.value = members.value.filter((item) => item.userID !== member.userID)
        await conversationStore.getCurrentGroup(activeGroupID.value)
        uni.showToast({ title: '已移出群聊', icon: 'success' })
      } catch (error) {
        uni.showToast({ title: error?.message || '移出失败', icon: 'none' })
      }
    },
  })
}

async function applyMemberMute(member, action) {
  if (!canManageMember(member)) return
  try {
    const shouldMute = action.type === 'mute'
    await groupApi.setMemberMute({
      group_id: activeGroupID.value,
      user_id: member.userID,
      is_muted: shouldMute,
      muted_seconds: shouldMute ? action.seconds : 0,
    })
    member.muteEndTime = shouldMute
      ? Math.floor(Date.now() / 1000) + action.seconds
      : 0
    uni.showToast({ title: shouldMute ? `已${action.label}` : '已解除禁言', icon: 'success' })
  } catch (error) {
    uni.showToast({ title: error?.message || '操作失败', icon: 'none' })
  }
}

function isMemberMuted(member) {
  return Number(member?.muteEndTime || 0) > Math.floor(Date.now() / 1000)
}
</script>

<style scoped>
.context-error-state,
.loading-state { display: flex; flex-direction: column; align-items: center; justify-content: center; min-height: 220px; padding: 24px; text-align: center; }
.loading-state { color: var(--im-muted); font-size: 14px; }
.state-title { color: var(--im-ink); font-size: 17px; font-weight: 600; }
.state-description { margin-top: 8px; color: var(--im-muted); font-size: 14px; }
.state-retry { min-width: 112px; min-height: 44px; margin-top: 18px; padding: 0 20px; border: 0; border-radius: 14px; color: #fff; background: var(--im-primary); font-size: 15px; line-height: 44px; }
.state-retry::after { border: 0; }
.members-overview { display: flex; align-items: center; justify-content: space-between; padding: 26rpx 28rpx 12rpx; }.overview-title,.overview-desc { display: block; }.overview-title { color: var(--im-ink); font-size: 34rpx; font-weight: 550; }.overview-desc { margin-top: 6rpx; color: var(--im-muted); font-size: 21rpx; }.overview-count { min-width: 66rpx; height: 66rpx; display: flex; align-items: center; justify-content: center; border-radius: 22rpx; color: var(--im-primary); background: var(--im-primary-soft); font-size: 28rpx; font-weight: 600; }
.member-filter { min-height: 48px; margin: 8rpx 24rpx 14rpx; padding: 0 18rpx; display: flex; align-items: center; border: 1rpx solid rgba(36,83,158,.09); border-radius: 999rpx; background: rgba(255,255,255,.86); box-shadow: 0 10rpx 28rpx rgba(7,38,112,.05); }.member-filter input { flex: 1; min-width: 0; height: 46px; margin-left: 16rpx; }.member-filter > text { width: 44px; height: 44px; display: flex; align-items: center; justify-content: center; color: var(--im-muted); font-size: 34rpx; }.filter-icon { width: 30rpx; height: 30rpx; display: block; opacity: .68; }

.search-bar {
  display: flex;
  align-items: center;
  padding: 16rpx 24rpx;
  background: #ffffff;
  border-bottom: 1rpx solid #edf3fb;
}

.search-input {
  flex: 1;
  height: 72rpx;
  background: #f3f7ff;
  border-radius: 36rpx;
  padding: 0 28rpx;
  font-size: 28rpx;
}

.search-btn {
  margin-left: 16rpx;
  font-size: 28rpx;
  color: #3265ff;
  font-weight: 500;
}

.search-result {
  background: #f9f9f9;
  border-bottom: 1rpx solid #edf3fb;
}

.tip-bar {
  padding: 20rpx 30rpx;
  background: #fff9ed;
}

.tip-text {
  font-size: 26rpx;
  color: #ff976a;
}

.member-list {
  flex: 1;
  min-height: 0;
  padding: 0 24rpx 24rpx;
  box-sizing: border-box;
}

.member-item {
  display: flex;
  align-items: center;
  min-height: 98rpx;
  padding: 18rpx 22rpx;
  margin-bottom: 10rpx;
  background: rgba(255,255,255,.88);
  border: 1rpx solid rgba(23,71,255,.07);
  border-radius: 24rpx;
  box-shadow: 0 9rpx 24rpx rgba(7,38,112,.035);
}

.member-info {
  flex: 1;
  display: flex;
  align-items: center;
  margin-left: 20rpx;
}

.member-name {
  font-size: 30rpx;
  color: #0d1d3b;
}

.member-id {
  font-size: 24rpx;
  color: #74829b;
  display: block;
  margin-top: 3rpx;
}

.invite-btn {
  font-size: 26rpx;
  color: #3265ff;
  font-weight: 500;
  padding: 8rpx 24rpx;
  border: 1rpx solid #3265ff;
  border-radius: 24rpx;
}

.role-tag {
  font-size: 22rpx;
  padding: 2rpx 12rpx;
  border-radius: 8rpx;
  margin-left: 12rpx;
}

.role-tag.owner {
  background: #fff0e0;
  color: #ff976a;
}

.role-tag.admin {
  background: #e8f0fe;
  color: var(--im-primary);
}

.role-tag.muted {
  background: #fff1f0;
  color: #ee0a24;
}
@media (orientation: landscape) and (max-height: 500px) { .members-overview { padding: 7px 28px 3px; }.overview-title { font-size: 20px; }.overview-desc { margin-top: 1px; font-size: 12px; }.overview-count { min-width: 44px; height: 44px; }.member-filter { min-height: 44px; margin: 4px 28px 6px; }.member-filter input { height: 42px; }.member-list { height: 0; padding: 0 28px 10px; }.member-item { min-height: 58px; padding: 7px 14px; margin-bottom: 6px; }.member-name { font-size: 15px; }.member-id { font-size: 12px; } }

/* Reference member-list treatment with LINKX permissions and APIs preserved. */
.reference-subpage { height:100vh; height:100dvh; min-height:0; overflow:hidden; background:linear-gradient(180deg,#ebf3ff 0,#f4f8fd 42%,#f7fafc 100%); animation:reference-members-enter .2s ease-out both; }
.members-overview { min-height:68px; margin:14px 16px 10px; padding:14px 16px; border:1px solid rgba(255,255,255,.9); border-radius:20px; background:#fff; box-shadow:0 1px 3px rgba(15,23,42,.06); box-sizing:border-box; }
.overview-title { color:#0f172a; font-size:16px; font-weight:600; line-height:22px; }
.overview-desc { margin-top:2px; color:#94a3b8; font-size:11px; line-height:16px; }
.overview-count { min-width:40px; height:40px; padding:0 10px; border-radius:14px; color:#2563eb; background:#eff6ff; font-size:14px; font-weight:600; box-sizing:border-box; }
.member-filter,.search-bar { height:44px; min-height:44px; margin:0 16px 12px; padding:0 14px; border:1px solid #e2e8f0; border-radius:14px; background:rgba(255,255,255,.92); box-shadow:0 1px 2px rgba(15,23,42,.03); box-sizing:border-box; }
.member-filter input { height:42px; margin-left:10px; color:#1e293b; font-size:13px; }
.member-filter > text { width:36px; height:36px; color:#94a3b8; font-size:22px; }
.filter-icon { width:17px; height:17px; opacity:1; }
.search-bar { display:flex; align-items:center; }
.search-input { height:42px; padding:0; border:0!important; border-radius:0; background:transparent!important; box-shadow:none!important; color:#1e293b; font-size:13px; }
.search-btn { min-height:0!important; margin-left:12px; padding:0; color:#2563eb!important; background:transparent!important; box-shadow:none!important; font-size:13px; font-weight:600; }
.search-result,.member-list { flex:1; min-height:0; height:auto; margin:0 16px 16px; padding:0; overflow:hidden; border:1px solid #f1f5f9; border-radius:24px; background:#fff; box-shadow:0 1px 3px rgba(15,23,42,.06); box-sizing:border-box; }
.tip-bar { margin:0 16px 12px; padding:10px 14px; border:1px solid #dbeafe; border-radius:12px; background:#eff6ff; }
.tip-text { color:#2563eb; font-size:12px; font-weight:500; line-height:18px; }
.member-item { min-height:64px; margin:0; padding:10px 14px; border:0; border-bottom:1px solid #f1f5f9; border-radius:0; background:#fff; box-shadow:none; box-sizing:border-box; transition:background-color .15s ease,transform .15s ease; }
.member-item:last-child { border-bottom:0; }
.member-item:active { background:#f8fafc; transform:scale(.995); }
.member-item :deep(.avatar-wrapper),.member-item :deep(.avatar-img),.member-item :deep(.avatar-default) { width:44px!important; height:44px!important; border-radius:14px!important; }
.member-item :deep(.avatar-default) { font-size:15px!important; }
.member-info { min-width:0; margin-left:12px; }
.member-info > view:first-child { min-width:0; }
.member-name { display:block; max-width:180px; overflow:hidden; color:#1e293b; font-size:13px; font-weight:600; line-height:18px; text-overflow:ellipsis; white-space:nowrap; }
.member-id { max-width:210px; margin-top:1px; overflow:hidden; color:#94a3b8; font-size:11px; line-height:16px; text-overflow:ellipsis; white-space:nowrap; }
.member-badges { display:flex; margin-left:auto; align-items:center; justify-content:flex-end; gap:5px; }
.role-tag { margin:0; padding:2px 7px; border-radius:999px; font-size:10px; font-weight:600; line-height:15px; white-space:nowrap; }
.role-tag.owner { color:#b45309; background:#fffbeb; }
.role-tag.admin { color:#2563eb; background:#eff6ff; }
.role-tag.muted { color:#e11d48; background:#fff1f2; }
.invite-btn { padding:5px 12px; border:1px solid #bfdbfe; border-radius:10px; color:#2563eb; background:#eff6ff; font-size:12px; font-weight:600; }
.invite-footer { min-height:68px; padding:10px 16px calc(10px + env(safe-area-inset-bottom)); display:flex; align-items:center; justify-content:space-between; gap:12px; border-top:1px solid #e2e8f0; background:#fff; box-sizing:border-box; color:#64748b; font-size:12px; }
.invite-footer button { min-width:112px; min-height:44px; margin:0; padding:0 16px; border:0; border-radius:14px; color:#fff; background:#2563eb; font-size:12px; line-height:44px; }
.invite-footer button[disabled] { color:#94a3b8; background:#e2e8f0; }
.loading-state { min-height:180px; color:#64748b; font-size:13px; }
@keyframes reference-members-enter { from { opacity:.65; transform:translateX(12px); } to { opacity:1; transform:translateX(0); } }
@media (orientation:landscape) and (max-height:500px) { .members-overview { min-height:52px; margin:8px 20px 6px; padding:8px 14px; }.member-filter,.search-bar { margin:0 20px 6px; }.member-list,.search-result { margin:0 20px 8px; }.member-item { min-height:58px; padding:7px 14px; } }
</style>
