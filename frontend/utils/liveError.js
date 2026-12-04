function rawMessage(error) {
  if (typeof error === 'string') return error.trim()
  return String(error?.message || error?.errMsg || error?.name || '').trim()
}

/** Convert vendor/browser errors into short, actionable LINKX copy. */
export function humanizeLiveError(error, fallback = '操作失败，请稍后重试') {
  const message = rawMessage(error)
  const value = message.toLowerCase()
  if (!message) return fallback

  if (/repeated\s+join|invalid_operation\s*0x1001|already\s*(in|joined|enter)|重复.*(加入|进入)|已在.*(房间|连麦)/i.test(message)) {
    return '你已经在连麦中，请不要重复加入'
  }
  if (/auth_failed|errcode\s*:\s*103|鉴权失败/i.test(message)) {
    return '直播连接鉴权失败，请点击重新连接'
  }
  if (/notallowederror|permission\s*(denied|not granted)|getusermedia|麦克风权限|摄像头权限/i.test(message)) {
    return '请允许浏览器使用麦克风和摄像头后重试'
  }
  if (/screen.?share|getdisplaymedia|display.?surface|投屏/i.test(message)) {
    return '投屏失败，请允许浏览器共享屏幕后重试'
  }
  if (/network|timeout|connection\s*(failed|closed)|webrtc/i.test(value)) {
    return '网络连接不稳定，请稍后重试'
  }

  // Do not expose SDK documentation URLs, error codes, or long English traces.
  if (/https?:\/\/|<[^>]+>|\b(?:trtc|sdk|webrtc)\b|[A-Z_]{4,}\s*0x[0-9a-f]+/i.test(message) || message.length > 80) {
    return fallback
  }
  // Browser exceptions are never suitable user-facing copy, even if short.
  return /[\u3400-\u9fff]/.test(message) ? message : fallback
}
