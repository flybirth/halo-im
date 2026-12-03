<template>
  <view class="friend-page">
    <NavBar title="好友列表" />
    <view class="friend-heading"><view><text>全部好友</text><text>共 {{ friendList.length }} 位联系人</text></view><text>{{ filteredFriends.length }}</text></view>
    <view class="friend-search"><image src="/static/icons/reference-search.png" mode="aspectFit" /><input v-model="keyword" placeholder="搜索好友、备注或 LINKX 号" /><button v-if="keyword" aria-label="清除搜索" @click="keyword = ''"><image src="/static/icons/reference-x-grey.png" mode="aspectFit" /></button></view>

    <scroll-view class="friend-list" scroll-y>
      <view v-if="loading" class="list-state"><view class="loading-ring" /><text>正在加载好友列表...</text></view>
      <view v-else-if="loadError" class="list-state"><view class="error-symbol">!</view><text>好友列表加载失败</text><text>{{ loadError }}</text><button @click="loadFriends">重新加载</button></view>
      <view v-else-if="friendSections.length === 0" class="list-state"><view class="empty-symbol"><image src="/static/icons/reference-users-indigo.png" mode="aspectFit" /></view><text>{{ keyword ? '没有找到匹配好友' : '暂无好友' }}</text><text>{{ keyword ? '请尝试其他昵称、备注或 LINKX 号' : '添加好友后会显示在这里' }}</text></view>
      <view v-else class="sections">
        <view v-for="section in friendSections" :key="section.label" class="friend-section">
          <text class="section-label">{{ section.label }}</text>
          <view class="section-card">
            <view v-for="friend in section.items" :key="friend.friendUserID || friend.userID" class="friend-item" @click="goUserCard(friend)">
              <MyAvatar class="friend-avatar" :src="friend.faceURL" :name="friend.remark || friend.nickname" :user-id="friend.friendUserID || friend.userID" :size="88" />
              <view class="friend-info"><view><text class="friend-name">{{ friend.remark || friend.nickname || friend.friendUserID }}</text><text v-if="friend.remark && friend.nickname" class="friend-nickname">{{ friend.nickname }}</text></view><text class="friend-subtitle">{{ friend.signature || 'LINKX 联系人' }}</text></view>
              <image class="friend-chevron" src="/static/icons/reference-chevron-right.png" mode="aspectFit" />
            </view>
          </view>
        </view>
      </view>
    </scroll-view>
  </view>
</template>

<script setup>
import { computed, ref } from 'vue'
import { onLoad } from '@dcloudio/uni-app'
import { storeToRefs } from 'pinia'
import { useContactStore } from '../../../store/contact.js'
import NavBar from '../../../components/NavBar/index.vue'
import MyAvatar from '../../../components/MyAvatar/index.vue'

const contactStore = useContactStore()
const { friendList } = storeToRefs(contactStore)
const keyword = ref('')
const loading = ref(false)
const loadError = ref('')
const filteredFriends = computed(() => {
  const value = keyword.value.trim().toLowerCase()
  if (!value) return friendList.value
  return friendList.value.filter((friend) => [friend.remark, friend.nickname, friend.friendUserID, friend.userID].some((item) => String(item || '').toLowerCase().includes(value)))
})
const friendSections = computed(() => {
  const sections = new Map()
  const sorted = [...filteredFriends.value].sort((a, b) => displayName(a).localeCompare(displayName(b), 'zh-CN', { sensitivity: 'base' }))
  sorted.forEach((friend) => {
    const first = displayName(friend).trim().charAt(0).toUpperCase()
    const label = /^[A-Z]$/.test(first) ? first : '#'
    if (!sections.has(label)) sections.set(label, [])
    sections.get(label).push(friend)
  })
  return [...sections.entries()].sort(([a], [b]) => a === '#' ? 1 : b === '#' ? -1 : a.localeCompare(b)).map(([label, items]) => ({ label, items }))
})

onLoad(() => { if (!friendList.value.length) loadFriends() })
function displayName(friend) { return String(friend.remark || friend.nickname || friend.friendUserID || friend.userID || '') }
async function loadFriends() {
  if (loading.value) return
  loading.value = true; loadError.value = ''
  try { await contactStore.getFriendList() }
  catch (error) { loadError.value = error?.message || '请检查网络后重试' }
  finally { loading.value = false }
}
function goUserCard(friend) { const id = friend.friendUserID || friend.userID; if (id) uni.navigateTo({ url: `/pages/common/userCard/index?user_id=${encodeURIComponent(id)}` }) }
</script>

