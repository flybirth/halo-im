<template>
  <section class="pc-page call-records"><header class="pc-page-heading"><div><h1>通话记录</h1><p>查看最近通话，快速联系对方。</p></div><button :disabled="loading" @click="load(true)">刷新</button></header>
    <nav aria-label="通话类型"><button v-for="option in filters" :key="option.value" :aria-pressed="filter === option.value" :class="{selected:filter === option.value}" @click="filter = option.value">{{ option.label }}</button></nav>
    <p v-if="error" class="pc-error" role="alert">{{ error }}</p><p v-if="loading && !rows.length" class="pc-state">正在加载通话记录…</p><div v-else-if="!filtered.length && !error" class="pc-state">{{ filter === 'all' ? '暂无通话记录' : '当前分类暂无记录' }}</div>
    <ul><li v-for="row in filtered" :key="row.id"><img :src="row.call_type === 'c100' ? '/static/icons/reference-video.png' : '/static/icons/reference-phone.png'" alt="" /><div class="call-person"><strong>{{ peer(row).nickname }}</strong><p>{{ peer(row).incoming ? '呼入' : '呼出' }} · {{ row.call_type === 'c100' ? '视频通话' : '语音通话' }}</p></div><span :class="{missed:[0,2,3].includes(Number(row.status))}">{{ callRecordStatus(row, getIMUserID()) }}</span><time>{{ row.created_at }}</time><button v-if="canCall(row)" :disabled="calling" @click="callBack(row)">回拨</button></li></ul>
    <button v-if="hasMore" :disabled="loading || calling" @click="load(false)">{{ loading ? '加载中…' : '加载更多' }}</button>
  </section>
</template>
<script setup>
import { computed, onBeforeUnmount, ref, watch } from 'vue'
import { createDesktopMediaBusiness } from '../services/desktopMediaBusiness.js'
import { getIMUserID, getAuthSessionID, isOfficialCustomerService } from '../../utils/storage.js'
import { getLoginUserIDSync, isIMSessionReady } from '../../composables/useIMSDK.js'
import { useCallStore } from '../../store/call.js'
import { useContactStore } from '../../store/contact.js'
import { accessErrorMessage, localCallAccessDenied } from '../../utils/accessError.js'
import { hasProjectFeature } from '../../utils/projectFeatures.js'
import { useUserStore } from '../../store/user.js'
import { callRecordPeer, callRecordStatus, createDesktopCallRecords, filterCallRecords } from '../services/desktopCalls.js'
const props = defineProps({active:{type:Boolean,default:true}})
defineEmits(['navigate'])
const rows = ref([]), filter = ref('all'), loading = ref(false), error = ref(''), hasMore = ref(false), calling = ref(false)
const filters = [{value:'all',label:'全部'},{value:'missed',label:'未接'},{value:'audio',label:'语音'},{value:'video',label:'视频'}]
const owner = `${getIMUserID()}|${getAuthSessionID()}`, callStore = useCallStore(), contactStore = useContactStore(), userStore = useUserStore()
let disposed = false, serial = 0, page = 0
const current = () => !disposed && props.active && owner === `${getIMUserID()}|${getAuthSessionID()}`
const {get,dispose:disposeBusiness} = createDesktopMediaBusiness(current)
const read = createDesktopCallRecords({get,current})
const filtered = computed(() => filterCallRecords(rows.value,filter.value))
const peer = row => callRecordPeer(row,getIMUserID())
const canCall = row => Boolean(peer(row).userID) && hasProjectFeature(userStore.selfInfo, 'video_call') && !String(row.room_name || '').startsWith('call_group_') && Number(row.status) !== 1 && !localCallAccessDenied(peer(row).userID, {
  friendList: contactStore.friendList,
  blackList: contactStore.blackList,
  official: isOfficialCustomerService(peer(row).userID),
})
async function load(reset = true) { if(!current() || loading.value) return; const id = ++serial, next = reset ? 1 : page + 1; loading.value = true; error.value = ''; try { const result = await read(next); if(!current() || id !== serial) return; rows.value = reset ? result.items : [...new Map([...rows.value,...result.items].map(row=>[String(row.id),row])).values()]; page = next; hasMore.value = result.hasMore } catch { if(current() && id === serial) error.value = '通话记录未能加载，请重试' } finally { if(current() && id === serial) loading.value = false } }
async function callBack(row) { if(!current() || calling.value || !canCall(row)) return; if(String(getLoginUserIDSync()) !== String(getIMUserID()) || !isIMSessionReady()) { error.value = '消息连接尚未就绪，请稍后回拨'; return } if(callStore.isActive) { error.value = '请先结束当前通话'; return } calling.value = true; error.value = ''; try { await callStore.startOutgoing({...peer(row),faceURL:''},row.call_type === 'c100' ? 'c100' : 'c101') } catch (error) { if(current()) error.value = accessErrorMessage(error) || error?.message || '暂时无法发起通话，请稍后重试' } finally { if(current()) calling.value = false } }
watch(()=>props.active, active => { serial++; loading.value=false; if(active) void load(true) },{immediate:true})
onBeforeUnmount(()=>{ disposed=true; serial++; disposeBusiness() })
</script>
<style scoped>
.call-records nav{display:flex;gap:8px;border-bottom:1px solid #e5eaf1;padding-bottom:14px;margin-bottom:8px}.call-records nav button{border:0;background:transparent}.call-records nav .selected{color:#0090FC;background:#edf3ff}.call-records ul{list-style:none;margin:0 0 20px;padding:0}.call-records li{display:flex;align-items:center;gap:20px;min-height:76px;border-bottom:1px solid #e5eaf1;padding:12px 0;box-sizing:border-box}.call-records li>img{width:24px;height:24px;padding:10px;background:#f2f6fc;border-radius:8px}.call-person{flex:1;min-width:0}.call-person strong{font-size:14px;overflow-wrap:anywhere}.call-person p{font-size:12px;color:#65758b;margin-top:6px}.call-records li>span{font-size:13px;min-width:100px}.call-records time{font-size:12px;color:#65758b;min-width:140px}.call-records .missed{color:#b53a47}.call-records li button{font-size:13px}@media(max-width:1000px){.call-records li{gap:12px}.call-records time{min-width:110px;max-width:110px}.call-records li>span{min-width:70px}}
</style>
