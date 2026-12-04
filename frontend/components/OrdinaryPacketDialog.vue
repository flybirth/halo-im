<template>
  <view class="packet-overlay" @click.self="$emit('close')">
    <view class="packet-panel" :class="{ 'packet-unopened': packet?.can_open, 'packet-receipt': packet && !packet.can_open }"
      role="dialog" aria-modal="true" :aria-label="packetId ? (packet?.can_open ? '拆红包' : '红包详情') : '发红包'">
      <header class="packet-head">
        <strong>{{ packetId ? (packet?.can_open ? '拆红包' : '红包详情') : '发红包' }}</strong>
        <button type="button" class="close" aria-label="关闭" @click="$emit('close')">×</button>
      </header>
      <view v-if="!packetId" class="packet-content">
        <view v-if="groupId" class="packet-modes">
          <button v-for="mode in ['random','equal']" :key="mode" type="button" :disabled="busy || Boolean(pending)" :class="{ chosen: kind===mode }" :aria-pressed="kind===mode" @click="kind=mode">{{ ordinaryPacketKinds[mode] }}</button>
        </view>
        <label>{{ kind==='equal' ? '单份金额' : '红包金额' }}
          <input v-model="amount" :disabled="busy || Boolean(pending)" type="digit" maxlength="12" placeholder="0.00" />
        </label>
        <label v-if="groupId">红包份数<input v-model="shares" :disabled="busy || Boolean(pending)" type="number" maxlength="3" placeholder="最多 100 份" /></label>
        <label>祝福语<input v-model="greeting" :disabled="busy || Boolean(pending)" maxlength="30" placeholder="恭喜发财，大吉大利" /></label>
        <view class="packet-line"><text>将扣除</text><strong>{{ total ? (total/100).toFixed(2) : '0.00' }} 积分</strong></view>
        <view class="packet-line"><text>可用积分</text><text>{{ balance ?? '—' }}</text></view>
        <button type="button" class="packet-primary" :disabled="busy || (!pending && !valid)" @click="send">
          {{ busy ? '发送中' : pending ? '重试确认发送' : '发红包' }}
        </button>
      </view>
      <view v-else-if="packet?.can_open" class="packet-cover">
        <MyAvatar :name="packet.sender_name" :size="88" />
        <text class="packet-sender">{{ packet.sender_name }}的红包</text>
        <strong class="packet-greeting">{{ packet.greeting }}</strong>
        <button type="button" class="packet-open" :class="{ 'packet-opening': busy }"
          :disabled="busy" :aria-busy="busy" @click="claim">{{ busy ? '开启中' : '开' }}</button>
      </view>
      <view v-else-if="packet" class="packet-content packet-receipt-content">
        <view class="packet-result">
          <MyAvatar :name="packet.sender_name" :size="80" />
          <text class="packet-sender">{{ packet.sender_name }}的红包</text>
          <strong class="packet-greeting">{{ packet.greeting }}</strong>
          <strong v-if="packet.my_amount" class="packet-own-amount">{{ packet.my_amount }} <text>积分</text></strong>
          <text v-else class="packet-result-status">{{ packetStatus(packet) }}</text>
          <text class="packet-progress">{{ ordinaryPacketKinds[packet.kind] }} · {{ packet.claimed }}/{{ packet.shares }} 份</text>
          <text v-if="packet.my_amount" class="packet-result-status">{{ packetStatus(packet) }} · 已存入我的积分</text>
        </view>
        <view v-if="packet.amount" class="packet-line"><text>发出金额</text><text>{{ packet.amount }} 积分</text></view>
        <strong v-if="packet.claims?.length" class="packet-claim-heading">领取明细</strong>
        <view v-for="record in packet.claims" :key="record.id" class="packet-claim">
          <MyAvatar :src="record.avatar" :name="record.nickname" :size="60" />
          <view class="claim-name"><strong>{{ record.nickname }}</strong><text>{{ record.created_at }}</text></view>
          <view class="claim-value"><strong>{{ record.amount }}</strong><text v-if="record.id===packet.best_claim_id">手气最佳</text></view>
        </view>
        <text v-for="event in refunds" :key="event.id">{{ event.text }}</text>
      </view>
      <text v-else-if="!error" class="packet-content" role="status">正在加载红包…</text>
      <view v-if="error" class="packet-error" role="alert">{{ error }} <button v-if="packetId && !packet" type="button" @click="load">重试</button></view>
    </view>
  </view>
