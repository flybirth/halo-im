<template>
  <view class="choose-page">
    <NavBar :title="pageTitle" />
    <view class="choose-search"><image src="/static/icons/reference-search.png" mode="aspectFit" /><input v-model="keyword" placeholder="搜索联系人或群聊" /><button v-if="keyword" aria-label="清除搜索" @click="keyword = ''"><image src="/static/icons/reference-x-grey.png" mode="aspectFit" /></button></view>
    <scroll-view class="target-list" scroll-y>
      <view v-if="loading" class="target-state"><view class="loading-ring" /><text>正在加载可选联系人...</text></view>
      <view v-else-if="filteredFriends.length === 0 && (!includeGroups || filteredGroups.length === 0)" class="target-state"><view class="empty-symbol"><image src="/static/icons/reference-users-indigo.png" mode="aspectFit" /></view><text>{{ keyword ? '没有匹配的联系人或群聊' : '暂无可选择的联系人' }}</text></view>
      <template v-else>
        <view v-if="filteredFriends.length" class="target-section"><view class="section-heading"><text>好友</text><text>{{ filteredFriends.length }}</text></view><view class="section-card">
          <view v-for="friend in filteredFriends" :key="friend.friendUserID || friend.userID" class="target-item" :class="{ selected: isSelected(friend) }" @click="toggleSelect(friend)">
            <MyAvatar class="target-avatar" :src="friend.faceURL" :name="friend.remark || friend.nickname" :user-id="friend.friendUserID || friend.userID" :size="88" />
            <view class="target-info"><text>{{ friend.remark || friend.nickname || friend.friendUserID }}</text><text>{{ friend.signature || 'LINKX 联系人' }}</text></view>
            <view class="checkbox" :class="{ checked: isSelected(friend) }"><image v-if="isSelected(friend)" src="/static/icons/reference-check.png" mode="aspectFit" /></view>
          </view>
        </view></view>
        <view v-if="includeGroups && filteredGroups.length" class="target-section"><view class="section-heading"><text>群聊</text><text>{{ filteredGroups.length }}</text></view><view class="section-card">
          <view v-for="group in filteredGroups" :key="group.groupID" class="target-item" :class="{ selected: isSelected(group) }" @click="toggleSelect(group)">
            <MyAvatar class="target-avatar" :src="group.faceURL" :name="group.groupName" :size="88" />
            <view class="target-info"><text>{{ group.groupName || group.groupID }}</text><text>群聊</text></view>
            <view class="checkbox" :class="{ checked: isSelected(group) }"><image v-if="isSelected(group)" src="/static/icons/reference-check.png" mode="aspectFit" /></view>
          </view>
        </view></view>
      </template>
    </scroll-view>
    <view class="choose-footer"><view class="selection-summary"><text>已选择</text><text>{{ selected.length }} 项</text></view><button class="confirm-btn" :disabled="selected.length === 0" @click="handleConfirm">确定{{ selected.length ? `（${selected.length}）` : '' }}</button></view>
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
const { friendList, groupList } = storeToRefs(contactStore)
const selected = ref([])
const mode = ref('contact')
const keyword = ref('')
const loading = ref(false)
const includeGroups = computed(() => mode.value === 'forward')
const pageTitle = computed(() => includeGroups.value ? '选择转发对象' : '选择联系人')
const filteredFriends = computed(() => filterTargets(friendList.value, (item) => [item.remark, item.nickname, item.friendUserID, item.userID]))
const filteredGroups = computed(() => filterTargets(groupList.value, (item) => [item.groupName, item.groupID]))
const instance = getCurrentPages().pop()
const eventChannel = ref(instance?.getOpenerEventChannel?.() || null)

onLoad(async (options) => {
  mode.value = options?.mode || 'contact'
  keyword.value = String(options?.keyword || '').trim()
  const tasks = []
  if (!friendList.value.length) tasks.push(contactStore.getFriendList())
  if (includeGroups.value && !groupList.value.length) tasks.push(contactStore.getGroupList())
  if (tasks.length) { loading.value = true; await Promise.allSettled(tasks); loading.value = false }
})
function filterTargets(items, fields) {
  const value = keyword.value.trim().toLowerCase()
  if (!value) return items
  return items.filter((item) => fields(item).some((field) => String(field || '').toLowerCase().includes(value)))
}
function targetType(item) { return item.groupID ? 'group' : 'friend' }
function targetID(item) { return item.groupID || item.friendUserID || item.userID }
function targetKey(item) { return `${targetType(item)}:${targetID(item)}` }
function isSelected(item) { const key = targetKey(item); return selected.value.some((selectedItem) => targetKey(selectedItem) === key) }
function toggleSelect(item) {
  const key = targetKey(item)
  const index = selected.value.findIndex((selectedItem) => targetKey(selectedItem) === key)
  if (index >= 0) selected.value.splice(index, 1)
  else selected.value.push({ ...item, targetType: targetType(item), targetID: targetID(item) })
}
function handleConfirm() { eventChannel.value?.emit('onChoose', { selected: selected.value }); uni.navigateBack() }
</script>

