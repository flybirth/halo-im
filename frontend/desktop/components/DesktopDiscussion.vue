<template>
  <section class="pc-discussion" :aria-label="title">
    <header><h3>{{ title }}</h3><span>{{ messages.length }} 条</span></header>
    <div ref="list" class="pc-discussion-list" role="log" :aria-label="`${title}记录`" aria-live="polite" @scroll="scrolled">
      <p v-if="!messages.length" class="pc-discussion-empty">{{ loading ? '正在加载讨论…' : '暂无讨论，开始聊两句吧' }}</p>
      <article v-for="item in messages" :key="item.id" :class="{mine:item.self}">
        <span class="pc-discussion-avatar" aria-hidden="true">{{ (item.userName || '参会者').slice(0,1) }}</span>
        <div><p class="pc-discussion-author">{{ item.self ? '我' : item.userName || '参会者' }}<time>{{ item.time }}</time></p><p class="pc-discussion-text">{{ item.text }}</p></div>
      </article>
    </div>
    <button v-if="unread" class="pc-discussion-unread" @click="latest">{{ unread > 99 ? '99+' : unread }} 条新讨论 · 回到最新</button>
    <form @submit.prevent="submit">
      <p v-if="error" class="pc-discussion-error" role="alert">{{ error }}</p>
      <p v-else-if="syncError" class="pc-discussion-error" role="status">{{ syncError }}</p>
      <textarea ref="input" v-model="draft" :aria-label="`${title}内容`" maxlength="500" rows="2" :disabled="disabled || !active" :placeholder="disabled ? '当前暂不能发送讨论' : '说点什么…'" @compositionstart="composing = true" @compositionend="composing = false" @keydown="keydown"></textarea>
      <footer><small>{{ [...draft].length }}/500 · Shift+Enter 换行</small><button type="submit" :disabled="sending || disabled || !active || !draft.trim()">{{ sending ? '发送中…' : '发送' }}</button></footer>
    </form>
  </section>
</template>
<script setup>
import { nextTick, onBeforeUnmount, onMounted, ref, watch } from 'vue'
import { createDiscussionTracker } from '../services/desktopDiscussion.js'
const props = defineProps({ title:{type:String,default:'会议讨论'}, messages:{type:Array,default:()=>[]}, contextKey:{type:String,required:true}, active:{type:Boolean,default:true}, disabled:{type:Boolean,default:false}, loading:{type:Boolean,default:false}, syncError:{type:String,default:''}, send:{type:Function,required:true} })
const draft=ref(''),sending=ref(false),error=ref(''),unread=ref(0),list=ref(null),input=ref(null)
const tracker=createDiscussionTracker()
let disposed=false,following=true,version=0,composing=false
const visible=()=>props.active&&!globalThis.document?.hidden
function sync(){unread.value=tracker.update(props.messages,{visible:visible(),following})}
async function latest(){following=true;unread.value=tracker.read();await nextTick();if(!disposed&&visible()&&list.value)list.value.scrollTop=list.value.scrollHeight}
function scrolled(){const node=list.value;if(!node)return;following=node.scrollHeight-node.scrollTop-node.clientHeight<=48;if(following&&visible())unread.value=tracker.read()}
watch(()=>props.messages.map(item=>`${item.id}:${item.self}`).join('|'),async()=>{sync();if(following&&visible())await latest()},{immediate:true,flush:'post'})
watch(()=>props.contextKey,()=>{version++;draft.value='';error.value='';sending.value=false;following=true;tracker.reset();sync();void latest()})
watch(()=>props.active,()=>{sync();if(visible()&&following)void latest();else input.value?.blur()})
function visibility(){sync();if(visible()&&following)void latest()}
function keydown(event){if(event.key==='Enter'&&!event.shiftKey&&!event.isComposing&&!composing&&event.keyCode!==229&&event.which!==229){event.preventDefault();void submit()}}
async function submit(){
 if(sending.value||props.disabled||!visible()||!draft.value.trim())return
 const raw=draft.value,serial=version,key=props.contextKey,current=()=>!disposed&&version===serial&&props.contextKey===key
 sending.value=true;error.value=''
 try{await props.send(raw);if(!current())return;if(draft.value===raw)draft.value='';await latest()}
 catch(failure){if(current())error.value=/^(发送结果未确认|账号或会话已改变|请输入 1 至 500 个字|消息正在发送)/.test(String(failure?.message||''))?failure.message:'发送未完成，请先查看讨论；内容已保留，不会自动重发'}
 finally{if(current())sending.value=false}
}
onMounted(()=>{globalThis.document?.addEventListener('visibilitychange',visibility);void latest()})
onBeforeUnmount(()=>{disposed=true;version++;globalThis.document?.removeEventListener('visibilitychange',visibility)})
</script>
<style scoped>
.pc-discussion{display:flex;flex-direction:column;min-width:0;min-height:0;overflow:hidden;border:1px solid #e5eaf1;border-radius:9px;background:#fff;color:#14213a;font-family:var(--linkx-font-sans);box-sizing:border-box}.pc-discussion header{height:46px;flex:none;display:flex;align-items:center;gap:10px;padding:0 14px;border-bottom:1px solid #e5eaf1}.pc-discussion h3{margin:0;font-size:14px;font-weight:600}.pc-discussion header span{font-size:12px;color:#65758b}.pc-discussion-list{flex:1;min-height:0;overflow:auto;padding:12px;overscroll-behavior:contain}.pc-discussion-empty{text-align:center;color:#65758b;font-size:13px;margin:32px 0}.pc-discussion article{display:flex;gap:8px;margin:0 0 16px}.pc-discussion article>div{min-width:0;flex:1}.pc-discussion-avatar{width:28px;height:28px;display:flex;flex:none;align-items:center;justify-content:center;border-radius:8px;background:#edf3ff;color:#165dff;font-size:12px}.pc-discussion-author{display:flex;flex-wrap:wrap;gap:7px;font-size:11px;color:#65758b;margin:0 0 5px}.pc-discussion time{margin-left:auto;font-size:10px}.pc-discussion-text{display:block;margin:0;padding:8px 10px;border-radius:7px;background:#f3f6fa;font-size:13px;line-height:1.7;white-space:pre-wrap;overflow-wrap:anywhere}.pc-discussion .mine .pc-discussion-text{background:#edf3ff}.pc-discussion form{padding:12px;border-top:1px solid #e5eaf1;flex:none}.pc-discussion textarea{display:block;width:100%;min-height:64px;resize:vertical;max-height:180px;padding:9px 10px;box-sizing:border-box;border:1px solid #dce4ef;border-radius:6px;background:#fff;color:#14213a;font:inherit;font-size:13px;line-height:1.6}.pc-discussion footer{display:flex;align-items:center;justify-content:space-between;gap:8px;margin-top:9px}.pc-discussion small{font-size:10px;color:#65758b}.pc-discussion button{font:inherit;font-size:12px;padding:7px 13px;line-height:1.5;border:0;border-radius:6px;background:#165dff;color:#fff;cursor:pointer;margin:0}.pc-discussion button:disabled{opacity:.45;cursor:default}.pc-discussion .pc-discussion-unread{align-self:center;background:#edf3ff;color:#165dff;margin:0 8px 8px;flex:none}.pc-discussion-error{font-size:12px;line-height:1.6;color:#a43543;margin:0 0 9px}.pc-discussion :focus-visible{outline:2px solid #165dff;outline-offset:2px}
</style>
