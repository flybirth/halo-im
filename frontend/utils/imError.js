const NETWORK_ERROR_PATTERN = /timeout|timed out|network|socket|connection|offline|econn|reset|refused|websocket|i\/o|closed/i
const SYNC_ERROR_PATTERN = /sync|sequence|seq|minseq|not have msgs|not found message|session not ready|session_not_ready/i

function errorCode(error) {
  const value = error?.errCode ?? error?.code ?? error?.statusCode ?? ''
  return value === '' || value === null || value === undefined ? '' : String(value)
}

function rawErrorMessage(error) {
  return String(error?.errMsg || error?.message || '').trim()
}

export function describeIMError(error, fallback = 'IM 服务暂时不可用') {
  const code = errorCode(error)
  const raw = rawErrorMessage(error)
  const detail = [code ? `错误码 ${code}` : '', raw].filter(Boolean).join('：')
  const source = `${code} ${raw}`
  const permission = code === '1002' || /NoPermissionError|permission denied|not.?in.?group|not.?group.?member/i.test(source)
  const category = permission ? 'permission' : NETWORK_ERROR_PATTERN.test(source)
    ? 'network'
    : SYNC_ERROR_PATTERN.test(source)
      ? 'sync'
      : 'sdk'
  // Raw SDK codes remain diagnostic-only, not customer-facing copy.
  const userMessage = category === 'permission'
    ? '暂时无法完成此操作，请检查聊天权限'
    : category === 'network'
      ? '网络连接异常，请稍后重试'
      : category === 'sync'
        ? '消息正在同步，请稍后重试'
        : fallback
  return {
    category,
    code,
    raw,
    detail,
    userMessage,
  }
}

export function logIMError(scope, error, context = {}) {
  const diagnostic = describeIMError(error)
  console.error(`[IM][${scope}]`, {
    ...context,
    category: diagnostic.category,
    code: diagnostic.code,
    message: diagnostic.raw,
    error,
  })
  return diagnostic
}
