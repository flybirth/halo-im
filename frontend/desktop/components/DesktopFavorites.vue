<template>
  <section class="pc-page">
    <header class="pc-page-heading"><div><h1>收藏</h1><p>保存重要消息，随时找回。</p></div></header>
    <form class="pc-actions favorite-search" @submit.prevent="load(true)"><label for="pc-favorite-search" class="pc-visually-hidden">搜索收藏</label><input id="pc-favorite-search" v-model="query" placeholder="搜索内容、会话或发送人" maxlength="200" :disabled="loading || deleting !== null || confirming" /><button :disabled="loading || deleting !== null || confirming">搜索</button></form>
    <p v-if="error" class="pc-error" role="alert">{{ error }}</p><p v-if="feedback" class="pc-status" role="status">{{ feedback }}</p>
    <p v-if="opening" class="pc-status" role="status">正在定位原消息…</p>
    <div v-if="!items.length" class="pc-state"><h2>{{ loading ? '正在加载收藏…' : error ? '暂时无法加载收藏' : '还没有相关收藏' }}</h2><p v-if="!loading && !error">在聊天中收藏的内容会显示在这里。</p><button v-if="error" :disabled="loading || deleting !== null || confirming" @click="load(true)">重试</button></div>
    <div class="favorites-grid"><article v-for="item in items" :key="item.id" class="pc-panel favorite"><header><span class="sender">{{ item.sender_name || 'LINKX 用户' }}</span><span class="time">{{ String(item.created_at || '').slice(0, 16) }}</span></header><p class="source">来自 {{ item.source_conversation_name || '聊天' }}</p><p class="summary">{{ item.content_summary || '收藏的消息' }}</p><footer><button :disabled="loading || deleting !== null || confirming" @click="openOriginal(item)">查看原消息</button><button v-if="copyable(item)" :disabled="loading || deleting !== null || confirming" @click="copy(item)">复制文字</button><button v-if="canForward(item)" :disabled="loading || deleting !== null || confirming" @click="startForward(item)">转发</button><button :disabled="loading || deleting !== null || confirming" @click="confirmDelete(item)">{{ deleting === item.id ? '删除中…' : '删除' }}</button></footer></article></div>
    <div v-if="hasMore && items.length" class="load-more"><button :disabled="loading || deleting !== null || confirming" @click="load(false)">{{ loading ? '加载中…' : '加载更多' }}</button></div>
    <div v-else-if="error && items.length" class="load-more"><button :disabled="loading || deleting !== null || confirming" @click="load(true)">重新加载</button></div>
    <DesktopForwardDialog v-if="forwardItem && active" :message="snapshot(forwardItem)" :context-key="`favorite:${forwardItem.id}`" :active="active" @close="forwardItem = null" @sent="feedback = '收藏内容已转发'" />
  </section>
