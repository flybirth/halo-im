// User-facing wording only. Keep logging the original error object at the call
// site: this helper neither mutates it nor exposes its SDK message/URL/token.
// TRTC v5's installed error table: DEVICE_ERROR=5300, with device extra codes
// 5301..5307. A bare 5300 does not prove a permission or network problem.
const CODE_KIND = Object.freeze({
  5200: 'unsupported',
  5300: 'device',
  5301: 'device-not-found',
  5302: 'permission',
  5303: 'device-unavailable',
  5304: 'constraints',
  5305: 'invalid-state',
  5306: 'security',
  5307: 'aborted',
  5308: 'device-unavailable',
  5309: 'device-unavailable',
  5310: 'unsupported',
  5400: 'service',
  5401: 'service',
  '-100013': 'service',
  5501: 'connection',
  5502: 'connection',
  5998: 'aborted',
})

const NAME_RULES = [
  [/\b(?:NotFoundError|DevicesNotFoundError)\b/i, 'device-not-found'],
  [/\b(?:NotAllowedError|PermissionDeniedError|PermissionDismissedError)\b/i, 'permission'],
  [/\b(?:NotReadableError|TrackStartError)\b/i, 'device-unavailable'],
  [/\b(?:OverconstrainedError|ConstraintNotSatisfiedError)\b/i, 'constraints'],
  [/\bSecurityError\b/i, 'security'],
  [/\b(?:NotSupportedError|UnsupportedError)\b/i, 'unsupported'],
  [/\bInvalidStateError\b/i, 'invalid-state'],
  [/\bAbortError\b/i, 'aborted'],
  [/\bTimeoutError\b/i, 'timeout'],
  [/\bNetworkError\b/i, 'connection'],
]

function read(object, key) {
  try { return object?.[key] } catch { return undefined }
}

function numericCode(value) {
  if (typeof value === 'number') return Number.isSafeInteger(value) ? value : null
  return typeof value === 'string' && /^-?\d{1,8}$/.test(value.trim()) ? Number(value) : null
}

