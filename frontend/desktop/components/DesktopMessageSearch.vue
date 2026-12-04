<template>
  <aside ref="panel" class="pc-message-search" aria-label="查找聊天记录" @keydown.esc.stop.prevent="close">
    <header><h3>聊天记录</h3><button type="button" aria-label="关闭聊天记录" @click="close">×</button></header>
    <form class="pc-search-form" @submit.prevent="search"><input ref="input" v-model="keyword" maxlength="100" aria-label="聊天记录关键词" placeholder="搜索文字、文件名或发送人" /><button type="submit" :disabled="state.status === 'loading'">搜索</button></form>
    <div class="pc-search-filters" aria-label="消息类型"><button v-for="item in filters" :key="item.label" type="button" :aria-pressed="filter === item.label" :class="{selected:filter === item.label}" @click="chooseFilter(item.label)">{{ item.label }}</button></div>
    <p v-if="state.error" class="pc-search-error" role="status">{{ state.error }}</p>
    <div v-if="state.context" class="pc-search-context">
      <button type="button" class="pc-search-link" @click="service.closeContext()">← 返回搜索结果</button>
      <p>该条消息的前后记录 · 每侧最多 {{state.context.count || 20}} 条</p><span v-if="state.contextLoading" role="status">正在加载…</span>
      <p v-if="state.contextError" class="pc-search-error">{{ state.contextError }}</p>
      <article v-for="message in visibleContext" :key="messageID(message)" :class="{target:messageID(message) === state.context.selectedID}"><small>{{ message.senderNickname || '用户' }} · {{ time(message) }}</small>
        <a v-if="message.contentType===102 && media(message)" :href="media(message)" target="_blank" rel="noopener noreferrer"><img :src="media(message)" alt="上下文图片消息" loading="lazy" /></a>
        <audio v-else-if="message.contentType===103 && media(message)" :src="media(message)" controls preload="none" @play="pauseOthers($event)" />
        <video v-else-if="message.contentType===104 && media(message)" :src="media(message)" controls playsinline preload="none" @play="pauseOthers($event)" />
        <a v-else-if="message.contentType===105 && media(message)" :href="media(message)" target="_blank" rel="noopener noreferrer">{{message.fileElem?.fileName || '打开文件'}}</a>
        <button v-else-if="isMeetingInviteMessage(message) && hasProjectFeature(userStore.selfInfo, 'meeting')" type="button" class="pc-search-link" @click="$emit('navigate',`/pages/meeting/entry?meeting_code=${encodeURIComponent(getCustomMessageData(message).meeting_code)}`)">查看会议邀请 · {{getCustomMessageData(message).title || 'Halo 会议'}}</button>
        <button v-else-if="isLiveInviteMessage(message) && hasProjectFeature(userStore.selfInfo, 'live')" type="button" class="pc-search-link" @click="$emit('navigate',`/pages/live/watch?stream_id=${encodeURIComponent(getCustomMessageData(message).stream_id)}`)">查看直播 · {{getCustomMessageData(message).title || 'Halo 直播'}}</button>
        <DesktopRichMessage v-else-if="[107,108,109,115].includes(message.contentType) || isStickerCustomMessage(message) || callRecordPresentation(message)" :message="message" :can-redial="active && conversation.conversationType===1" @user="$emit('user',$event)" @call="$emit('call',$event)" />
        <p v-else>{{ label(message) }}</p>
      </article>
      <button v-if="state.context.hasMore || state.contextError" type="button" class="pc-search-more" :disabled="state.contextLoading" @click="service.moreContext()">{{state.contextError?'重试加载上下文':'展开更多前后记录'}}</button>
    </div>
    <div v-else class="pc-search-results">
      <p v-if="state.status === 'idle'" class="pc-search-empty">搜索当前会话，或按类型查找图片、语音和文件。</p>
      <p v-else class="pc-search-coverage" role="status">已检索 {{ state.scanned }} 条记录 · 找到 {{ state.results.length }} 条{{ state.limited ? '（已达展示上限）' : '' }}</p>
      <button v-for="message in visibleResults" :key="messageID(message)" type="button" class="pc-search-result" @click="openResult(message)"><small>{{ message.senderNickname || '用户' }} · {{ time(message) }}</small><span>{{ label(message) }}</span><b>查看上下文 →</b></button>
      <p v-if="state.status === 'loading'" class="pc-search-empty" role="status">正在搜索…</p>
      <p v-else-if="state.status === 'ready' && !visibleResults.length" class="pc-search-empty">{{ state.hasMore ? '已检索的记录中没有找到，可继续搜索更早记录。' : '当前可读取的记录中没有找到。' }}</p>
      <p v-if="state.limited" class="pc-search-coverage">结果较多，请增加关键词缩小范围。</p>
      <button v-else-if="state.hasMore" type="button" class="pc-search-more" :disabled="state.status === 'loading'" @click="service.more()">{{ state.status === 'error' ? '重试搜索' : '继续搜索更早记录' }}</button>
      <p v-else-if="state.status === 'ready'" class="pc-search-coverage">已检索当前可读取的记录</p>
    </div>
  </aside>
