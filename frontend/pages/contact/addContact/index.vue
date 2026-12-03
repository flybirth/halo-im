<template>
  <view class="page-container">
    <NavBar :title="activeTab === 'user' ? '添加朋友' : '加入群聊'" back-label="返回" />

    <scroll-view class="add-scroll" scroll-y>
      <view class="add-content">
        <view class="tabs" aria-label="查找类型">
          <view class="tab-item" :class="{ active: activeTab === 'user' }" hover-class="tab-hover" @click="switchTab('user')">找人</view>
          <view class="tab-item" :class="{ active: activeTab === 'group' }" hover-class="tab-hover" @click="switchTab('group')">加群</view>
        </view>

        <view class="search-card" :class="{ focused: keyword }">
          <image class="search-icon" src="/static/icons/reference-search-blue.png" mode="aspectFit" />
          <input
            v-model="keyword"
            class="search-input"
            :maxlength="activeTab === 'group' ? 6 : 64"
            :placeholder="activeTab === 'user' ? '输入完整 LINKX号 / 账号' : '输入 6 位群邀请码'"
            confirm-type="search"
            @confirm="handleSearch"
          />
          <button class="search-btn" :disabled="loading || !keyword.trim()" @click="handleSearch">
            {{ loading ? '查找中' : '查找' }}
          </button>
        </view>

        <view class="search-privacy">
          <image src="/static/icons/reference-shield-blue.png" mode="aspectFit" />
          <text>{{ activeTab === 'user' ? '仅支持完整 LINKX号或账号，不按昵称或手机号匹配' : '群邀请码仅用于本次群聊查询' }}</text>
        </view>

        <view v-if="loading" class="status-card">
          <view class="status-spinner" />
          <text>正在查找...</text>
        </view>

        <view v-else-if="searchError" class="status-card status-error">
          <text>{{ searchError }}</text>
          <button @click="handleSearch">重新查找</button>
        </view>

        <view v-else-if="!searched" class="guide-card">
          <text class="guide-title">{{ activeTab === 'user' ? '查找新的朋友' : '通过邀请码加入群聊' }}</text>
          <view class="guide-row">
            <view class="guide-step">1</view>
            <view class="guide-copy">
              <text>{{ activeTab === 'user' ? '输入完整的 LINKX号或账号' : '输入管理员提供的 6 位邀请码' }}</text>
              <text>{{ activeTab === 'user' ? '只有准确信息才会返回对应用户' : '邀请码由群管理员创建并分享' }}</text>
            </view>
          </view>
          <view class="guide-row">
            <view class="guide-step">2</view>
            <view class="guide-copy">
              <text>{{ activeTab === 'user' ? '核对资料后发送申请' : '核对群资料后申请加入' }}</text>
              <text>{{ activeTab === 'user' ? '对方同意后即可开始聊天' : '是否需要审核由群加入规则决定' }}</text>
            </view>
          </view>
        </view>

        <view v-if="!loading && activeTab === 'user' && searchResults.length > 0" class="result-card">
          <text class="result-label">搜索结果</text>
          <view
            v-for="user in searchResults"
            :key="user.user_id"
            class="user-item"
            hover-class="result-row-hover"
            hover-stay-time="80"
            @click="goUserCard(user)"
          >
            <MyAvatar :src="user.avatar" :name="user.nickname || user.username" :user-id="user.user_id" :size="96" :round="false" />
            <view class="user-info">
              <view class="user-name-row">
                <text class="user-name text-ellipsis">{{ isOfficialCustomerService(user.user_id) ? 'LINKX 官方客服' : (user.nickname || user.username) }}</text>
                <OfficialBadge v-if="isOfficialCustomerService(user.user_id)" compact />
              </view>
              <text class="user-id text-ellipsis">LINKX号：{{ user.registration_no_masked || '—' }}</text>
            </view>
            <button class="result-action" @click.stop="goUserCard(user)">查看</button>
          </view>
        </view>

        <view v-if="!loading && activeTab === 'group' && groupResult" class="result-card">
          <text class="result-label">搜索结果</text>
          <view class="group-result">
            <MyAvatar :src="groupResult.avatar || ''" :name="groupResult.group_name" :size="96" :round="false" />
            <view class="group-info">
              <text class="group-name text-ellipsis">{{ groupResult.group_name }}</text>
              <text class="group-id text-ellipsis">群ID：{{ groupResult.group_id }}</text>
              <text class="group-rule text-ellipsis">{{ groupJoinRule }}</text>
            </view>
            <button
              class="result-action join-action"
              :disabled="joining || Number(groupResult.join_approval) === 2 || alreadyJoined"
              @click="handleJoinGroup"
            >
              {{ joinButtonText }}
            </button>
          </view>
        </view>

        <view v-if="searched && activeTab === 'user' && searchResults.length === 0 && !loading && !searchError" class="empty-card">
          <EmptyState text="未找到用户" hint="请检查是否输入了完整、准确的 LINKX号或账号" />
        </view>
        <view v-if="searched && activeTab === 'group' && !groupResult && !loading && !searchError" class="empty-card">
          <EmptyState text="未找到群聊" hint="请检查 6 位群邀请码" />
        </view>
      </view>
    </scroll-view>
  </view>
