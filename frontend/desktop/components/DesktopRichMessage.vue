<template>
  <div v-if="sticker" class="rich-sticker" :aria-label="sticker.name || '表情'"><span>{{ sticker.emoji || '🙂' }}</span><small>{{ sticker.name || '' }}</small></div>
  <button v-else-if="call" type="button" class="rich-card" :disabled="!canRedial" @click="$emit('call',call.type)"><span>{{call.title}}</span><strong>{{call.result}}</strong><small>{{canRedial?'再次呼叫 →':'通话记录'}}</small></button>
  <button v-else-if="type === 108" type="button" class="rich-card" :disabled="!card.userID" @click="$emit('user',card.userID)"><span>个人名片</span><strong>{{ card.nickname || 'LINKX 用户' }}</strong><small>查看资料 →</small></button>
  <details v-else-if="type === 107" class="rich-card"><summary><span>聊天记录</span><strong>{{ merge.title || '合并消息' }}</strong><small>{{ abstracts }}</small></summary><div class="merged-items"><article v-for="(item,index) in children" :key="item.clientMsgID || index"><small>{{ item.senderNickname || '用户' }}</small><p>{{ summary(item) }}</p><a v-if="resource(item)" :href="resource(item)" target="_blank" rel="noopener noreferrer">打开附件</a></article><p v-if="!children.length">没有可展开的消息内容</p></div></details>
  <details v-else-if="type === 109" class="rich-card"><summary><span>位置</span><strong>{{ location.description || '查看位置详情' }}</strong></summary><p v-if="coordinates">纬度 {{ coordinates.latitude }}<br />经度 {{ coordinates.longitude }}</p><p v-else>位置信息不完整</p><button v-if="coordinates" type="button" @click="copyLocation">复制位置</button><small role="status">{{ notice }}</small></details>
  <span v-else>{{ summary(message) }}</span>
</template>
<script setup>
import { computed, ref } from 'vue'
import { parseIMContainer } from '../../utils/imResponse.js'
import { parseMessageByType, getCustomMessageData, isStickerCustomMessage } from '../../utils/imCommon.js'
import { getStickerByID } from '../../config/stickers.js'
import { safeMediaURL } from '../services/desktopChat.js'
import { callRecordPresentation } from '../services/desktopMessagePresentation.js'
const props=defineProps({message:Object,canRedial:Boolean});defineEmits(['user','call'])
const call=computed(()=>callRecordPresentation(props.message))
const type=computed(()=>Number(props.message?.contentType)),notice=ref('')
const card=computed(()=>parseIMContainer(props.message.cardElem)||{}),location=computed(()=>parseIMContainer(props.message.locationElem)||{})
const merge=computed(()=>parseIMContainer(props.message.mergeElem||props.message.mergerElem)||{})
const children=computed(()=>{const rows=parseIMContainer(merge.value.multiMessage);return Array.isArray(rows)?rows.slice(0,100).map(parseIMContainer).filter(Boolean):[]})
const abstracts=computed(()=>Array.isArray(merge.value.abstractList)?merge.value.abstractList.slice(0,3).join('\n'):'点击展开')
const sticker=computed(()=>{if(type.value===115)return {emoji:props.message.faceElem?.data||'🙂',name:''};if(!isStickerCustomMessage(props.message))return null;const data=getCustomMessageData(props.message);return getStickerByID(data.sticker_id)||data})
const coordinates=computed(()=>{const {latitude,longitude}=location.value;return latitude!=null&&longitude!=null&&Number.isFinite(Number(latitude))&&Number.isFinite(Number(longitude))&&Math.abs(Number(latitude))<=90&&Math.abs(Number(longitude))<=180?{latitude:Number(latitude),longitude:Number(longitude)}:null})
function summary(item){return String(parseMessageByType(item)||'[消息]')}
function resource(item){return safeMediaURL(item.fileElem?.sourceUrl||item.soundElem?.sourceUrl||item.videoElem?.videoUrl||item.pictureElem?.sourcePicture?.url)}
async function copyLocation(){try{await navigator.clipboard.writeText(`${location.value.description||''}\n纬度 ${coordinates.value.latitude}\n经度 ${coordinates.value.longitude}`);notice.value='已复制位置'}catch{notice.value='复制失败，可选中文字后复制'}}
</script>
<style scoped>
.rich-card{align-items:stretch;text-align:left!important}
.rich-card{display:flex;flex-direction:column;min-width:190px;max-width:320px;text-align:left;gap:7px;padding:5px 0!important;background:none!important}.rich-card span,.rich-card small{display:block;font-size:11px;color:#73839c;white-space:pre-wrap}.rich-card strong{display:block;font-size:14px;margin:5px 0;overflow-wrap:anywhere;color:#243752}.rich-card summary{cursor:pointer}.rich-card button,.rich-card a{font:12px var(--linkx-font-sans);color:#165dff}.rich-sticker{text-align:center;min-width:70px}.rich-sticker>span{font-size:48px}.rich-sticker>small{display:block;font-size:11px;color:#71839d}.merged-items{max-height:320px;overflow:auto}.merged-items article{border-top:1px solid #e5eaf1;padding:10px 0}.merged-items p{white-space:pre-wrap;overflow-wrap:anywhere;margin:5px 0}
</style>
