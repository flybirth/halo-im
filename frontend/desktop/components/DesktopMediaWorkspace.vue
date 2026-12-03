<template>
  <section class="pc-media-workspace" aria-label="实时会话">
    <header class="pc-media-heading"><div><span class="pc-media-kind">{{ heading }}</span><p>通话与讨论同屏进行</p></div><button @click="requestClose">{{ route === '/pages/call/index' ? '结束通话' : '离开' }}</button></header>
    <MeetingRoom v-if="route === '/pages/meeting/room'" ref="session" :key="sessionKey" :desktop-active="active" desktop-mode :desktop-options="params" @close="$emit('close')" @invite="invite('meeting', $event)" />
    <LiveStudio v-else-if="route === '/pages/live/index'" ref="session" :key="sessionKey" :desktop-active="active" desktop-mode @close="$emit('close')" @navigate="$emit('navigate', $event)" @invite="invite('live', $event)" />
    <LiveWatch v-else-if="route === '/pages/live/watch'" ref="session" :key="sessionKey" :desktop-active="active" desktop-mode :desktop-options="params" @close="$emit('close')" @navigate="$emit('navigate', $event)" @invite="invite('live', $event)" />
    <CallRoom v-else-if="route === '/pages/call/index'" ref="session" :key="sessionKey" :desktop-active="active" desktop-mode @close="$emit('close')" />
    <div v-else class="pc-media-empty">该会话已不可用<button @click="$emit('close')">返回</button></div>
    <DesktopMediaInvitation v-if="invitation" :kind="invitation.kind" :row="invitation.row" @close="invitation = null" />
  </section>
</template>
<script setup>
import { computed, ref } from 'vue'
import MeetingRoom from '../../pages/meeting/room.vue'
import LiveStudio from '../../pages/live/index.vue'
import LiveWatch from '../../pages/live/watch.vue'
import CallRoom from '../../pages/call/index.vue'
import DesktopMediaInvitation from './DesktopMediaInvitation.vue'
const props = defineProps({ active: {type:Boolean,default:true}, route: { type: String, required: true }, params: { type: Object, default: () => ({}) } })
const emit = defineEmits(['close', 'navigate', 'invite'])
const session = ref(null)
const invitation = ref(null)
const heading = computed(() => ({ '/pages/meeting/room': '会议', '/pages/live/index': '直播工作台', '/pages/live/watch': '观看直播', '/pages/call/index': '通话' })[props.route] || '实时会话')
const sessionKey = computed(() => `${props.route}:${props.params.meeting_code || props.params.stream_id || ''}`)
function invite(kind, row) { invitation.value = {kind,row} }
async function requestClose() { if (session.value?.requestDesktopClose) await session.value.requestDesktopClose(); else emit('close') }
defineExpose({ requestClose })
</script>
<style scoped>
.pc-media-workspace{height:100%;min-height:0;display:flex;flex-direction:column;background:#fff;color:var(--pc-ink,#14213a);overflow:hidden;font-family:var(--linkx-font-sans)}.pc-media-heading{display:flex;justify-content:space-between;align-items:center;gap:16px;padding:14px 24px;border-bottom:1px solid var(--pc-line,#e5eaf1);flex:none}.pc-media-kind{font-size:18px;font-weight:600}.pc-media-heading p{display:inline;margin-left:14px;color:var(--pc-muted,#65758b);font-size:12px}.pc-media-heading button{font:inherit;padding:8px 16px;border:1px solid #e5eaf1;background:white;border-radius:7px;color:#a43543;cursor:pointer}.pc-media-empty{padding:48px;text-align:center}
</style>