</template>

<script setup>
import { computed, ref } from 'vue'
import { onLoad } from '@dcloudio/uni-app'
import { searchUser } from '../../../api/user.js'
import * as groupApi from '../../../api/group.js'
import { joinGroup } from '@/composables/useIMSDK.js'
import { useContactStore } from '../../../store/contact.js'
import NavBar from '../../../components/NavBar/index.vue'
import MyAvatar from '../../../components/MyAvatar/index.vue'
import OfficialBadge from '../../../components/OfficialBadge/index.vue'
import EmptyState from '../../../components/EmptyState/index.vue'
import { isOfficialCustomerService } from '../../../utils/storage.js'

const keyword = ref('')
const searchResults = ref([])
const groupResult = ref(null)
const loading = ref(false)
const searched = ref(false)
const joining = ref(false)
const searchError = ref('')
const activeTab = ref('user')
const contactStore = useContactStore()

onLoad((query = {}) => {
  const inviteCode = normalizeInviteCode(query.invite_code || query.group_invite_code || '')
  if (query.tab === 'group' || inviteCode) activeTab.value = 'group'
  if (inviteCode) {
    keyword.value = inviteCode
    setTimeout(handleSearch, 0)
  }
})

const alreadyJoined = computed(() => {
  if (!groupResult.value) return false
  return contactStore.groupList.some((group) => group.groupID === groupResult.value.group_id)
})

const groupJoinRule = computed(() => {
  const approval = Number(groupResult.value?.join_approval)
  if (approval === 2) return '该群已关闭主动申请'
  if (approval === 1) return '加入该群需要管理员审核'
  return '可直接加入该群'
})

const joinButtonText = computed(() => {
  if (joining.value) return '提交中'
  if (alreadyJoined.value) return '已加入'
  if (Number(groupResult.value?.join_approval) === 2) return '禁止申请'
  return Number(groupResult.value?.join_approval) === 1 ? '申请加入' : '加入群聊'
})

function switchTab(tab) {
  activeTab.value = tab
  keyword.value = ''
  searchResults.value = []
  groupResult.value = null
  searched.value = false
  searchError.value = ''
}

function normalizeInviteCode(value) {
  const text = String(value || '').trim()
  const direct = text.match(/^[a-zA-Z0-9]{6}$/)
  if (direct) return direct[0].toUpperCase()
  try {
    const decoded = decodeURIComponent(text)
    const match = decoded.match(/(?:invite_code|group_invite_code)=([a-zA-Z0-9]{6})(?:\b|&|$)/i)
      || decoded.match(/linkx:\/\/group\/join\/([a-zA-Z0-9]{6})(?:\b|\/|$)/i)
    return match?.[1]?.toUpperCase() || ''
  } catch {
    return ''
  }
}

