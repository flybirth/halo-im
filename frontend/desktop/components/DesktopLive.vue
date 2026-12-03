<template>
  <section class="pc-page">
    <header class="pc-page-heading"><div><h1>直播</h1><p>观看分享，也让更多人参与。</p></div><button class="pc-primary" @click="$emit('navigate', { url: '/pages/live/index' })">我的直播</button></header>
    <form class="live-entry pc-panel" @submit.prevent="join"><label for="pc-live-id">通过直播邀请进入</label><div class="pc-actions"><input id="pc-live-id" v-model="entry" placeholder="粘贴直播 ID 或邀请文字" autocomplete="off" maxlength="1000" /><button class="pc-primary" :disabled="!entry.trim()">进入直播</button></div><p v-if="entryError" class="pc-error" role="alert">{{ entryError }}</p></form>
    <template v-if="reservations.length">
      <div class="section-heading"><h2>即将开播</h2></div>
      <div class="stream-grid upcoming-grid"><article v-for="item in reservations" :key="item.id" class="stream-card pc-panel"><div class="stream-mark"><span>预告</span></div><h2>{{ item.title || 'LINKX 直播' }}</h2><p>{{ item.creator_name || '主播' }} · {{ item.starts_at }}</p><div class="pc-actions"><button v-if="item.mine" disabled>我的预告</button><button v-else :disabled="reserveBusy" @click="toggleReservation(item)">{{ item.reserved ? '已预约' : '预约' }}</button></div></article></div>
    </template>
    <div class="section-heading"><h2>正在直播</h2><button :disabled="loading" @click="load">{{ loading ? '刷新中…' : '刷新' }}</button></div>
    <p v-if="error" class="pc-error" role="alert">{{ error }}</p>
    <div v-if="loading && !streams.length" class="pc-state" role="status">正在加载直播…</div>
    <div v-else-if="!streams.length && !error" class="pc-state"><h2>现在还没有直播</h2><p>可以通过好友分享的直播邀请进入。</p></div>
    <div class="stream-grid"><article v-for="stream in streams" :key="stream.stream_id" class="stream-card pc-panel"><div class="stream-mark"><img src="/static/icons/reference-video.png" alt="" /><span>直播中</span></div><h2>{{ stream.title || 'LINKX 直播' }}</h2><p>直播 ID：{{ stream.stream_id }}</p><div class="pc-actions"><button class="pc-primary" @click="watchStream(stream.stream_id)">观看</button><button @click="copy(stream)">复制邀请</button><button :disabled="sharing" @click="invite(stream)">邀请好友</button></div></article></div>
    <p class="pc-status" role="status">{{ feedback }}</p>
    <DesktopMediaInvitation v-if="invitation" kind="live" :row="invitation" @close="invitation = null" />
  </section>
