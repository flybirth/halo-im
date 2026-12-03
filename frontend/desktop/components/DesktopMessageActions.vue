<template>
  <div class="message-action-backdrop" @click.self="close" @keydown.esc.stop.prevent="close">
    <section ref="panel" class="message-action-dialog" role="dialog" aria-modal="true" aria-label="消息操作" tabindex="-1" @keydown="trapForwardFocus">
      <header><h3>消息操作</h3><button type="button" :disabled="busy" aria-label="关闭消息操作" @click="close">×</button></header>
      <p class="summary">{{ summary }}</p>
      <p v-if="error" class="error" role="alert">{{ error }}</p><p v-if="notice" role="status">{{ notice }}</p>
      <template v-if="confirming"><p>{{ confirming === 'delete' ? '删除这条消息？不会撤回对方已收到的内容。' : '以管理员身份撤回这条群消息？' }}</p><div class="actions"><button type="button" :disabled="busy" @click="confirming = ''">取消</button><button type="button" :disabled="busy" class="danger" @click="run(confirming)">{{ busy ? '处理中…' : '确认' }}</button></div></template>
      <template v-else-if="reporting"><label>举报说明<textarea v-model="reason" maxlength="500" rows="4" placeholder="请描述问题，最多500字" /></label><div class="actions"><button type="button" :disabled="busy" @click="reporting = false">取消</button><button type="button" :disabled="busy || !reason.trim()" @click="run('report')">提交举报</button></div></template>
      <template v-else>
        <div v-if="read" class="read-details"><div class="read-counts"><button type="button" :disabled="busy" :aria-pressed="readTab==='read'" @click="selectReaders('read',0)">已读 {{read.hasReadCount}} 人</button><button type="button" :disabled="busy" :aria-pressed="readTab==='unread'" @click="selectReaders('unread',0)">未读 {{read.unreadCount}} 人</button></div><ul><li v-for="member in readers" :key="member.userID"><strong>{{member.nickname || member.userID}}</strong><small>{{member.userID}}</small></li></ul><p v-if="!readers.length">{{busy?'正在加载成员…':'当前列表暂无成员'}}</p><div class="actions"><button type="button" :disabled="busy || readPage===0" @click="selectReaders(readTab,readPage-1)">上一页</button><span>{{readPage+1}} / {{Math.max(1,Math.ceil(readerIDs.length/20))}}</span><button type="button" :disabled="busy || (readPage+1)*20>=readerIDs.length" @click="selectReaders(readTab,readPage+1)">下一页</button></div></div>
        <div class="action-grid"><button v-if="confirmed" type="button" :disabled="busy" @click="run('favorite')">收藏消息</button><button type="button" :disabled="busy" @click="confirming = 'delete'">删除消息</button><button v-if="confirmed && message.sendID !== owner" type="button" :disabled="busy" @click="reporting = true">举报消息</button><button v-if="confirmed && isGroup && message.sendID === owner && Number(message.seq) > 0" type="button" :disabled="busy" @click="run('read')">群阅读详情</button><button v-if="confirmed && isGroup && canAdmin && message.sendID !== owner" type="button" :disabled="busy" @click="confirming = 'adminRevoke'">管理员撤回</button></div>
      </template>
    </section>
  </div>
