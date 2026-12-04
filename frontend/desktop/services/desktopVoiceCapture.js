export const DESKTOP_VOICE_LIMIT_SECONDS = 60
const MIN_SECONDS = 1
const MAX_CAPTURE_BYTES = 16 * 1024 * 1024

export function voiceCaptureError(error) {
  if (['NotAllowedError', 'PermissionDeniedError', 'SecurityError'].includes(error?.name)) return '麦克风权限未开启，请在浏览器地址栏的权限设置中允许后重试'
  if (['NotFoundError', 'DevicesNotFoundError'].includes(error?.name)) return '未找到麦克风，请连接麦克风后重试'
  if (['NotReadableError', 'TrackStartError'].includes(error?.name)) return '麦克风暂不可用，请结束其他录音或通话后重试'
  return '录音未能完成，请检查麦克风后重试'
}

// Native capture containers differ (WebM/Opus on Chromium, MP4/AAC on Safari).
// Upload only interoperable RIFF PCM, never a renamed/undecoded WebM blob.
export function encodeVoiceWav(buffer, maxSeconds = DESKTOP_VOICE_LIMIT_SECONDS) {
  const sourceRate = Number(buffer?.sampleRate)
  const channels = Number(buffer?.numberOfChannels)
  const length = Number(buffer?.length)
  if (!Number.isFinite(sourceRate) || sourceRate < 8000 || sourceRate > 192000 || !Number.isInteger(channels) || channels < 1 || channels > 8 || !Number.isInteger(length) || length < 1) throw new Error('录音数据无效，请重新录制')
  const limit = Math.min(DESKTOP_VOICE_LIMIT_SECONDS, Math.max(MIN_SECONDS, Number(maxSeconds) || DESKTOP_VOICE_LIMIT_SECONDS))
  const duration = Math.min(length / sourceRate, limit)
  if (duration < MIN_SECONDS) throw new Error('录音时间太短，请至少录制 1 秒')
  const targetRate = 16000
  const samples = Math.floor(duration * targetRate)
  const data = new ArrayBuffer(44 + samples * 2)
  const view = new DataView(data)
  const ascii = (offset, text) => [...text].forEach((char, index) => view.setUint8(offset + index, char.charCodeAt(0)))
  ascii(0, 'RIFF'); view.setUint32(4, 36 + samples * 2, true); ascii(8, 'WAVE')
  ascii(12, 'fmt '); view.setUint32(16, 16, true); view.setUint16(20, 1, true)
  view.setUint16(22, 1, true); view.setUint32(24, targetRate, true); view.setUint32(28, targetRate * 2, true)
  view.setUint16(32, 2, true); view.setUint16(34, 16, true); ascii(36, 'data'); view.setUint32(40, samples * 2, true)
  const inputs = Array.from({ length: channels }, (_, index) => buffer.getChannelData(index))
  if (inputs.some(input => input.length < length)) throw new Error('录音数据不完整，请重新录制')
  const ratio = sourceRate / targetRate
  for (let index = 0; index < samples; index += 1) {
    const start = index * ratio, end = Math.min(length, (index + 1) * ratio)
    let weighted = 0
    for (let frame = Math.floor(start); frame < Math.ceil(end); frame += 1) {
      const weight = Math.min(end, frame + 1) - Math.max(start, frame)
      for (const input of inputs) weighted += (Number.isFinite(input[frame]) ? input[frame] : 0) * weight
    }
    const sample = Math.max(-1, Math.min(1, weighted / ((end - start) * channels)))
    view.setInt16(44 + index * 2, Math.round(sample * (sample < 0 ? 32768 : 32767)), true)
  }
  return { data, duration: Math.max(1, Math.min(DESKTOP_VOICE_LIMIT_SECONDS, Math.round(samples / targetRate))) }
}

