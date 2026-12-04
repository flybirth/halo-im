export const CALL_PENDING_TIMEOUT_MS = 60000

const STOPPED = new Set(['accepted', 'in_call', 'connected', 'idle', 'ended', 'cancel', 'cancelled', 'canceled', 'rejected', 'expired', 'timeout', 'no_reply', 'busy'])

function read(object, key) {
  try { return object?.[key] } catch { return undefined }
}

function milliseconds(value) {
  if (typeof value === 'string' && /^\d{1,16}$/.test(value)) value = Number(value)
  return typeof value === 'number' && Number.isSafeInteger(value) && value >= 0 ? value : null
}

function defaultNow() {
  return typeof performance !== 'undefined' && typeof performance.now === 'function' ? performance.now() : Date.now()
}

/**
 * Owns one invitation deadline, not the accepted call's media-connection timer.
 *
 * start(key, timing) explicitly selects a call; use an owner/session/room key
 * after checking the caller's async ownership. Repeating start for the same key
 * is idempotent. Poll responses must use update, which rejects foreign keys.
 * timing is an existing API payload with expiresAt/serverNow in milliseconds.
 * Server timestamps are compared only with each other, never the client's wall
 * clock. Later polls may shorten the deadline but can never extend it.
 *
 * remainingMs/start/update return null when no pending deadline applies, 0 when
 * expired, or a positive millisecond delay suitable for an invitation timer.
 * Accepted/terminal state is latched until explicit clear/new-key start, so an
 * out-of-order ringing response cannot revive it. Legacy responses without a
 * valid timestamp pair use the original first-observed 60-second deadline.
 */
export function createCallPendingDeadline({ now = defaultNow, timeoutMs = CALL_PENDING_TIMEOUT_MS } = {}) {
  if (typeof now !== 'function') throw new TypeError('通话计时器配置无效')
  if (!Number.isFinite(timeoutMs) || timeoutMs <= 0 || timeoutMs > 2147483647) throw new TypeError('通话等待时间配置无效')
  let current = null, lastNow = null

  function clock() {
    let value
    try { value = now() } catch { value = lastNow ?? 0 }
    if (!Number.isFinite(value)) value = lastNow ?? 0
    // performance.now is monotonic. Keep the same property for injected clocks
    // and native fallback clocks that move backward; never replenish a timer.
    lastNow = lastNow === null ? value : Math.max(lastNow, value)
    return lastNow
  }

  function remainingMs(key) {
    if (!current || current.key !== key || current.stopped) return null
    return Math.max(0, Math.ceil(current.deadline - clock()))
  }

  function update(key, timing = {}) {
    if (!current || current.key !== key || current.stopped) return null
    const observedAt = clock()
    const expiresAt = milliseconds(read(timing, 'expiresAt'))
    const serverNow = milliseconds(read(timing, 'serverNow'))
    const status = read(timing, 'status')
    if (STOPPED.has(status) || read(timing, 'accepted') === true || (milliseconds(read(timing, 'acceptedAt')) ?? 0) > 0
      || (expiresAt === 0 && serverNow !== null)) {
      current.stopped = true
      current.deadline = null
      return null
    }
    if (expiresAt !== null && expiresAt > 0 && serverNow !== null) {
      // The server's own time pair is authoritative. A stale/out-of-order pair
      // or repeated same response must not restart a full invitation period.
      const remaining = Math.max(0, expiresAt - serverNow)
      current.deadline = Math.min(current.deadline, observedAt + remaining)
    }
    return remainingMs(key)
  }

  function start(key, timing = {}) {
    if (typeof key !== 'string' || !key.trim()) throw new TypeError('通话标识无效')
    if (!current || current.key !== key) current = { key, deadline: clock() + timeoutMs, stopped: false }
    return update(key, timing)
  }

  function clear(key) {
    if (!current || (key !== undefined && current.key !== key)) return false
    current = null
    return true
  }

  return { start, update, remainingMs, clear }
}
