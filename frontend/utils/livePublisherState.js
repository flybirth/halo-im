// Reservation clocks are stored as China wall time and often have no zone suffix.
export const AUDIENCE_OPEN_ZONE = '+08:00'
// Ask again soon when the computer clock is already past a still-starting room.
export const AUDIENCE_OPEN_RETRY_MS = 2000

export function audienceOpenTimeMs(value) {
  const raw = String(value ?? '').trim()
  if (!raw) return 0
  const zoned = /(?:Z|[+-]\d{2}:?\d{2})$/i.test(raw)
  const iso = raw.includes('T') ? raw : raw.replace(' ', 'T')
  const parsed = Date.parse(zoned ? iso : `${iso}${AUDIENCE_OPEN_ZONE}`)
  return Number.isNaN(parsed) ? 0 : parsed
}

// Only an explicit live status opens the audience. A future reservation waits
// for that clock. A starting row whose clock already looks past retries soon.
export function audienceOpenPlan(readyData, now = Date.now()) {
  if (String(readyData?.status || '') === 'live') return { open: true, waitUntil: 0 }
  const opensAt = audienceOpenTimeMs(readyData?.audience_opens_at)
  if (opensAt > now) return { open: false, waitUntil: opensAt }
  return { open: false, waitUntil: now + AUDIENCE_OPEN_RETRY_MS }
}

// Only explicit terminal snapshots may tear down a publisher. `starting` is a
// valid state while the SDK joins and while /ready is still in flight.
export function isLivePublisherTerminal(status) {
  return ['stopped', 'ended', 'expired', 'revoked'].includes(String(status || ''))
}

export function livePublisherFailure(stage, error) {
  if (stage === 'publish' && livePublisherDiagnostic(stage, error).serverErrorCode === -102083) {
    return '直播转推尚未开通，请管理员完成腾讯云配置后重试'
  }
  const message = String(error?.message || error?.errMsg || error?.name || '')
  if (/notallowederror|permission\s*(denied|not granted)|getusermedia/i.test(message)) {
    return '请允许浏览器使用麦克风和摄像头后重试'
  }
  return ({
    create: '暂时无法确认直播是否创建，请先检查直播状态',
    connect: '暂时无法连接直播服务，请稍后重试',
    audio: '麦克风启动失败，请检查设备后重试',
    video: '画面启动失败，请检查摄像头后重试',
    publish: '直播画面发布失败，请稍后重试',
    ready: '开播状态确认失败，请先检查直播状态',
  })[stage] || '直播启动失败，请稍后重试'
}

export function livePublisherDiagnostic(stage, error) {
  const stages = ['create', 'connect', 'audio', 'video', 'publish', 'ready']
  const names = ['Error', 'NotAllowedError', 'NotFoundError', 'NotReadableError', 'OverconstrainedError', 'AbortError', 'TimeoutError', 'NetworkError', 'SecurityError', 'TypeError', 'TRTCError', 'RtcError']
  // CDNStreaming can wrap its numeric errCode in Error.message. Extract only
  // that bounded number; never persist or display the containing message.
  const embeddedCode = String(error?.message || '').match(/\berr(?:or)?Code\s*:\s*(-?\d{1,10}|0x[\da-f]{1,8})\b/i)?.[1]
  const rawCode = error?.code ?? error?.errCode ?? embeddedCode
  const code = typeof rawCode === 'number' || (typeof rawCode === 'string' && /^(?:-?\d{1,10}|0x[\da-f]{1,8})$/i.test(rawCode)) ? Number(rawCode) : NaN
  const serverCode = embeddedCode === undefined ? NaN : Number(embeddedCode)
  return {
    time: new Date().toISOString(),
    stage: stages.includes(stage) ? stage : 'unknown',
    errorCode: Number.isSafeInteger(code) ? code : null,
    serverErrorCode: Number.isSafeInteger(serverCode) ? serverCode : null,
    errorName: names.includes(error?.name) ? error.name : 'unknown',
  }
}
