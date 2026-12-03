<template>
  <view class="page-container favorites-page">
    <NavBar title="我的收藏" />

    <view class="search-bar">
      <view class="search-field">
        <image src="/static/icons/reference-search.png" mode="aspectFit" />
        <input v-model="keyword" confirm-type="search" placeholder="搜索内容、会话或发送人" @confirm="reload" />
        <button v-if="keyword" class="clear-btn" @click="clearSearch">×</button>
      </view>
      <button class="search-btn" :disabled="loading" @click="reload">搜索</button>
    </view>

    <scroll-view
      class="favorite-scroll"
      scroll-y
      refresher-enabled
      :refresher-triggered="refreshing"
      @refresherrefresh="refresh"
      @scrolltolower="loadMore"
    >
      <view v-if="loading && favorites.length === 0" class="state-view">
        <view class="spinner" />
        <text>正在加载收藏</text>
      </view>
      <view v-else-if="!loading && favorites.length === 0" class="state-view">
        <view class="empty-star">★</view>
        <text class="state-title">{{ keyword ? '未找到相关收藏' : '还没有收藏内容' }}</text>
        <text>{{ keyword ? '换个关键词再试试' : '在聊天中长按消息即可收藏' }}</text>
      </view>
      <view v-else class="favorite-list">
        <view v-for="item in favorites" :key="item.id" class="favorite-row" @click="openOriginal(item)">
          <view class="favorite-heading">
            <MyAvatar :src="item.sender_face_url" :name="item.sender_name" :user-id="item.sender_id" :size="72" />
            <view class="favorite-meta">
              <text class="sender-name text-ellipsis">{{ item.sender_name || 'LINKX 用户' }}</text>
              <text class="conversation-name text-ellipsis">来自 {{ item.source_conversation_name || '聊天会话' }}</text>
            </view>
            <text class="favorite-time">{{ formatTime(item.created_at) }}</text>
          </view>
          <view class="favorite-content">
            <text class="type-label">{{ contentTypeLabel(item.content_type) }}</text>
            <text class="content-summary">{{ item.content_summary || '[消息]' }}</text>
          </view>
          <view class="favorite-footer">
            <text>查看原消息</text>
            <button class="delete-btn" aria-label="删除收藏" @click.stop="confirmDelete(item)">
              <image src="/static/icons/reference-trash-2.png" mode="aspectFit" />
            </button>
          </view>
        </view>
        <view class="list-footer"><text>{{ hasMore ? (loading ? '正在加载...' : '上拉加载更多') : '没有更多了' }}</text></view>
      </view>
    </scroll-view>
  </view>
</template>

<script setup>
import { ref } from 'vue'
import { onLoad } from '@dcloudio/uni-app'
import { getFavoriteList, deleteFavorite } from '../../../api/favorite.js'
import { getLoginUserIDSync, getOneConversation } from '../../../composables/useIMSDK.js'
import { SessionType } from '../../../config/constants.js'
import { useConversationStore } from '../../../store/conversation.js'
import { useMessageStore } from '../../../store/message.js'
import NavBar from '../../../components/NavBar/index.vue'
import MyAvatar from '../../../components/MyAvatar/index.vue'

const PAGE_SIZE = 20
const keyword = ref('')
const favorites = ref([])
const page = ref(1)
const total = ref(0)
const loading = ref(false)
const refreshing = ref(false)
const hasMore = ref(true)
const conversationStore = useConversationStore()
const messageStore = useMessageStore()

onLoad(reload)

async function fetchFavorites(reset = false) {
  if (loading.value || (!reset && !hasMore.value)) return
  if (reset) {
    page.value = 1
    hasMore.value = true
  }
  loading.value = true
  try {
    const response = await getFavoriteList({ page: page.value, page_size: PAGE_SIZE, keyword: keyword.value.trim() })
    const payload = response?.data || {}
    const records = Array.isArray(payload.records) ? payload.records : []
    favorites.value = reset ? records : [...favorites.value, ...records]
    total.value = Number(payload.total || favorites.value.length)
    hasMore.value = favorites.value.length < total.value && records.length === PAGE_SIZE
    if (hasMore.value) page.value += 1
  } catch {
    uni.showToast({ title: '收藏加载失败', icon: 'none' })
  } finally {
    loading.value = false
    refreshing.value = false
  }
}

function reload() {
  favorites.value = []
  fetchFavorites(true)
}

function refresh() {
  refreshing.value = true
  fetchFavorites(true)
}

function loadMore() {
  fetchFavorites(false)
}

function clearSearch() {
  keyword.value = ''
  reload()
}

function contentTypeLabel(type) {
  return ({ 101: '文字', 102: '图片', 103: '语音', 104: '视频', 105: '文件', 106: '提醒', 110: '消息', 114: '引用' })[Number(type)] || '消息'
}

function formatTime(value) {
  if (!value) return ''
  const date = new Date(String(value).replace(' ', 'T'))
  if (Number.isNaN(date.getTime())) return String(value).slice(0, 16)
  return `${date.getMonth() + 1}/${date.getDate()} ${String(date.getHours()).padStart(2, '0')}:${String(date.getMinutes()).padStart(2, '0')}`
}

function sourceIDForFavorite(item) {
  const message = item.message_snapshot || {}
  if (Number(item.source_conversation_type) === SessionType.Group) return message.groupID || ''
  const selfID = getLoginUserIDSync()
  return message.sendID === selfID ? (message.recvID || '') : (message.sendID || message.recvID || '')
}