export function createDesktopVoiceCapture(options = {}) {
  const env = {
    getUserMedia: constraints => globalThis.navigator?.mediaDevices?.getUserMedia(constraints),
    supported: () => Boolean(globalThis.isSecureContext && globalThis.navigator?.mediaDevices?.getUserMedia && globalThis.MediaRecorder && (globalThis.AudioContext || globalThis.webkitAudioContext)),
    Recorder: globalThis.MediaRecorder,
    AudioContext: globalThis.AudioContext || globalThis.webkitAudioContext,
    File: globalThis.File,
    Blob: globalThis.Blob,
    URL: globalThis.URL,
    now: () => globalThis.performance?.now?.() ?? Date.now(),
    setInterval: (fn, delay) => globalThis.setInterval(fn, delay), clearInterval: id => globalThis.clearInterval(id),
    setTimeout: (fn, delay) => globalThis.setTimeout(fn, delay), clearTimeout: id => globalThis.clearTimeout(id),
    ...options.environment,
  }
  let state = { phase: 'idle', seconds: 0, message: '', previewURL: '', result: null }
  let scope = { active: true, disabled: false, visible: true, contextKey: '' }
  let generation = 0, disposed = false, stream = null, recorder = null, decoder = null, timer = null, watchdog = null
  let chunks = [], capturedBytes = 0, startedAt = 0, limitReached = false
  const trackListeners = []
  const snapshot = () => ({ ...state })
  const publish = update => { state = { ...state, ...update }; if (!disposed) options.onChange?.(snapshot()) }
  const permitted = () => !disposed && scope.active && !scope.disabled && scope.visible && Boolean(scope.contextKey)
  const valid = token => token === generation && permitted()
  function releaseTracks() {
    for (const [track, fn] of trackListeners.splice(0)) track.removeEventListener?.('ended', fn)
    for (const track of stream?.getTracks?.() || []) { try { track.stop() } catch { /* Already disconnected. */ } }
    stream = null
  }
  function releaseDecoder() {
    const current = decoder; decoder = null
    try { Promise.resolve(current?.close?.()).catch(() => {}) } catch { /* Closing an already closed context is harmless. */ }
  }
  function releaseCapture() {
    if (timer !== null) env.clearInterval(timer)
    if (watchdog !== null) env.clearTimeout(watchdog)
    timer = watchdog = null
    const current = recorder; recorder = null
    if (current) {
      current.ondataavailable = current.onstop = current.onerror = null
      try { if (current.state !== 'inactive') current.stop() } catch { /* Tracks are stopped below regardless. */ }
    }
    releaseTracks(); releaseDecoder(); chunks = []; capturedBytes = 0
  }
  function releasePreview() { if (state.previewURL) { env.URL.revokeObjectURL(state.previewURL); state.previewURL = '' } }
  function cancel(message = '') {
    generation += 1; releaseCapture(); releasePreview()
    publish({ phase: 'idle', seconds: 0, message, result: null, previewURL: '' })
  }
  function fail(message) {
    generation += 1; releaseCapture(); releasePreview()
    publish({ phase: 'error', message, result: null, previewURL: '' })
  }
  async function finish(token, mimeType, wallSeconds) {
    if (!valid(token)) return
    const parts = chunks; chunks = []
    releaseTracks()
    if (timer !== null) env.clearInterval(timer)
    if (watchdog !== null) env.clearTimeout(watchdog)
    timer = watchdog = null
    recorder = null
    if (wallSeconds < MIN_SECONDS) return fail('录音时间太短，请至少录制 1 秒')
    if (!parts.length) return fail('没有录到声音，请检查麦克风后重试')
    publish({ phase: 'processing', message: '正在准备语音…' })
    watchdog = env.setTimeout(() => { if (valid(token)) fail('语音处理超时，请重新录制') }, 15000)
    try {
      const encoded = await new env.Blob(parts, { type: mimeType }).arrayBuffer()
      if (!valid(token)) return
      const context = new env.AudioContext(); decoder = context
      const decoded = await context.decodeAudioData(encoded)
      if (!valid(token)) return
      const wav = encodeVoiceWav(decoded)
      const file = new env.File([wav.data], `voice_${Date.now()}.wav`, { type: 'audio/wav' })
      const previewURL = env.URL.createObjectURL(file)
      if (!valid(token)) { env.URL.revokeObjectURL(previewURL); return }
      if (watchdog !== null) env.clearTimeout(watchdog)
      watchdog = null; releaseDecoder()
      publish({ phase: 'ready', seconds: wav.duration, message: limitReached ? '已达到 60 秒上限，试听后可使用这段语音' : '录音已完成，可以先试听', previewURL, result: { file, duration: wav.duration, type: 'audio/wav' } })
    } catch (error) {
      if (valid(token)) fail(/录音/.test(error?.message || '') ? error.message : '语音处理失败，请重新录制；也可改用文字发送')
    }
  }
  function stop() {
    if (!permitted() || state.phase !== 'recording' || !recorder) return false
    const current = recorder
    publish({ phase: 'processing', message: '正在准备语音…' })
    if (timer !== null) env.clearInterval(timer)
    timer = null
    const token = generation
    watchdog = env.setTimeout(() => { if (valid(token)) fail('录音未能停止，请重新录制') }, 5000)
    try { current.stop(); releaseTracks(); return true } catch { fail('录音中断，请重新录制'); return false }
  }
  async function start() {
    if (!permitted() || ['requesting', 'recording', 'processing'].includes(state.phase)) return false
    cancel()
    if (!env.supported()) { fail('当前页面无法录音，请使用 HTTPS 地址和支持录音的最新版浏览器'); return false }
    const token = generation
    publish({ phase: 'requesting', message: '请允许使用麦克风' })
    try {
      // This is the only permission request, reachable solely from start().
      const acquired = await env.getUserMedia({ audio: { echoCancellation: true, noiseSuppression: true, channelCount: 1 }, video: false })
      if (!valid(token)) { for (const track of acquired?.getTracks?.() || []) track.stop(); return false }
      stream = acquired
      const tracks = stream?.getAudioTracks?.() || stream?.getTracks?.() || []
      if (!tracks.length || tracks.every(track => track.readyState === 'ended')) throw Object.assign(new Error(), { name: 'NotFoundError' })
      const mimeType = ['audio/mp4', 'audio/webm;codecs=opus', 'audio/webm', 'audio/ogg;codecs=opus'].find(type => env.Recorder.isTypeSupported?.(type)) || ''
      recorder = new env.Recorder(stream, mimeType ? { mimeType, audioBitsPerSecond: 64000 } : { audioBitsPerSecond: 64000 })
      const current = recorder
      current.ondataavailable = event => {
        if (!valid(token) || !event.data?.size) return
        capturedBytes += event.data.size
        if (capturedBytes > MAX_CAPTURE_BYTES) return fail('录音数据过大，请缩短录音后重试')
        chunks.push(event.data)
      }
      current.onstop = () => {
        current.ondataavailable = current.onstop = current.onerror = null
        if (valid(token)) void finish(token, current.mimeType || mimeType, (env.now() - startedAt) / 1000)
      }
      current.onerror = () => { if (valid(token)) fail('录音中断，请检查麦克风后重试') }
      for (const track of tracks) {
        const ended = () => { if (valid(token) && state.phase === 'recording') fail('麦克风已断开，录音未发送，请重新连接后重试') }
        track.addEventListener?.('ended', ended); trackListeners.push([track, ended])
      }
      chunks = []; capturedBytes = 0; limitReached = false
      current.start(250); startedAt = env.now()
      publish({ phase: 'recording', seconds: 0, message: '正在录音，停止后可以试听' })
      timer = env.setInterval(() => {
        if (!valid(token)) return
        const seconds = Math.min(DESKTOP_VOICE_LIMIT_SECONDS, (env.now() - startedAt) / 1000)
        publish({ seconds })
        if (seconds >= DESKTOP_VOICE_LIMIT_SECONDS) { limitReached = true; stop() }
      }, 100)
      return true
    } catch (error) { if (valid(token)) fail(voiceCaptureError(error)); return false }
  }
  function setScope(next) {
    const changed = next.contextKey !== undefined && String(next.contextKey) !== scope.contextKey
    scope = { ...scope, ...next, contextKey: String(next.contextKey ?? scope.contextKey) }
    if (changed || !permitted()) cancel()
  }
  function takePrepared() {
    if (!permitted() || state.phase !== 'ready' || !state.result) return null
    const result = state.result; cancel(); return result
  }
  function dispose() { if (disposed) return; cancel(); disposed = true }
  return { snapshot, start, stop, cancel, setScope, takePrepared, dispose }
}