<style scoped>
.choose-page{height:100vh;height:100dvh;display:flex;flex-direction:column;overflow:hidden;background:#edf5ff}.choose-search{height:40px;margin:12px 16px 6px;padding:0 12px;display:flex;align-items:center;border:1px solid rgba(31,75,156,.07);border-radius:999px;background:#fff;box-shadow:0 8px 22px rgba(27,69,139,.05);box-sizing:border-box}.choose-search>image{width:17px;height:17px;flex:0 0 17px;opacity:.65}.choose-search input{min-width:0;height:38px;flex:1;margin-left:8px;border:0!important;background:transparent!important;box-shadow:none!important;font-size:12px}.choose-search button{width:34px;height:34px;min-height:34px;flex:0 0 34px;margin:0 -7px 0 0;padding:0;display:flex;align-items:center;justify-content:center;border:0;border-radius:50%;background:transparent}.choose-search button::after{border:0}.choose-search button image{width:15px;height:15px}
.target-list{min-height:0;flex:1}.target-section{padding:6px 16px}.section-heading{height:28px;padding:0 6px;display:flex;align-items:center;justify-content:space-between;color:#64748b}.section-heading text:first-child{font-size:10px;font-weight:600;letter-spacing:.05em}.section-heading text:last-child{font-size:9px}.section-card{overflow:hidden;border:1px solid #e2e8f0;border-radius:18px;background:#fff}.target-item{min-height:64px;padding:10px 12px;display:flex;align-items:center;box-sizing:border-box;transition:background-color .14s ease}.target-item+.target-item{border-top:1px solid #f1f5f9}.target-item:active,.target-item.selected{background:#f8fafc}.target-item :deep(.avatar-wrapper){width:44px!important;height:44px!important;border-radius:14px!important}.target-info{min-width:0;flex:1;margin-left:12px}.target-info text{display:block;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}.target-info text:first-child{color:#0f172a;font-size:13px;font-weight:600}.target-info text:last-child{margin-top:2px;color:#94a3b8;font-size:9px}.checkbox{width:20px;height:20px;flex:0 0 20px;margin-left:10px;display:flex;align-items:center;justify-content:center;border:1px solid #cbd5e1;border-radius:6px;background:#fff}.checkbox.checked{border-color:#2563eb;background:#2563eb}.checkbox image{width:13px;height:13px;filter:brightness(0) invert(1)}
.choose-footer{min-height:68px;padding:10px 16px calc(10px + env(safe-area-inset-bottom));display:flex;align-items:center;justify-content:space-between;gap:14px;border-top:1px solid #e2e8f0;background:rgba(255,255,255,.96);box-sizing:border-box}.selection-summary text{display:block}.selection-summary text:first-child{color:#94a3b8;font-size:9px}.selection-summary text:last-child{margin-top:1px;color:#2563eb;font-size:13px;font-weight:700}.confirm-btn{height:44px;min-height:44px;min-width:116px;margin:0;padding:0 18px;border:0;border-radius:14px;color:#fff;background:#2563eb;font-size:12px;font-weight:600;line-height:44px;box-shadow:0 9px 20px rgba(37,99,235,.18)}.confirm-btn::after{border:0}.confirm-btn[disabled]{color:#94a3b8;background:#e2e8f0;box-shadow:none;opacity:1}.target-state{min-height:300px;display:flex;align-items:center;justify-content:center;flex-direction:column;color:#64748b;text-align:center}.loading-ring{width:22px;height:22px;border:3px solid #dbeafe;border-top-color:#2563eb;border-radius:50%;animation:choose-spin .72s linear infinite}.empty-symbol{width:52px;height:52px;display:flex;align-items:center;justify-content:center;border-radius:18px;background:#eff6ff}.empty-symbol image{width:25px;height:25px}.target-state text{margin-top:12px;font-size:11px}@keyframes choose-spin{to{transform:rotate(360deg)}}
@media(orientation:landscape) and (max-height:500px){.choose-search{width:360px;height:38px;margin:4px 24px}.target-section{padding:3px 24px}.section-heading{height:22px}.target-item{min-height:56px;padding:6px 12px}.target-item :deep(.avatar-wrapper){width:40px!important;height:40px!important}.choose-footer{min-height:54px;padding:5px 24px calc(5px + env(safe-area-inset-bottom))}.confirm-btn{height:44px;min-height:44px;line-height:44px}.target-state{min-height:180px}}
</style>