</template>
<script setup>
import { onMounted, onUnmounted, ref, watch } from 'vue'
import { getOneConversation, IMSDK, IMEvents, getLoginUserIDSync, isIMSessionReady } from '@/composables/useIMSDK.js'
import { unwrapIMData } from '@/utils/imResponse.js'
import config from '@/config/index.js'
import { getIMUserID, getAuthSessionID, getBusinessToken } from '@/utils/storage.js'
import { useConversationStore } from '@/store/conversation.js'
import { createOwnedRequest, unwrapRecords } from '../services/ownedRequest.js'
import { createDesktopBusinessClient } from '../services/desktopBusiness.js'
import { copyDesktopText } from '../navigation.js'
import { forwardMessageReason } from '../services/desktopForward.js'
import DesktopForwardDialog from './DesktopForwardDialog.vue'
const props = defineProps({ active: { type: Boolean, default: true } })
const emit = defineEmits(['conversation'])
const query = ref(''), appliedQuery = ref(''), items = ref([]), page = ref(1), loading = ref(false), hasMore = ref(false), error = ref(''), feedback = ref(''), deleting = ref(null), confirming = ref(false), loaded = ref(false)
const sessionKey = () => getIMUserID() ? `${getIMUserID()}:${getAuthSessionID()}` : ''
const request = createOwnedRequest(sessionKey), forwardItem = ref(null), revoked = ref(new Set()), opening = ref(false)
const initialIdentity = sessionKey()
const { get, post, dispose } = createDesktopBusinessClient({ getIdentity: sessionKey, getToken: getBusinessToken, initialize: () => config.initializeRuntimeOrigin(), getOrigin: () => config.getBusinessUrl() })
let disposed = false, activation = 0
const currentSession = () => !disposed && Boolean(initialIdentity) && sessionKey() === initialIdentity
const sdkCurrent = () => currentSession() && String(getLoginUserIDSync()) === String(getIMUserID()) && isIMSessionReady()
function onRevoked(result) {
  if (!sdkCurrent()) return
  const data = unwrapIMData(result) || {}, id = data.clientMsgID
  if (!id) return
  revoked.value = new Set([...revoked.value, id])
  if (forwardItem.value && snapshot(forwardItem.value).contentType === 111) { forwardItem.value = null; feedback.value = '原消息已撤回，不能继续转发' }
}
onMounted(() => { if (IMEvents.OnNewRecvMessageRevoked) IMSDK.on(IMEvents.OnNewRecvMessageRevoked, onRevoked) })
onUnmounted(() => { disposed = true; activation++; request.dispose(); dispose(); if (IMEvents.OnNewRecvMessageRevoked) IMSDK.off(IMEvents.OnNewRecvMessageRevoked, onRevoked) })
watch(() => props.active, value => { activation++; if (!value) forwardItem.value = null; if (value && !loaded.value) void load(true) }, { immediate: true })
function snapshot(item) { try { const value = item?.message_snapshot; const message = typeof value === 'string' ? JSON.parse(value) : value || {}; return revoked.value.has(message.clientMsgID || item?.source_message_id) ? { ...message, contentType: 111, isRevoked: true } : message } catch { return {} } }
function copyable(item) { const message = snapshot(item); if (Number(message.contentType) === 111 || message.isRevoked) return ''; const value = message.textElem?.content; if (typeof value === 'string') return value; if (typeof value?.text === 'string') return value.text; return String(message.atTextElem?.text || message.quoteElem?.text || '') }
function canForward(item) { return currentSession() && !forwardMessageReason(snapshot(item), getIMUserID()) }
function startForward(item) { if (props.active && sdkCurrent() && canForward(item)) forwardItem.value = item; else if (currentSession()) error.value = '消息连接正在恢复或原消息不可转发，请稍后再试' }
async function copy(item) { if (!props.active || !currentSession()) return; const owner = sessionKey(), ticket = activation, value = copyable(item); if (!value) return; try { await copyDesktopText(value); if (!disposed && owner === sessionKey() && props.active && ticket === activation) feedback.value = '文字已复制' } catch { if (!disposed && owner === sessionKey() && props.active && ticket === activation) error.value = '复制失败，请检查浏览器权限后重试' } }
async function load(reset = true) {
  if (loading.value || deleting.value !== null || confirming.value || !currentSession() || !props.active) return
  await fetchList(reset)
}
// Only the owner of the delete lock may bypass the public load gate, and only
// after its POST has succeeded. Keep the lock until this refresh settles.
async function fetchList(reset = true, keyword = reset ? query.value.trim() : appliedQuery.value) {
  if (!currentSession()) return
  const current = request.begin(), nextPage = reset ? 1 : page.value + 1
  loading.value = true; error.value = ''
  try {
    const result = await get('/front/api/favorite/list', { page: nextPage, page_size: 20, keyword }, { silent: true })
    const values = unwrapRecords(result)
    if (!current()) return
    items.value = reset ? values : [...new Map([...items.value, ...values].map(item => [item.id, item])).values()]
    appliedQuery.value = keyword; page.value = nextPage; loaded.value = true
    hasMore.value = values.length === 20 && items.value.length < Number(result.data?.total ?? Infinity)
  } catch { if (current()) error.value = deleting.value !== null ? '收藏已删除，但列表刷新失败，请重试' : '收藏加载失败，已保留当前内容，请重试' }
  finally { if (current()) loading.value = false }
}
async function confirmDelete(item) {
  if (deleting.value !== null || loading.value || confirming.value || !currentSession() || !props.active) return
  const owner = sessionKey()
  const ticket = activation
  const current = () => currentSession() && owner === sessionKey()
  confirming.value = true
  try {
    const result = await uni.showModal({ title: '删除收藏', content: '只删除这条收藏，不会删除聊天中的原消息。', confirmText: '删除', confirmColor: '#c53f46' })
    if (!result.confirm || !current() || !props.active || ticket !== activation) return
    // Transfer the lock synchronously; no list request can slip between the
    // confirmation dialog, mutation, and post-delete first-page refresh.
    deleting.value = item.id; confirming.value = false; feedback.value = ''; error.value = ''
    await post('/front/api/favorite/delete', { id: item.id }, { silent: true, ignoreAuthExpired: true })
    if (!current()) return
    items.value = items.value.filter(value => value.id !== item.id); feedback.value = '收藏已删除'
    // Offset pagination shifted. Disable load-more until the first-page
    // refresh succeeds; preserve the applied search, not an unsubmitted draft.
    loaded.value = false; hasMore.value = false; page.value = 1
    if (props.active) await fetchList(true, appliedQuery.value)
  } catch { if (current()) error.value = deleting.value === null ? '确认窗口未能打开，请重试' : '删除未完成，请重试' }
  finally { if (current()) { deleting.value = null; confirming.value = false } }
}
async function openOriginal(item) {
  if (opening.value || loading.value || deleting.value !== null || confirming.value || disposed || !props.active) return
  const owner = getIMUserID(), identity = sessionKey(), message = snapshot(item)
  const ticket = activation
  if (!item.source_conversation_id || !item.source_message_id) { error.value = '原消息信息不完整，暂时无法定位'; return }
  if (!sdkCurrent()) { error.value = '消息连接正在恢复，请稍后再试'; return }
  opening.value = true
  try {
    const conversations = useConversationStore()
    let conversation = conversations.conversationList.find(row => row.conversationID === item.source_conversation_id)
    if (!conversation) {
      const isGroup = Number(item.source_conversation_type) === 3
      const sourceID = isGroup ? message.groupID : message.sendID === owner ? message.recvID : message.sendID
      if (!sourceID) throw new Error('missing source')
      const result = await getOneConversation({ sourceID, sessionType: isGroup ? 3 : 1 })
      conversation = result?.data || result
    }
    if (disposed || identity !== sessionKey() || !props.active || ticket !== activation || !sdkCurrent()) return
    if (!conversation?.conversationID || conversation.conversationID !== item.source_conversation_id) throw new Error('missing conversation')
    emit('conversation', { conversation, messageID: item.source_message_id })
  } catch { if (!disposed && identity === sessionKey() && props.active && ticket === activation) error.value = '原消息暂时无法打开' }
  finally { opening.value = false }
}
</script>
<style scoped>
.favorite-search { max-width: 700px; margin-bottom: 24px; }.favorite-search input { flex: 1; min-width: 180px; }.favorites-grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(min(100%, 330px), 1fr)); gap: 16px; }
.favorite header { display: flex; align-items: baseline; justify-content: space-between; gap: 12px; }.sender { font-weight: 600; overflow-wrap: anywhere; }.time { color: var(--pc-muted); font-size: 11px; flex-shrink: 0; }.source { color: var(--pc-muted); font-size: 12px; }.summary { padding: 18px 0; min-height: 90px; overflow-wrap: anywhere; white-space: pre-wrap; }.favorite footer { display: flex; justify-content: space-between; gap: 10px; border-top: 1px solid var(--pc-line); padding-top: 14px; }.load-more { padding: 24px; text-align: center; }
</style>
<style scoped>
.favorite footer{flex-wrap:wrap;justify-content:flex-start}
</style>
