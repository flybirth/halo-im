// Desktop presentation state only. It never subscribes, polls or owns media.
export function createDiscussionTracker() {
  let started = false
  const seen = new Set(), unread = new Set()
  return {
    update(messages, { visible = true, following = true } = {}) {
      const rows = (messages || []).slice(-500), retained = new Set(rows.map(item => String(item?.id ?? '')))
      for (const id of seen) if (!retained.has(id)) seen.delete(id)
      for (const id of unread) if (!retained.has(id)) unread.delete(id)
      for (const item of rows) {
        const id = String(item?.id ?? '')
        if (!id || seen.has(id)) continue
        seen.add(id)
        if (started && !item.self && (!visible || !following)) unread.add(id)
      }
      started = true
      if (visible && following) unread.clear()
      return unread.size
    },
    read() { unread.clear(); return 0 },
    reset() { started = false; seen.clear(); unread.clear() },
  }
}

export function discussionAcknowledgement(response, owner, content) {
  const fail = () => { throw new Error('发送结果未确认，请先查看讨论，避免重复发送') }
  if (!response || typeof response !== 'object' || (response.code != null && ![0, 200].includes(Number(response.code)))) return fail()
  const data = response.data ?? response
  const message = data?.message ?? data?.discussion ?? data?.item ?? data
  if (!message || !Number.isSafeInteger(Number(message.id)) || Number(message.id) <= 0
    || String(message.user_id || '') !== String(owner) || String(message.content ?? '').trim() !== content) return fail()
  return message
}

export function createDesktopDiscussionSender({ request, current, owner, append }) {
  let busy = false
  return async content => {
    const text = String(content || '').trim()
    if (!text || [...text].length > 500) throw new Error('请输入 1 至 500 个字')
    if (busy) throw new Error('消息正在发送，请稍候')
    if (!current()) throw new Error('账号或会话已改变，发送已停止')
    busy = true
    try {
      // Existing endpoints have no client idempotency key: do not automatically
      // replay on 401, timeout, or an ambiguous acknowledgement.
      const response = await request(text)
      if (!current()) throw new Error('账号或会话已改变，发送已停止')
      const message = discussionAcknowledgement(response, owner, text)
      append(message)
      return message
    } finally { busy = false }
  }
}