</template>

<script setup>
import { computed, onBeforeUnmount, onMounted, ref } from 'vue'
import MyAvatar from './MyAvatar/index.vue'
import { claimOrdinaryPacket, ordinaryPacketBalance, ordinaryPacketDetail, ordinaryPacketKinds, ordinaryPacketRequestId, packetStatus, sendOrdinaryPacket } from '../api/ordinaryPackets.js'
import { getIMUserID } from '../utils/storage.js'

const props = defineProps({ packetId: String, groupId: String, recipientId: String })
const emit = defineEmits(['close'])
const packet = ref(null)
const busy = ref(false)
const error = ref('')
const balance = ref(null)
const pending = ref(null)
const kind = ref(props.groupId ? 'random' : 'single')
const amount = ref('')
const shares = ref(props.groupId ? '' : '1')
const greeting = ref('')
const storageKey = ['ordinary-packet', getIMUserID(), props.groupId || props.recipientId].join(':')
const minor = computed(() => /^\d+(\.\d{1,2})?$/.test(amount.value) ? Math.round(Number(amount.value)*100) : 0)
const count = computed(() => /^\d+$/.test(shares.value) ? Number(shares.value) : 0)
const total = computed(() => kind.value==='equal' ? minor.value*count.value : minor.value)
const valid = computed(() => count.value>=1 && count.value<=100 && total.value>=count.value && total.value<=count.value*20000)
const refunds = computed(() => packet.value?.feedback.filter(event => event.id.startsWith('refund:')) ?? [])
let timer
let active = true
let loading = false
let revision = 0

function apply(value) {
  ++revision
  packet.value = value
  uni.$emit('linkx:ordinary-packet-update', value)
}

async function load() {
  if (loading || busy.value || (typeof document !== 'undefined' && document.hidden)) return
  const start = revision
  loading = true
  try {
    const value = await ordinaryPacketDetail(props.packetId)
    if (active && start === revision) { error.value = ''; apply(value) }
  } catch (failure) {
    if (active && !packet.value) error.value = failure.message
  } finally { loading = false }
}

async function claim() {
  if (busy.value) return
  busy.value = true
  error.value = ''
  ++revision
  try {
    const value = await claimOrdinaryPacket(props.packetId)
    if (active) apply(value)
  } catch (failure) {
    if (active) error.value = failure.message
  } finally { busy.value = false }
}

async function send() {
  if (busy.value || (!pending.value && !valid.value)) return
  busy.value = true
  error.value = ''
  try {
    if (!pending.value) {
      pending.value = {
        kind: kind.value, shares: count.value, amount: (minor.value/100).toFixed(2), greeting: greeting.value,
        group_id: props.groupId || '', recipient_id: props.recipientId || '', request_id: ordinaryPacketRequestId(),
      }
      uni.setStorageSync(storageKey, pending.value)
    }
    const value = await sendOrdinaryPacket(pending.value)
    if (['publishing', 'publish_unknown', 'publish_failed'].includes(value.status)) {
      if (active) error.value = packetStatus(value)
      return
    }
    uni.removeStorageSync(storageKey)
    if (active) {
      pending.value = null
      if (value.status === 'cancelled') {
        error.value = packetStatus(value)
      } else {
        apply(value)
        emit('close')
      }
    }
  } catch (failure) {
    if (Number(failure.code) === 1001) { uni.removeStorageSync(storageKey); pending.value = null }
    if (active) error.value = failure.message || '发送结果暂未确认，请重试'
  } finally { busy.value = false }
}

onMounted(async () => {
  if (props.packetId) {
    void load()
    timer = setInterval(() => {
      if (!['filled','expired','cancelled'].includes(packet.value?.status)) void load()
    }, 5000)
  } else {
    const saved = uni.getStorageSync(storageKey)
    if (saved?.request_id) {
      pending.value = saved
      kind.value = saved.kind
      shares.value = String(saved.shares)
      amount.value = saved.amount
      greeting.value = saved.greeting
    }
    try { balance.value = (await ordinaryPacketBalance()).balance } catch {}
  }
})
onBeforeUnmount(() => { active = false; clearInterval(timer) })
</script>

