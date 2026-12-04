<template>
  <view class="packet-wrap">
    <button ref="element" type="button" class="packet-card" :class="'packet-card--' + tone" @click.stop="$emit('open', card.packet_id)">
      <view class="card-body">
        <view class="packet-icon" aria-hidden="true"><view class="packet-seal" /></view>
        <view class="card-copy">
          <text class="card-greeting">{{ packet?.greeting || card.greeting }}</text>
          <text class="card-status">{{ stateLabel }}</text>
        </view>
      </view>
      <text class="card-label">积分红包</text>
    </button>
    <text v-for="event in recentFeedback" :key="event.id" class="packet-feedback">{{ event.text }}</text>
  </view>
</template>

<script setup>
import { computed, onBeforeUnmount, onMounted, ref, watch } from 'vue'
import { ordinaryPacketDetail, packetStatus } from '../api/ordinaryPackets.js'

const props = defineProps({ card: { type: Object, required: true } })
defineEmits(['open'])
const element = ref(null)
const packet = ref(null)
const recentFeedback = computed(() => packet.value?.feedback.slice(-3) ?? [])
const tone = computed(() => {
  const current = packet.value
  if (!current) return 'ready'
  if (['expired', 'refund_pending', 'cancelled', 'publish_failed'].includes(current.status)) return 'closed'
  if (current.my_amount || current.status === 'filled') return 'received'
  return 'ready'
})
const stateLabel = computed(() => {
  if (!packet.value) return '查看红包'
  if (packet.value.can_open) return '待领取'
  if (packet.value.status === 'open' && packet.value.is_sender && !packet.value.my_amount) return '待对方领取'
  return packetStatus(packet.value)
})
let active = false
let observer
let timer
let disposed = false
let loading = false
let revision = 0

function update(value) {
  if (value?.id === props.card.packet_id) {
    ++revision
    packet.value = value
  }
}

async function refresh() {
  if (!active || loading || (typeof document !== 'undefined' && document.hidden)
    || ['filled', 'expired', 'cancelled'].includes(packet.value?.status)) return
  const id = props.card.packet_id
  const start = revision
  loading = true
  try {
    const result = await ordinaryPacketDetail(id, true)
    if (!disposed && revision === start && id === props.card.packet_id) update(result)
  } catch {
    // An offline card remains usable and is checked again on return.
  } finally { loading = false }
}

watch(() => props.card.packet_id, () => { ++revision; packet.value = null; void refresh() })
onMounted(() => {
  uni.$on('linkx:ordinary-packet-update', update)
  const node = element.value?.$el || element.value
  if (typeof IntersectionObserver === 'function' && node?.nodeType === 1) {
    observer = new IntersectionObserver(([entry]) => { active = entry.isIntersecting; void refresh() })
    observer.observe(node)
  } else {
    active = true
    void refresh()
  }
  if (typeof document !== 'undefined') document.addEventListener('visibilitychange', refresh)
  timer = setInterval(refresh, 15000)
})
onBeforeUnmount(() => {
  disposed = true
  observer?.disconnect()
  clearInterval(timer)
  if (typeof document !== 'undefined') document.removeEventListener('visibilitychange', refresh)
  uni.$off('linkx:ordinary-packet-update', update)
})
</script>

<style scoped>
.packet-wrap{display:grid;gap:5px;width:min(238px,68vw);text-align:left}
.packet-card{--surface:#b74725;--ink:#fff8ee;--hint:#ffebe0;--band:#a63b1f;--envelope:#8e2d20;--flap:#d7663e;--seal:#ffd58a;display:block;width:100%;margin:0;padding:0;overflow:hidden;box-sizing:border-box;text-align:left;color:var(--ink);background:var(--surface);border:0;border-radius:10px;line-height:1.35}
.packet-card::after{border:0}
.packet-card:focus-visible{outline:2px solid #944126;outline-offset:2px}
.card-body{display:flex;min-height:64px;align-items:center;gap:12px;padding:9px 13px;box-sizing:border-box}
.packet-icon{position:relative;width:33px;height:39px;flex:none;overflow:hidden;border-radius:6px;background:var(--envelope)}
.packet-icon::before{content:'';position:absolute;inset:-10px -4px auto;height:30px;border-radius:0 0 50% 50%;background:var(--flap)}
.packet-seal{position:absolute;top:16px;left:50%;width:10px;height:10px;border-radius:50%;transform:translateX(-50%);background:var(--seal)}
.card-copy{display:grid;gap:3px;min-width:0}
.card-greeting{display:-webkit-box;overflow:hidden;-webkit-line-clamp:2;-webkit-box-orient:vertical;font-size:15px;font-weight:650;overflow-wrap:anywhere}
.card-status,.card-label,.packet-feedback{font-size:12px}
.card-status{color:var(--hint)}
.card-label{display:block;background:var(--band);padding:5px 13px;color:var(--hint)}
.packet-card--received{--surface:#f5dfcf;--ink:#65352a;--hint:#755044;--band:#efcfbb;--envelope:#b3654b;--flap:#ce896c;--seal:#f5d79f}
.packet-card--closed{--surface:#f1eae5;--ink:#574742;--hint:#64514a;--band:#e9dfd8;--envelope:#947c72;--flap:#ac9388;--seal:#e0cdb1}
.packet-feedback{padding:0 3px;color:#586779;overflow-wrap:anywhere}
</style>
