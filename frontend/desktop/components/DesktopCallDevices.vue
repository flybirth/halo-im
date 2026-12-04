<template>
  <div class="pc-call-devices" @click.stop>
    <button v-if="capabilities.enumerate" class="device-toggle" :aria-expanded="open" @click="toggle">设备设置</button>
    <section v-if="open" class="device-panel" aria-label="通话设备设置">
      <header><strong>通话设备</strong><button :disabled="busy" @click="close">关闭</button></header>
      <p>切换不会解除静音；设备名称由浏览器提供。</p>
      <label v-for="kind in availableKinds" :key="kind.value">{{ kind.label }}
        <select :aria-label="kind.label" :value="selected[kind.value] || ''" :disabled="busy || loading || (kind.value === 'videoinput' && !cameraEnabled)" @change="choose(kind.value, $event)">
          <option value="" disabled>选择{{ kind.label }}</option>
          <option v-for="device in rows.filter(row => row.kind === kind.value)" :key="device.id" :value="device.id">{{ device.label }}</option>
        </select>
        <small v-if="kind.value === 'videoinput' && !cameraEnabled">开启摄像头后可切换</small>
        <small v-else-if="!loading && !rows.some(row => row.kind === kind.value)">没有可用设备，请检查连接和浏览器权限</small>
      </label>
      <p v-if="loading" role="status">正在读取设备…</p><p v-if="error" role="alert">{{ error }}</p><p v-if="notice" role="status">{{ notice }}</p>
      <button :disabled="busy || loading" @click="refresh">刷新设备列表</button>
    </section>
  </div>
</template>
<script setup>
import { computed, onBeforeUnmount, ref, watch } from 'vue'
import { desktopDeviceError } from '../services/desktopCallDevices.js'
const props = defineProps({ controller: { type: Object, required: true }, cameraEnabled: { type: Boolean, default: false }, active: {type:Boolean,default:true} })
const open = ref(false), loading = ref(false), busy = ref(false), rows = ref([]), error = ref(''), notice = ref(''), selected = ref({})
const capabilities = ref(props.controller.desktopDeviceCapabilities())
const kinds = [{value:'audioinput',label:'麦克风'},{value:'videoinput',label:'摄像头'},{value:'audiooutput',label:'音频输出'}]
const availableKinds = computed(() => kinds.filter(kind => capabilities.value[kind.value]))
let disposed = false, generation = 0
const current = serial => !disposed && props.active && open.value && generation === serial && !globalThis.document?.hidden
async function refresh() {
  if (busy.value || loading.value || !open.value) return
  const serial = generation; loading.value = true; error.value = ''
  try { const result = await props.controller.listDesktopDevices(() => current(serial)); if(current(serial)) { rows.value = result; capabilities.value = props.controller.desktopDeviceCapabilities(); selected.value = props.controller.desktopSelectedDevices() } }
  catch (failure) { if(current(serial)) error.value = desktopDeviceError(failure) }
  finally { if(current(serial)) loading.value = false }
}
async function choose(kind, event) {
  const id = event.target.value, serial = generation
  event.target.value = selected.value[kind] || ''
  if (!current(serial) || busy.value || loading.value || !id) return
  busy.value = true; error.value = ''; notice.value = ''
  try { const result = await props.controller.selectDesktopDevice(kind,id,() => current(serial)); if(current(serial)) { selected.value = {...selected.value,[kind]:id}; notice.value = `已切换到 ${result.label}` } }
  catch (failure) { if(current(serial)) error.value = desktopDeviceError(failure) }
  finally { if(current(serial)) busy.value = false }
}
function close(){ generation++; open.value=false; loading.value=false; busy.value=false; error.value=''; notice.value='' }
function toggle(){ if(open.value)close();else{generation++;open.value=true;void refresh()} }
function visibility(){ if(globalThis.document?.hidden)close() }
watch(()=>props.active,value=>{if(!value)close()})
globalThis.document?.addEventListener('visibilitychange',visibility)
onBeforeUnmount(()=>{disposed=true;close();globalThis.document?.removeEventListener('visibilitychange',visibility)})
</script>
<style scoped>
.pc-call-devices{position:absolute;top:18px;right:20px;z-index:35;font-family:var(--linkx-font-sans)}.pc-call-devices button{margin:0;padding:8px 13px;border:1px solid #cbd6e4;border-radius:7px;font:inherit;font-size:13px;line-height:1.4;background:#fff;color:#14213a;cursor:pointer}.device-toggle{background:#ffffffed!important}.device-panel{position:absolute;top:45px;right:0;width:310px;max-height:calc(100dvh - 210px);overflow:auto;padding:18px;box-sizing:border-box;border:1px solid #dce4ee;border-radius:10px;background:#fff;color:#14213a;box-shadow:0 10px 30px #0003}.device-panel header{display:flex;align-items:center;justify-content:space-between;gap:12px}.device-panel strong{font-size:15px}.device-panel p,.device-panel small{font-size:12px;line-height:1.7;color:#65758b}.device-panel label{display:block;margin:15px 0;font-size:13px}.device-panel select{display:block;width:100%;margin-top:6px;padding:9px 10px;border:1px solid #cbd6e4;background:#fff;border-radius:6px;font:inherit;color:#14213a}.device-panel small{display:block;margin-top:5px}.device-panel [role=alert]{color:#ab3043}.pc-call-devices :disabled{opacity:.5;cursor:default}.pc-call-devices :focus-visible{outline:2px solid #0068FF;outline-offset:3px}
</style>