</template>
<script setup>
import { onUnmounted, ref, watch } from 'vue'
import { createDesktopMediaBusiness } from '../services/desktopMediaBusiness.js'
import { getIMUserID, getAuthSessionID } from '@/utils/storage.js'
import { copyDesktopText } from '../navigation.js'
import { createOwnedRequest, unwrapRecords } from '../services/ownedRequest.js'
import { desktopLiveInviteText } from '../services/desktopLiveShare.js'
import DesktopMediaInvitation from './DesktopMediaInvitation.vue'
const props = defineProps({ active: { type: Boolean, default: true } })
const emit = defineEmits(['navigate'])
const streams = ref([]), loading = ref(false), error = ref(''), entry = ref(''), entryError = ref(''), feedback = ref('')
const reservations = ref([]), reserveBusy = ref(false)
const sharing = ref(false), invitation = ref(null)
const noticed = new Set()
const owner = () => `${getIMUserID()}|${getAuthSessionID()}`
const initialOwner = owner()
let disposed = false
const current = () => !disposed && Boolean(getIMUserID()) && owner() === initialOwner
const {get,post,dispose:disposeBusiness} = createDesktopMediaBusiness(current)
const request = createOwnedRequest(owner)
onUnmounted(() => { disposed = true; request.dispose(); disposeBusiness() })
watch(() => props.active, value => { if (value) void load(); else invitation.value = null }, { immediate: true })
function noteReservations(items) {
  for (const item of items) {
    const soon = item?.soon || item?.status === 'live'
    if (!soon || (!item?.reserved && item?.status !== 'live')) continue
    const key = `${item.status}:${item.id}`
    if (noticed.has(key)) continue
    noticed.add(key)
    feedback.value = item.status === 'live' ? `${item.title || '直播'} 已开播` : `${item.title || '直播'} 即将开播`
  }
}
async function reloadReservations(still) {
  try {
    const response = await get('/front/api/live/reservations', {})
    const data = response?.data && typeof response.data === 'object' ? response.data : {}
    if (!still()) return
    reservations.value = Array.isArray(data.upcoming) ? data.upcoming : []
    noteReservations([...(reservations.value), ...(Array.isArray(data.started) ? data.started : [])])
  } catch { if (still()) reservations.value = [] }
}
async function load() {
  if (loading.value) return
  const still = request.begin(); loading.value = true; error.value = ''
  try { const data = unwrapRecords(await get('/front/api/live/list', {}, { silent: true })); if (still()) streams.value = data.filter(item => item.stream_id && (!item.status || item.status === 'live')) }
  catch { if (still()) error.value = '直播列表未能加载，请点击刷新重试' }
  finally { if (still()) loading.value = false }
  if (still()) await reloadReservations(still)
}
async function toggleReservation(item) {
  if (!current() || !props.active || !item || item.mine || reserveBusy.value) return
  reserveBusy.value = true
  try {
    await post(item.reserved ? '/front/api/live/reservations/unsubscribe' : '/front/api/live/reservations/subscribe', { reservation_id: item.id })
    if (!current()) return
    feedback.value = item.reserved ? '已取消预约' : '已预约，开播前会提醒'
    await reloadReservations(current)
  } catch { if (current()) feedback.value = '预约失败，请稍后重试' }
  finally { reserveBusy.value = false }
}
function watchStream(id) { if (/^live_[a-z0-9]+$/i.test(String(id))) emit('navigate', { url: `/pages/live/watch?stream_id=${encodeURIComponent(id)}` }) }
function join() {
  const match = entry.value.match(/(?:^|[\s：:=/])((?:live_)[a-z0-9]+)(?=$|[\s?&#])/i)
  if (!match) { entryError.value = '没有识别到直播 ID，请复制完整邀请后重试'; return }
  entryError.value = ''; watchStream(match[1])
}
async function copy(stream) {
  if (!current()) return
  try { await copyDesktopText(desktopLiveInviteText(stream)); if (current()) feedback.value = '直播邀请已复制' }
  catch { if (current()) feedback.value = '复制失败，请检查浏览器剪贴板权限后重试' }
}
function invite(stream) {
  if (!current() || !props.active || invitation.value || !/^live_[a-z0-9]+$/i.test(String(stream?.stream_id || ''))) return
  invitation.value = {stream_id:stream.stream_id,title:stream.title || 'LINKX 直播'}
}
function openRoute(path, params = {}) { if(path === '/pages/live/watch' && params.stream_id) { watchStream(params.stream_id); return true } if(path === '/pages/live/index') { emit('navigate',{url:path}); return true } return false }
defineExpose({ openRoute, invite })
</script>
<style scoped>
.live-entry { max-width: 820px; margin-bottom: 30px; }
.live-entry label { display: block; margin-bottom: 12px; font-weight: 500; }
.live-entry input { flex: 1; min-width: 180px; }
.section-heading { display: flex; align-items: center; justify-content: space-between; margin-bottom: 18px; }
.stream-grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(min(100%, 300px), 1fr)); gap: 18px; }
.upcoming-grid { margin-bottom: 28px; }
.stream-card h2 { margin-top: 18px; overflow-wrap: anywhere; }
.stream-card p { margin: 8px 0 20px; font-size: 12px; color: var(--pc-muted); overflow-wrap: anywhere; }
.stream-mark { display: flex; align-items: center; justify-content: space-between; }
.stream-mark img { width: 30px; height: 30px; }
.stream-mark span { background: #e8f6ef; color: #14683b; padding: 3px 9px; border-radius: 5px; font-size: 12px; }
.live-share-status { margin-top: 16px; padding: 14px 16px; border: 1px solid var(--pc-line, #e5eaf1); border-radius: 10px; color: var(--pc-muted, #65758b); }
.live-share-status p { margin: 0; line-height: 1.6; }
.live-share-status button { margin-top: 10px; }
</style>