<style scoped>
.packet-overlay{position:fixed;inset:0;z-index:2300;display:grid;place-items:center;padding:16px;background:#1020369e}
.packet-panel{width:min(100%,410px);max-height:86dvh;overflow:auto;border-radius:18px;background:#fff;color:#263448;font-size:14px}
.packet-head{position:sticky;top:0;z-index:1;display:flex;justify-content:space-between;align-items:center;padding:12px 18px;border-bottom:1px solid #eee4de;background:#fff;color:#55241f;font-size:18px}
.packet-panel button{margin:0;border:0;font-size:14px;line-height:1.4}
.packet-panel button::after{display:none}
.close{height:36px;width:36px;padding:0;border-radius:50%;background:#f6ede7;color:#6b453d;font-size:22px!important}
.packet-content{display:grid;gap:14px;padding:18px}
.packet-content label{display:grid;gap:6px}
.packet-content input{background:#fbf8f5;border:1px solid #eddad0;border-radius:8px;min-height:35px;padding:4px 10px}
.packet-modes{display:flex;gap:10px}
.packet-modes button{flex:1;border:1px solid #eed9cd;border-radius:8px;background:#faf5ef;color:#672e21;padding:9px}
.packet-modes .chosen{background:#f7ded0;border-color:#c15b43}
.packet-line,.packet-claim{display:flex;align-items:center;justify-content:space-between;gap:10px}
.packet-primary{width:100%;padding:12px;background:#af382e;color:#fff;border-radius:9px}
.packet-content button[disabled]{opacity:.55}
.packet-panel.packet-unopened{width:min(100%,328px);background:linear-gradient(155deg,#b84430,#922b25);color:#fff5e7}
.packet-unopened .packet-head{background:transparent;color:#fff5e7;border-color:#ffffff26;font-size:15px}
.packet-unopened .close{color:#fff5e7;background:#741b2155}
.packet-cover,.packet-result{display:grid;justify-items:center;text-align:center;gap:10px;overflow-wrap:anywhere}
.packet-cover{padding:24px 22px 40px}
.packet-cover .packet-sender{color:#ffe0bd}
.packet-sender,.packet-progress{font-size:13px}
.packet-greeting{font-size:21px;line-height:1.4}
.packet-result{padding:24px 16px 20px;background:#fbf1e9;color:#683a30;border-radius:14px}
.packet-result-status{font-size:13px;color:#76544c}
.packet-own-amount{margin:4px 0;color:#8b3629;font-size:36px;font-variant-numeric:tabular-nums}
.packet-own-amount text{font-size:14px}
.packet-panel .packet-open{width:70px;height:70px;margin-top:17px;padding:0;background:#f6d08c;border-radius:50%;border:3px solid #fbe3ae;box-shadow:0 3px 0 #b97239;color:#602d1c;font-size:25px;font-weight:bold}
.packet-panel .packet-opening{font-size:14px;animation:packet-open-pulse .7s ease-in-out infinite alternate}
.packet-claim-heading{color:#422e29}
@keyframes packet-open-pulse{to{transform:scale(.94);opacity:.78}}
@media (prefers-reduced-motion:reduce){.packet-panel .packet-opening{animation:none}}
.packet-claim{border-bottom:1px solid #eee9e3;padding-bottom:8px}
.claim-name,.claim-value{display:grid;gap:3px;overflow-wrap:anywhere}.claim-name{flex:1}.claim-value{text-align:right}
.claim-name text,.claim-value text{font-size:12px;color:#6c5e59}
.packet-error{display:flex;align-items:center;gap:12px;padding:0 18px 16px;color:#a62b26}
.packet-unopened .packet-error{color:#ffefdc}
@media (max-width:540px){
  .packet-panel.packet-receipt{position:absolute;inset:0;width:100%;max-height:100%;border-radius:0}
  .packet-receipt .packet-head{padding-top:max(12px,env(safe-area-inset-top))}
  .packet-receipt-content{padding-bottom:max(18px,env(safe-area-inset-bottom))}
}
</style>
