<template>
  <view class="page-container search-page">
    <NavBar title="查找聊天记录" />
    <view class="search-toolbar">
      <view class="search-field">
        <image src="/static/icons/reference-search.png" mode="aspectFit" />
        <input v-model="keyword" confirm-type="search" placeholder="搜索文字、文件名或发送人" @confirm="runSearch" />
        <button :disabled="searching || !keyword.trim()" @click="runSearch">搜索</button>
      </view>
      <text class="conversation-name text-ellipsis">{{ currentConversation?.showName || '当前会话' }}</text>
    </view>
    <scroll-view class="result-scroll" scroll-y>
      <view v-if="searching" class="state-view"><view class="spinner" /><text>正在搜索本地聊天记录</text></view>
      <view v-else-if="searched && results.length === 0" class="state-view"><text class="state-title">未找到相关消息</text><text>换个关键词再试试</text></view>
      <view v-else-if="!searched" class="state-view"><text class="state-title">搜索当前会话</text><text>支持单聊和群聊中已同步到本机的记录</text></view>
      <view v-else class="result-list">
        <view v-for="message in results" :key="message.clientMsgID || message.serverMsgID" class="result-row" hover-class="result-row-hover" @click="openMessage(message)">
          <MyAvatar :src="message.senderFaceUrl" :name="message.senderNickname" :user-id="message.sendID" :size="80" />
          <view class="result-copy">
            <view class="result-heading"><text class="sender-name text-ellipsis">{{ message.senderNickname || 'LINKX 用户' }}</text><text class="result-time">{{ formatTime(message.sendTime) }}</text></view>
            <text class="result-preview">{{ messagePreview(message) }}</text>
          </view>
          <image class="result-arrow" src="/static/icons/reference-chevron-right.png" mode="aspectFit" />
        </view>
      </view>
    </scroll-view>
  </view>
</template>

<script setup>
import { ref } from 'vue'
import { storeToRefs } from 'pinia'
import { searchLocalMessages } from '../../../composables/useIMSDK.js'
import { useConversationStore } from '../../../store/conversation.js'
import { isLegacyMinePacket } from '../../../utils/imCommon.js'
import NavBar from '../../../components/NavBar/index.vue'
import MyAvatar from '../../../components/MyAvatar/index.vue'

const { currentConversation } = storeToRefs(useConversationStore())
const keyword = ref('')
const results = ref([])
const searching = ref(false)
const searched = ref(false)

async function runSearch() {
  const value = keyword.value.trim()
  if (!value || searching.value || !currentConversation.value?.conversationID) return
  searching.value = true
  searched.value = true
  try {
    const response = await searchLocalMessages({
      conversationID: currentConversation.value.conversationID,
      keywordList: [value],
      keywordListMatchType: 0,
      senderUserIDList: [],
      messageTypeList: [],
      searchTimePosition: 0,
      searchTimePeriod: 0,
      pageIndex: 1,
      count: 100,
    })
    const parsed = typeof response === 'string' ? JSON.parse(response) : response
    const payload = parsed?.data?.data || parsed?.data || parsed || []
    const groups = Array.isArray(payload) ? payload : (payload.searchResultItems || [])
    results.value = groups
      .flatMap((item) => Array.isArray(item?.messageList) ? item.messageList : [])
      .filter(message => !isLegacyMinePacket(message))
      .sort((left, right) => Number(right.sendTime || 0) - Number(left.sendTime || 0))
  } catch (error) {
    results.value = []
    uni.showToast({ title: '聊天记录搜索失败', icon: 'none' })
  } finally {
    searching.value = false
  }
}

function messagePreview(message) {
  return String(
    message?.textElem?.content?.text
    || message?.textElem?.content
    || message?.atTextElem?.text
    || message?.quoteElem?.text
    || message?.fileElem?.fileName
    || ({ 102: '[图片]', 103: '[语音]', 104: '[视频]', 105: '[文件]' }[Number(message?.contentType)] || '[消息]'),
  )
}

function formatTime(value) {
  const timestamp = Number(value || 0)
  if (!timestamp) return ''
  const date = new Date(timestamp < 1e12 ? timestamp * 1000 : timestamp)
  return `${date.getMonth() + 1}/${date.getDate()} ${String(date.getHours()).padStart(2, '0')}:${String(date.getMinutes()).padStart(2, '0')}`
}

function openMessage(message) {
  const conversationID = currentConversation.value?.conversationID
  const messageID = message.clientMsgID || message.serverMsgID
  if (!conversationID || !messageID) return
  uni.navigateBack({
    delta: 2,
    success: () => setTimeout(() => uni.$emit('linkx:locate-message', { conversationID, messageID }), 120),
  })
}
</script>

<style scoped>
.search-page { background:#f5f8fc; }
.search-toolbar { padding:12px 16px 10px; border-bottom:1px solid #e8edf5; background:#fff; }
.search-field { height:44px; padding:0 6px 0 14px; display:flex; align-items:center; gap:9px; border:1px solid #dfe7f2; border-radius:8px; background:#f8fafc; box-sizing:border-box; }
.search-field image { width:18px; height:18px; flex:0 0 18px; }
.search-field input { flex:1; min-width:0; height:42px; color:#1e293b; font-size:14px; line-height:42px; }
.search-field button { width:58px; height:34px; min-height:34px; margin:0; padding:0; border:0; border-radius:7px; color:#fff; background:#1558ff; font-size:13px; line-height:34px; }
.search-field button::after { border:0; }
.search-field button[disabled] { color:#94a3b8; background:#e8edf5; }
.conversation-name { display:block; margin-top:8px; color:#7a879b; font-size:12px; line-height:18px; }
.result-scroll { flex:1; min-height:0; }
.result-list { padding:8px 12px calc(24px + env(safe-area-inset-bottom)); }
.result-row { min-height:68px; padding:12px; display:flex; align-items:center; gap:12px; border-bottom:1px solid #edf1f6; background:#fff; box-sizing:border-box; }
.result-row:first-child { border-radius:8px 8px 0 0; }
.result-row:last-child { border-bottom:0; border-radius:0 0 8px 8px; }
.result-row-hover { background:#f8fafc; }
.result-copy { flex:1; min-width:0; }
.result-heading { display:flex; align-items:center; justify-content:space-between; gap:8px; }
.sender-name { min-width:0; color:#24324a; font-size:13px; font-weight:600; line-height:19px; }
.result-time { flex:0 0 auto; color:#a0aabd; font-size:10px; line-height:16px; }
.result-preview { display:block; margin-top:3px; overflow:hidden; color:#66758d; font-size:13px; line-height:20px; text-overflow:ellipsis; white-space:nowrap; }
.result-arrow { width:16px; height:16px; flex:0 0 16px; }
.state-view { min-height:260px; padding:30px; display:flex; flex-direction:column; align-items:center; justify-content:center; gap:6px; color:#94a3b8; font-size:12px; text-align:center; }
.state-title { color:#52627a; font-size:15px; font-weight:600; }
.spinner { width:24px; height:24px; margin-bottom:6px; border:3px solid #dbe7ff; border-top-color:#1558ff; border-radius:50%; animation:spin .8s linear infinite; }
@keyframes spin { to { transform:rotate(360deg); } }
</style>