<style scoped>
.friend-page{height:100vh;height:100dvh;display:flex;flex-direction:column;overflow:hidden;background:#fff}.friend-heading{padding:16px 18px 10px;display:flex;align-items:center;justify-content:space-between}.friend-heading>view text{display:block}.friend-heading>view text:first-child{color:#0f172a;font-size:18px;font-weight:600;line-height:25px}.friend-heading>view text:last-child{margin-top:2px;color:#64748b;font-size:10px}.friend-heading>text{min-width:34px;height:34px;padding:0 9px;display:flex;align-items:center;justify-content:center;border-radius:12px;color:#2563eb;background:#eff6ff;font-size:12px;font-weight:600;box-sizing:border-box}
.friend-search{height:40px;margin:0 16px 8px;padding:0 12px;display:flex;align-items:center;border-radius:999px;background:#f1f5f9;box-sizing:border-box}.friend-search>image{width:17px;height:17px;flex:0 0 17px;opacity:.7}.friend-search input{min-width:0;height:38px;flex:1;margin-left:8px;border:0!important;background:transparent!important;box-shadow:none!important;font-size:12px}.friend-search button{width:34px;height:34px;min-height:34px;flex:0 0 34px;margin:0 -7px 0 0;padding:0;display:flex;align-items:center;justify-content:center;border:0;border-radius:50%;background:transparent}.friend-search button::after{border:0}.friend-search button image{width:15px;height:15px}
.friend-list{min-height:0;flex:1}.sections{padding:4px 16px calc(24px + env(safe-area-inset-bottom))}.friend-section+.friend-section{margin-top:14px}.section-label{display:block;padding:0 6px 5px;color:#94a3b8;font-size:10px;font-weight:600;line-height:15px;letter-spacing:.06em}.section-card{overflow:hidden;border:1px solid #f1f5f9;border-radius:18px;background:#fff}.friend-item{min-height:64px;padding:10px 12px;display:flex;align-items:center;box-sizing:border-box;transition:background-color .14s ease}.friend-item+.friend-item{border-top:1px solid #f1f5f9}.friend-item:active{background:#f8fafc}.friend-item :deep(.avatar-wrapper){width:44px!important;height:44px!important;border-radius:50%!important;box-shadow:0 2px 7px rgba(37,99,235,.1)!important}.friend-info{min-width:0;flex:1;margin-left:12px}.friend-info>view{display:flex;align-items:center;gap:6px}.friend-name{min-width:0;overflow:hidden;color:#0f172a;font-size:14px;font-weight:600;line-height:20px;text-overflow:ellipsis;white-space:nowrap}.friend-nickname{max-width:42%;overflow:hidden;padding:2px 6px;border-radius:6px;color:#2563eb;background:#eff6ff;font-size:8px;text-overflow:ellipsis;white-space:nowrap}.friend-subtitle{display:block;margin-top:2px;overflow:hidden;color:#94a3b8;font-size:10px;line-height:15px;text-overflow:ellipsis;white-space:nowrap}.friend-chevron{width:16px;height:16px;flex:0 0 16px;margin-left:8px;opacity:.45}
.list-state{min-height:330px;padding:24px;display:flex;align-items:center;justify-content:center;flex-direction:column;text-align:center}.loading-ring{width:22px;height:22px;border:3px solid #dbeafe;border-top-color:#2563eb;border-radius:50%;animation:list-spin .72s linear infinite}.error-symbol,.empty-symbol{width:52px;height:52px;display:flex;align-items:center;justify-content:center;border-radius:18px;color:#2563eb;background:#eff6ff;font-size:20px;font-weight:700}.empty-symbol image{width:25px;height:25px}.list-state>text:nth-child(2){margin-top:12px;color:#334155;font-size:13px;font-weight:700}.list-state>text:nth-child(3){max-width:250px;margin-top:3px;color:#94a3b8;font-size:10px;line-height:16px}.list-state button{height:40px;min-height:40px;margin:18px 0 0;padding:0 18px;border:0;border-radius:14px;color:#fff;background:#2563eb;font-size:12px;line-height:40px}@keyframes list-spin{to{transform:rotate(360deg)}}
@media(orientation:landscape) and (max-height:500px){.friend-heading{height:44px;padding:5px 24px;box-sizing:border-box}.friend-heading>view text:first-child{font-size:17px}.friend-heading>view text:last-child{display:none}.friend-search{width:360px;height:38px;margin:3px 24px 5px}.sections{padding:2px 24px 14px}.friend-section+.friend-section{margin-top:8px}.friend-item{min-height:56px;padding:6px 12px}.friend-item :deep(.avatar-wrapper){width:40px!important;height:40px!important}.list-state{min-height:180px}}
</style>