async function handleSearch() {
  if (!keyword.value.trim()) return
  if (activeTab.value === 'group' && !/^[a-zA-Z0-9]{6}$/.test(keyword.value.trim())) {
    uni.showToast({ title: '请输入6位群邀请码', icon: 'none' })
    return
  }
  loading.value = true
  searched.value = true
  searchError.value = ''
  try {
    if (activeTab.value === 'user') {
      const res = await searchUser(keyword.value.trim())
      searchResults.value = res.data?.data || []
    } else {
      const code = keyword.value.trim().toUpperCase()
      keyword.value = code
      const res = await groupApi.resolveGroupInviteCode(code)
      groupResult.value = res.data || null
      await contactStore.getGroupList()
    }
  } catch {
    if (activeTab.value === 'user') searchResults.value = []
    else groupResult.value = null
    searchError.value = '搜索失败，请检查网络后重试'
  } finally {
    loading.value = false
  }
}

async function handleJoinGroup() {
  if (!groupResult.value || joining.value || alreadyJoined.value) return
  if (Number(groupResult.value.join_approval) === 2) {
    uni.showToast({ title: '该群已关闭主动申请', icon: 'none' })
    return
  }

  joining.value = true
  try {
    await joinGroup({
      groupID: groupResult.value.group_id,
      reqMsg: '申请加入群聊',
      joinSource: 4,
    })
    if (Number(groupResult.value.join_approval) === 1) {
      uni.showToast({ title: '申请已提交', icon: 'success' })
    } else {
      await contactStore.getGroupList()
      uni.showToast({ title: '已加入群聊', icon: 'success' })
    }
  } catch (error) {
    uni.showToast({ title: error?.errMsg || error?.message || '加入失败', icon: 'none' })
  } finally {
    joining.value = false
  }
}

function goUserCard(user) {
  uni.navigateTo({ url: `/pages/common/userCard/index?user_id=${user.user_id}` })
}
</script>

<style scoped>
.page-container {
  display: flex;
  flex-direction: column;
  height: 100vh;
  height: 100dvh;
  overflow: hidden;
  color: var(--im-ink);
  background: linear-gradient(180deg, #ebf3ff 0%, #f4f8fd 44%, #f7fafc 100%);
}

.add-scroll { flex: 1; min-height: 0; }
.add-scroll :deep(.uni-scroll-view-content) { padding-bottom: calc(32px + env(safe-area-inset-bottom)); box-sizing: border-box; }
.add-content { padding: 16px; display: flex; flex-direction: column; gap: 16px; }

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
  min-height: 40px;
  display: flex;
  align-items: center;
  justify-content: center;
  border-radius: 12px;
  color: #64748b;
  font-size: 13px;
  font-weight: 600;
  transition: color .15s ease, background-color .15s ease, transform .15s ease;
}