async function openOriginal(item) {
  const conversationID = item.source_conversation_id
  const messageID = item.source_message_id
  if (!conversationID || !messageID) return
  try {
    let conversation = conversationStore.conversationList.find((entry) => entry.conversationID === conversationID)
    if (!conversation) {
      const sourceID = sourceIDForFavorite(item)
      if (!sourceID) throw new Error('SOURCE_CONVERSATION_NOT_FOUND')
      const response = await getOneConversation({
        sourceID,
        sessionType: Number(item.source_conversation_type) || SessionType.Single,
      })
      conversation = response?.data || response
    }
    if (!conversation?.conversationID) throw new Error('SOURCE_CONVERSATION_NOT_FOUND')
    if (messageStore.lastConversationID !== conversation.conversationID) messageStore.resetMessageState()
    conversationStore.setCurrentConversation(conversation)
    uni.navigateTo({
      url: '/pages/conversation/chat/index',
      success: () => setTimeout(() => uni.$emit('linkx:locate-message', { conversationID, messageID }), 180),
    })
  } catch {
    uni.showToast({ title: '原消息暂时无法打开', icon: 'none' })
  }
}

function confirmDelete(item) {
  uni.showModal({
    title: '删除收藏',
    content: '确定从收藏中删除这条消息吗？',
    confirmText: '删除',
    confirmColor: '#dc2626',
    success: async (result) => {
      if (!result.confirm) return
      try {
        await deleteFavorite(item.id)
        favorites.value = favorites.value.filter((entry) => entry.id !== item.id)
        total.value = Math.max(0, total.value - 1)
        uni.showToast({ title: '已删除', icon: 'success' })
      } catch {
        uni.showToast({ title: '删除失败', icon: 'none' })
      }
    },
  })
}
</script>

<style scoped>
.favorites-page { height:100vh; height:100dvh; display:flex; flex-direction:column; overflow:hidden; color:var(--im-ink); background:#f5f8fc; }
.search-bar { padding:12px 16px; display:flex; align-items:center; gap:10px; border-bottom:1px solid #e8edf5; background:#fff; }
.search-field { height:42px; flex:1; min-width:0; padding:0 10px 0 13px; display:flex; align-items:center; gap:8px; border:1px solid #dfe7f2; border-radius:8px; background:#f8fafc; box-sizing:border-box; }
.search-field > image { width:17px; height:17px; flex:0 0 17px; }
.search-field input { height:40px; flex:1; min-width:0; color:#1e293b; font-family:var(--linkx-font-sans); font-size:13px; line-height:40px; }
.clear-btn { width:28px; height:28px; min-height:28px; margin:0; padding:0; border:0; border-radius:50%; color:#718096; background:#e8edf5; font-size:18px; line-height:26px; }
.clear-btn::after,.search-btn::after,.delete-btn::after { border:0; }
.search-btn { width:58px; height:38px; min-height:38px; margin:0; padding:0; border:0; border-radius:7px; color:#fff; background:#1558ff; font-size:13px; line-height:38px; }
.search-btn[disabled] { color:#94a3b8; background:#e8edf5; }
.favorite-scroll { flex:1; min-height:0; }
.favorite-list { max-width:760px; margin:0 auto; padding:10px 12px calc(24px + env(safe-area-inset-bottom)); box-sizing:border-box; }
.favorite-row { margin-bottom:10px; padding:14px; border:1px solid #e8edf5; border-radius:8px; background:#fff; box-sizing:border-box; }
.favorite-row:active { background:#f8fafc; }
.favorite-heading { display:flex; align-items:center; gap:10px; }
.favorite-meta { flex:1; min-width:0; }
.sender-name { display:block; color:#24324a; font-size:13px; font-weight:600; line-height:19px; }
.conversation-name { display:block; margin-top:1px; color:#8a96a9; font-size:11px; line-height:16px; }
.favorite-time { flex:0 0 auto; color:#a0aabd; font-size:10px; line-height:16px; }
.favorite-content { min-height:48px; margin-top:11px; padding:11px 12px; display:flex; align-items:flex-start; gap:9px; border-radius:7px; background:#f7f9fc; box-sizing:border-box; }
.type-label { flex:0 0 auto; padding:2px 6px; border-radius:4px; color:#1558ff; background:#e9f0ff; font-size:10px; line-height:16px; }
.content-summary { min-width:0; flex:1; overflow:hidden; color:#4b5b72; font-size:13px; line-height:20px; word-break:break-word; display:-webkit-box; -webkit-box-orient:vertical; -webkit-line-clamp:3; }
.favorite-footer { min-height:34px; margin-top:7px; display:flex; align-items:center; justify-content:space-between; }
.favorite-footer > text { color:#1558ff; font-size:11px; }
.delete-btn { width:34px; height:34px; min-height:34px; margin:0; padding:0; display:flex; align-items:center; justify-content:center; border:0; border-radius:50%; background:transparent; }
.delete-btn:active { background:#eef2f7; }
.delete-btn image { width:17px; height:17px; }
.list-footer { height:42px; display:flex; align-items:center; justify-content:center; color:#9aa5b6; font-size:11px; }
.state-view { min-height:320px; padding:30px; display:flex; flex-direction:column; align-items:center; justify-content:center; gap:7px; color:#94a3b8; font-size:12px; text-align:center; }
.state-title { color:#52627a; font-size:15px; font-weight:600; }
.empty-star { width:54px; height:54px; margin-bottom:5px; display:flex; align-items:center; justify-content:center; border-radius:50%; color:#1558ff; background:#e9f0ff; font-size:25px; }
.spinner { width:24px; height:24px; margin-bottom:6px; border:3px solid #dbe7ff; border-top-color:#1558ff; border-radius:50%; animation:spin .8s linear infinite; }
@keyframes spin { to { transform:rotate(360deg); } }
</style>