</template>

<script setup>
import { computed, ref, shallowRef, watch, onMounted, onBeforeUnmount, nextTick } from 'vue'
import { IMSDK, IMEvents, getLoginUserIDSync, isIMSessionReady } from '../../composables/useIMSDK.js'
import { getIMUserID, getAuthSessionID, isLoggedIn } from '../../utils/storage.js'
import { unwrapIMData } from '../../utils/imResponse.js'
import { formatMessageTime, isMeetingInviteMessage, isLiveInviteMessage, isStickerCustomMessage, getCustomMessageData } from '../../utils/imCommon.js'
import { messageID, safeMediaURL } from '../services/desktopChat.js'
import { isLegacyMinePacket } from '../../utils/imCommon.js'
import { createDesktopMessageSearch, searchableMessageText } from '../services/desktopMessageSearch.js'
import { callRecordPresentation } from '../services/desktopMessagePresentation.js'
import DesktopRichMessage from './DesktopRichMessage.vue'
import { useUserStore } from '../../store/user.js'
import { hasProjectFeature } from '../../utils/projectFeatures.js'

const props = defineProps({ conversation: {type:Object,required:true}, targetID:{type:String,default:''},active:{type:Boolean,default:true}, contextKey:{type:String,default:''} })
const userStore = useUserStore()
const emit = defineEmits(['close','locate','navigate','user','call'])
const input = ref(null), panel = ref(null), keyword = ref(''), filter = ref('全部')
const state = shallowRef({ status:'idle', results:[], scanned:0 })
const visibleResults = computed(() => state.value.results.filter(message => !isLegacyMinePacket(message)))
const visibleContext = computed(() => (state.value.context?.messages || []).filter(message => !isLegacyMinePacket(message)))
let disposed = false, closed = false, anchorOpened = false
const current = () => !disposed && !closed && props.active && !document.hidden
const context = () => JSON.stringify([props.contextKey, props.conversation?.conversationID, getAuthSessionID()])
const returnContext = context()
const returnFocus = typeof document === 'undefined' ? null : document.activeElement
const filters = [{label:'全部',types:[]},{label:'图片',types:[102]},{label:'语音',types:[103]},{label:'视频',types:[104]},{label:'文件',types:[105]}]
const service = createDesktopMessageSearch({ sdk:IMSDK, getOwner:()=>isLoggedIn()?getIMUserID():'', getSDKOwner:getLoginUserIDSync, ready:isIMSessionReady,
  getContext:context, current, onChange:value=>{state.value=value} })
function search() { return service.start({conversation:props.conversation,keyword:keyword.value,types:filters.find(item=>item.label===filter.value).types}) }
function chooseFilter(value) { filter.value=value; if(value!=='全部'||keyword.value.trim()) void search(); else service.reset() }
function label(message) { if(Number(message.contentType)===111)return '该消息已撤回'; return searchableMessageText({...message,senderNickname:''}) || ({102:'[图片]',103:`[语音 ${Number(message.soundElem?.duration||0)} 秒]`,104:'[视频]',110:'[分享消息]'})[Number(message.contentType)] || '[消息]' }
function time(message) { return formatMessageTime(Number(message.sendTime||message.createTime||0)) }
function media(message){return safeMediaURL(message.pictureElem?.sourcePicture?.url||message.soundElem?.sourceUrl||message.videoElem?.videoUrl||message.fileElem?.sourceUrl)}
function pauseOthers(event){panel.value?.querySelectorAll('audio,video').forEach(element=>{if(element!==event.target)element.pause()})}
function openResult(message) { if(!service.isCurrent())return; emit('locate',messageID(message)); void service.context(message) }
function revoke(result) { const data=unwrapIMData(result); if(data?.clientMsgID)service.revoke(String(data.clientMsgID)) }
function close() { closed=true;service.reset();emit('close');if(!document.hidden&&context()===returnContext&&returnFocus?.isConnected&&returnFocus.getClientRects().length)returnFocus.focus() }
function visibility() { if(document.hidden)close() }
watch(()=>[props.active,props.contextKey,props.conversation?.conversationID],()=>{service.reset();closed=false;keyword.value='';filter.value='全部'}, {flush:'sync'})
watch(visibleResults,rows=>{if(props.targetID&&!anchorOpened&&rows.length===1&&!state.value.context&&!state.value.contextLoading){anchorOpened=true;openResult(rows[0])}})
onMounted(async()=>{document.addEventListener('visibilitychange',visibility);IMSDK.on(IMEvents.OnNewRecvMessageRevoked,revoke);await nextTick();if(current()){input.value?.focus();if(props.targetID)void service.start({conversation:props.conversation,targetID:props.targetID})}})
onBeforeUnmount(()=>{disposed=true;service.destroy();document.removeEventListener('visibilitychange',visibility);IMSDK.off(IMEvents.OnNewRecvMessageRevoked,revoke)})
</script>