</template>
<script setup>
import { computed, nextTick, onBeforeUnmount, onMounted, ref, watch } from 'vue'
import * as sdk from '../../composables/useIMSDK.js'
import { post } from '../../api/request.js'
import { getGroupMessageReadStatus, getAuthoritativeGroupMembership } from '../../api/openim.js'
import { getIMUserID, getAuthSessionID } from '../../utils/storage.js'
import { createDesktopMessageActions, actionError } from '../services/desktopMessageActions.js'
import { trapForwardFocus } from '../services/desktopForward.js'
const props=defineProps({message:Object,conversation:Object,summary:String,canAdmin:Boolean,active:Boolean,contextKey:String})
const emit=defineEmits(['close','changed']),panel=ref(null),busy=ref(false),error=ref(''),notice=ref(''),reason=ref(''),reporting=ref(false),confirming=ref(''),read=ref(null)
const readTab=ref('read'),readPage=ref(0),readers=ref([]),readerIDs=computed(()=>read.value?.[readTab.value==='unread'?'unreadUserIDs':'readUserIDs']||[])
const owner=getIMUserID(),context=props.contextKey,auth=getAuthSessionID(),returnFocus=document.activeElement
let disposed=false
const valid=()=>!disposed&&props.active&&!document.hidden&&props.contextKey===context&&getIMUserID()===owner&&getAuthSessionID()===auth
const service=createDesktopMessageActions({sdk,post,readStatus:getGroupMessageReadStatus,membership:getAuthoritativeGroupMembership,getOwner:getIMUserID,getSession:getAuthSessionID,getContext:()=>props.contextKey,current:valid})
const confirmed=computed(()=>Number(props.message?.status)===2&&Number(props.message?.contentType)!==111)
const isGroup=computed(()=>Number(props.conversation?.conversationType)===3)
function close(){if(!busy.value)emit('close')}
async function run(kind){if(busy.value||!valid())return;busy.value=true;error.value='';try{const result=await service.run(kind,props.message,props.conversation,{reason:reason.value,summary:props.summary,tab:readTab.value,page:readPage.value});if(!valid())return;if(result.read){read.value=result.read;readTab.value='read';readPage.value=0;const details=await service.run('readMembers',props.message,props.conversation,{tab:'read',page:0});if(!valid())return;readers.value=details.members}if(result.members)readers.value=result.members;if(result.notice)notice.value=result.notice;if(result.deleted||result.revoked){emit('changed',result);emit('close')}reporting.value=false;confirming.value=''}catch(e){if(valid())error.value=actionError(e)}finally{busy.value=false}}
function selectReaders(tab,page){if(busy.value)return;readTab.value=tab;readPage.value=page;readers.value=[];void run('readMembers')}
function hidden(){if(document.hidden){service.dispose();emit('close')}}
watch(()=>[props.active,props.contextKey],()=>{if(!valid()){service.dispose();emit('close')}},{flush:'sync'})
onMounted(async()=>{document.addEventListener('visibilitychange',hidden);await nextTick();if(valid())panel.value?.focus()})
onBeforeUnmount(()=>{const restore=valid();disposed=true;service.dispose();document.removeEventListener('visibilitychange',hidden);if(restore&&returnFocus?.isConnected)returnFocus.focus()})
</script>
<style scoped>
.read-details{margin-bottom:18px}.read-details ul{margin:0;padding:0;list-style:none;max-height:220px;overflow:auto}.read-details li{padding:9px 0;border-bottom:1px solid #e5eaf1}.read-details small{display:block;color:#768399;font-size:11px;margin-top:3px}.read-details .actions{align-items:center;font-size:12px}.read-counts button[aria-pressed=true]{color:#165dff!important;border-color:#8eafff!important}
.message-action-backdrop{position:fixed;inset:0;z-index:1250;background:#14213a52;display:grid;place-items:center;padding:24px}.message-action-dialog{width:min(440px,100%);padding:22px;border-radius:16px;background:#fff;font:14px var(--linkx-font-sans);color:var(--pc-ink);max-height:85vh;overflow:auto}.message-action-dialog header{display:flex;justify-content:space-between;align-items:center}.message-action-dialog h3{margin:0;font-size:18px}.message-action-dialog button{background:#f1f5fc!important;border:1px solid #e5eaf1!important;border-radius:8px;padding:10px 14px!important;font:inherit;color:#31598e!important;cursor:pointer}.message-action-dialog button:disabled{opacity:.5}.summary{color:#75849b;overflow-wrap:anywhere;max-height:100px;overflow:auto;white-space:pre-wrap}.action-grid{display:grid;grid-template-columns:1fr 1fr;gap:10px}.actions{display:flex;gap:8px;justify-content:flex-end;margin-top:12px}.message-action-dialog textarea{width:100%;box-sizing:border-box;margin-top:8px;padding:10px;border:1px solid #dbe3f0;border-radius:8px;font:inherit;resize:vertical}.error,.message-action-dialog .danger{color:#bf4650!important}.read-counts{display:flex;gap:22px;background:#f5f8fd;padding:16px;margin-bottom:14px;border-radius:9px}.message-action-dialog button:focus-visible{outline:2px solid #165dff;outline-offset:2px}
</style>