function evidence(error) {
  const queue = [{ value: error, depth: 0 }], seen = new Set(), texts = [], codes = []
  // SDK/browser errors can have cyclic wrappers, throwing getters, or arbitrary
  // server payloads. Inspect known fields only with bounded depth/size, never
  // JSON.stringify(error) or execute an SDK recovery handler.
  for (let i = 0; i < queue.length && i < 32; i++) {
    const { value, depth } = queue[i]
    if (typeof value === 'string') {
      texts.push(value.slice(0, 2048))
      continue
    }
    if (!value || typeof value !== 'object' || seen.has(value)) continue
    seen.add(value)
    for (const key of ['name', 'message', 'errMsg', 'reason']) {
      const text = read(value, key)
      if (typeof text === 'string') texts.push(text.slice(0, 2048))
    }
    for (const key of ['extraCode', 'code', 'errCode', 'errorCode']) {
      const code = numericCode(read(value, key))
      if (code !== null) codes.push(code)
    }
    if (depth < 6) for (const key of ['originError', 'cause', 'originalError', 'error', 'data']) {
      const child = read(value, key)
      if (typeof child === 'string' || (child && typeof child === 'object')) queue.push({ value: child, depth: depth + 1 })
    }
  }
  for (const text of texts) {
    for (const match of text.matchAll(/\b(?:extraCode|errCode|errorCode|code)["']?\s*[:=]\s*["']?(-?\d{1,8})\b/gi)) {
      codes.push(Number(match[1]))
    }
  }
  return { text: texts.join('\n'), codes }
}

/** Returns a fixed classification, never an untrusted SDK/server string. */
export function classifyCallMediaError(error) {
  const { text, codes } = evidence(error)
  // Preserve the specific DOM failure inside TRTC's generic 5300 wrapper.
  for (const [pattern, kind] of NAME_RULES) if (pattern.test(text)) return kind
  const specific = codes.map(code => CODE_KIND[code]).find(kind => kind && kind !== 'device')
  if (specific) return specific
  if (/permission\s*(?:is\s+)?(?:denied|dismissed|not\s+granted)|(?:user|system)\s+denied|权限.{0,10}(?:拒绝|未开启|未授权)/i.test(text)) return 'permission'
  if (/(?:requested|audio|video|input)\s+device\s+(?:was\s+)?not\s+found|no\s+(?:available\s+)?(?:camera|microphone|audio\s+input|video\s+input)|未(?:找到|检测到).{0,8}(?:设备|摄像头|麦克风)/i.test(text)) return 'device-not-found'
  if (/device\s+(?:is\s+)?(?:busy|in\s+use)|could\s+not\s+start\s+(?:audio|video)\s+source|设备.{0,8}占用/i.test(text)) return 'device-unavailable'
  if (/secure\s+context|insecure\s+origin/i.test(text)) return 'security'
  if (/\b(?:timed?\s*out|timeout)\b|连接超时/i.test(text)) return 'timeout'
  if (/\b(?:network|websocket)\b|\b(?:ice|connection|signaling)\s+(?:connection\s+)?(?:failed|closed|lost|refused)|failed\s+to\s+connect|网络.{0,8}(?:异常|中断)|连接.{0,8}失败/i.test(text)) return 'connection'
  if (codes.includes(5300)) return 'device'
  return 'unknown'
}

/**
 * Pure display adapter. stage: capture | connect | playback.
 * device: microphone | camera | both | screen | speaker.
 * Callers retain/log `error` separately; no permission request, retry or logging
 * is performed here, and unknown error text is deliberately not echoed.
 */
export function callMediaErrorMessage(error, options = {}) {
  const kind = classifyCallMediaError(error)
  const requestedStage = read(options, 'stage')
  const stage = ['capture', 'connect', 'playback'].includes(requestedStage) ? requestedStage : 'capture'
  const labels = { microphone: '麦克风', camera: '摄像头', both: '麦克风或摄像头', screen: '屏幕共享', speaker: '扬声器' }
  const requestedDevice = read(options, 'device')
  const target = typeof requestedDevice === 'string' && Object.prototype.hasOwnProperty.call(labels, requestedDevice) ? labels[requestedDevice] : '麦克风或摄像头'

  if (stage === 'playback') {
    if (kind === 'permission') return '浏览器已阻止自动播放，请点击恢复声音'
    if (kind === 'unsupported') return '当前浏览器无法播放通话音频，请更换支持的浏览器'
    if (kind === 'device-not-found' || kind === 'device-unavailable' || kind === 'device') return '声音输出设备不可用，请检查扬声器或耳机后重试'
    if (kind === 'aborted' || kind === 'invalid-state') return '通话声音播放已中断，请点击恢复声音'
  }
  if (kind === 'device-not-found') return `未检测到可用的${target}，请连接设备或重新选择后重试`
  if (kind === 'permission') return `${target}权限未开启，请在浏览器及系统设置中允许后重试`
  if (kind === 'device-unavailable') return `${target}暂时无法使用，可能被其他应用占用，请检查设备后重试`
  if (kind === 'constraints') return `${target}不支持当前采集设置，请重新选择设备或降低画面设置后重试`
  if (kind === 'security') return stage === 'playback'
    ? '浏览器安全设置阻止了声音播放，请检查站点权限后重试'
    : '浏览器安全设置阻止了设备访问，请使用安全连接并检查站点权限'
  if (kind === 'unsupported') return '当前浏览器不支持此通话功能，请更换支持的浏览器'
  if (kind === 'device') return `${target}启动失败，请检查设备连接和权限后重试`
  if (kind === 'aborted') return stage === 'connect' ? '通话连接已中断，请重新进入通话' : `${target}启动已中断，请重试`
  if (kind === 'invalid-state') return '通话页面状态已变化，请返回通话页面后重试'
  if (kind === 'timeout') return stage === 'capture' ? `${target}启动超时，请检查设备后重试` : '通话连接超时，请检查网络后重试'
  if (kind === 'connection') return '暂时无法连接通话服务，请检查网络后重试'
  if (kind === 'service') return '通话服务暂时不可用，请稍后重试'
  return stage === 'playback' ? '通话声音播放失败，请点击重试'
    : stage === 'connect' ? '暂时无法接通，请稍后重试'
      : `${target}启动失败，请检查设备后重试`
}