.tab-item.active { color: #2563eb; background: #fff; box-shadow: 0 1px 3px rgba(15, 23, 42, .08); }
.tab-hover { transform: scale(.99); }

.search-card {
  min-height: 54px;
  padding: 4px 8px 4px 16px;
  display: flex;
  align-items: center;
  gap: 10px;
  border: 1px solid rgba(255, 255, 255, .9);
  border-radius: 16px;
  background: #fff;
  box-shadow: 0 1px 3px rgba(15, 23, 42, .08);
  box-sizing: border-box;
  transition: border-color .15s ease, box-shadow .15s ease;
}

.search-card.focused { border-color: #93c5fd; box-shadow: 0 0 0 3px rgba(59, 130, 246, .1); }
.search-icon { flex: 0 0 auto; width: 16px; height: 16px; }

.search-input {
  flex: 1;
  min-width: 0;
  height: 38px;
  padding: 0;
  color: #1e293b;
  font-family: var(--linkx-font-sans);
  font-size: 12px;
  line-height: 38px;
}

.search-btn {
  flex: 0 0 auto;
  min-width: 58px;
  min-height: 32px;
  margin: 0;
  padding: 0 14px;
  border: 0;
  border-radius: 12px;
  color: #fff;
  background: #2563eb;
  box-shadow: 0 1px 2px rgba(37, 99, 235, .2);
  font-size: 12px;
  font-weight: 600;
  line-height: 32px;
  transition: background-color .15s ease, transform .15s ease;
}

.search-btn::after { border: 0; }
.search-btn:active { transform: scale(.95); background: #1d4ed8; }
.search-btn[disabled] { color: #94a3b8; background: #f1f5f9; box-shadow: none; }

.search-privacy { margin-top: -8px; display: flex; align-items: center; justify-content: center; gap: 6px; color: #94a3b8; font-size: 12px; line-height: 17px; }
.search-privacy image { width: 14px; height: 14px; opacity: .7; }

.guide-card,
.result-card,
.status-card,
.empty-card {
  overflow: hidden;
  border: 1px solid rgba(255, 255, 255, .9);
  border-radius: 24px;
  background: #fff;
  box-shadow: 0 1px 3px rgba(15, 23, 42, .08);
}

.guide-card { padding: 20px; }
.guide-title, .result-label { display: block; color: #94a3b8; font-size: 12px; font-weight: 600; line-height: 17px; }
.guide-title { margin-bottom: 12px; color: #475569; }
.guide-row { padding: 10px 0; display: flex; align-items: center; gap: 12px; }
.guide-row + .guide-row { border-top: 1px solid #f1f5f9; }

.guide-step {
  flex: 0 0 auto;
  width: 40px;
  height: 40px;
  display: flex;
  align-items: center;
  justify-content: center;
  border-radius: 16px;
  color: #2563eb;
  background: #eff6ff;
  font-size: 14px;
  font-weight: 600;
}

.guide-copy { min-width: 0; display: flex; flex-direction: column; }
.guide-copy text:first-child { color: #1e293b; font-size: 14px; font-weight: 600; line-height: 20px; }
.guide-copy text:last-child { margin-top: 2px; color: #94a3b8; font-size: 12px; line-height: 17px; }

.result-label { padding: 16px 20px 8px; }
.user-item, .group-result { min-height: 80px; padding: 12px 20px 16px; display: flex; align-items: center; gap: 12px; transition: background-color .15s ease; }
.user-item + .user-item { border-top: 1px solid #f1f5f9; }
.result-row-hover { background: #f8fafc; }

.user-item :deep(.avatar-wrapper), .user-item :deep(.avatar-img), .user-item :deep(.avatar-default),
.group-result :deep(.avatar-wrapper), .group-result :deep(.avatar-img), .group-result :deep(.avatar-default) {
  width: 48px !important;
  height: 48px !important;
  border-radius: 16px !important;
  box-shadow: 0 1px 3px rgba(15, 23, 42, .1) !important;
}

.user-info, .group-info { flex: 1; min-width: 0; display: flex; flex-direction: column; }
.user-name-row { display: flex; align-items: center; gap: 6px; }
.user-name, .group-name { color: #0f172a; font-size: 14px; font-weight: 600; line-height: 20px; }
.user-id, .group-id, .group-rule { margin-top: 2px; color: #94a3b8; font-size: 12px; line-height: 17px; }
.group-rule { color: #64748b; }

.result-action {
  flex: 0 0 auto;
  min-width: 58px;
  min-height: 36px;
  margin: 0;
  padding: 0 14px;
  border: 0;
  border-radius: 12px;
  color: #fff;
  background: #2563eb;
  font-size: 12px;
  font-weight: 600;
  line-height: 36px;
  transition: transform .15s ease, background-color .15s ease;
}

.result-action::after { border: 0; }
.result-action:active { transform: scale(.95); background: #1d4ed8; }
.result-action[disabled] { color: #94a3b8; background: #f1f5f9; }
.join-action { max-width: 88px; padding: 0 10px; }

.status-card { min-height: 132px; padding: 24px; display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 12px; color: #64748b; font-size: 13px; }
.status-spinner { width: 24px; height: 24px; border: 3px solid #dbeafe; border-top-color: #2563eb; border-radius: 50%; animation: spin .8s linear infinite; }
.status-error button { min-width: 92px; min-height: 40px; margin: 0; border: 0; border-radius: 12px; color: #fff; background: #2563eb; font-size: 12px; }
.empty-card :deep(.empty-state) { padding: 64px 20px; }

@keyframes spin { to { transform: rotate(360deg); } }

@media (orientation: landscape) and (max-height: 500px) {
  .add-content { padding: 10px 16px 18px; display: grid; grid-template-columns: minmax(260px, .85fr) minmax(0, 1.15fr); gap: 10px 14px; align-items: start; }
  .tabs, .search-card, .search-privacy { grid-column: 1; }
  .guide-card, .result-card, .status-card, .empty-card { grid-column: 2; grid-row: 1 / span 4; }
}
</style>