<style scoped>
.pc-search-context img,.pc-search-context video{display:block;max-width:100%;max-height:240px;border-radius:7px;margin-top:10px}.pc-search-context audio{max-width:100%;height:38px;margin-top:10px}.pc-search-context a{display:block;overflow-wrap:anywhere;color:#0090FC;margin-top:10px}
.pc-message-search{position:absolute;right:0;top:83px;bottom:0;width:min(400px,100%);z-index:5;display:flex;flex-direction:column;background:#fff;border-left:1px solid #e4eaf3;box-shadow:-8px 0 28px #14213a08;color:#14213a;min-height:0;font:13px var(--linkx-font-sans)}.pc-message-search *{box-sizing:border-box}.pc-message-search header{display:flex;align-items:center;justify-content:space-between;padding:18px 20px 8px}.pc-message-search h3{margin:0;font-size:16px;font-weight:600}.pc-message-search button,.pc-message-search input{font:inherit}.pc-message-search button{border:0;background:transparent;color:inherit;cursor:pointer}.pc-message-search button:disabled{opacity:.5;cursor:not-allowed}.pc-message-search button:focus-visible{outline:2px solid #0090FC;outline-offset:2px}.pc-message-search header button{font-size:24px;width:32px;height:32px}.pc-search-form{display:flex;gap:8px;padding:12px 20px}.pc-search-form input{min-width:0;flex:1;border:1px solid #dce4f0;border-radius:7px;padding:10px;background:#f8fafc;color:#14213a}.pc-search-form input:focus{outline:1px solid #0090FC}.pc-search-form button{background:#0090FC;color:white;border-radius:7px;padding:8px 14px}.pc-search-filters{display:flex;gap:6px;padding:0 20px 14px;border-bottom:1px solid #edf0f6}.pc-search-filters button{padding:6px 10px;border-radius:6px;font-size:12px}.pc-search-filters .selected{background:#edf3ff;color:#0090FC}.pc-search-results,.pc-search-context{overflow-y:auto;min-height:0;padding:12px 20px 24px;flex:1}.pc-search-coverage,.pc-search-context>p{font-size:11px;color:#6b7c94;line-height:1.7}.pc-message-search .pc-search-result{display:flex;flex-direction:column;gap:9px;padding:16px 0;text-align:left;align-items:flex-start;width:100%;border-bottom:1px solid #edf0f6}.pc-search-result small,.pc-search-context small{font-size:11px;color:#75849a}.pc-search-result span{white-space:pre-wrap;overflow-wrap:anywhere;display:-webkit-box;-webkit-line-clamp:3;-webkit-box-orient:vertical;overflow:hidden;line-height:1.7}.pc-search-result b{font-size:11px;font-weight:400;color:#0090FC}.pc-search-empty{line-height:1.9;color:#6b7c94;padding:20px 0}.pc-search-error{color:#ac5148;padding:0 20px;font-size:12px;line-height:1.7}.pc-message-search .pc-search-more{background:#f0f5ff;color:#0090FC;border-radius:7px;padding:10px;width:100%;margin-top:16px}.pc-message-search .pc-search-link{color:#0090FC;font-size:12px;padding:6px 0}.pc-search-context article{border-bottom:1px solid #edf0f6;padding:12px 8px}.pc-search-context article p{white-space:pre-wrap;overflow-wrap:anywhere;line-height:1.7}.pc-search-context article.target{border:1px solid #c6d8ff;border-radius:8px;background:#f4f7ff}.pc-search-context .pc-search-error{padding:0}
</style>
