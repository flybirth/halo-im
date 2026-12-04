// Compatibility boundary for the installed H5 SDK, not a replacement SDK.
// Native callers retain clearConversationAndDeleteAllMsg. Both REST paths
// below already exist in OpenIM; no conversation/user/global delete is used.
const SUPPORTED_VERSION = '3.8.3'
const CLEAR_PATH = '/msg/clear_conversation_msg'
const READ_PATH = '/conversation/get_conversations'
const safeSeq = value => Number.isSafeInteger(Number(value)) && Number(value) >= 0 ? Number(value) : null
const message = value => {
  if (value && typeof value === 'object') return value
  try { return typeof value === 'string' && value ? JSON.parse(value) : null } catch { return null }
}
function failure(text, fields = {}) { return Object.assign(new Error(text), { userMessage: text, ...fields }) }
const snapshotReaders = new Set()
export function registerHistoryClearSnapshot(reader) {
  snapshotReaders.add(reader)
  return () => snapshotReaders.delete(reader)
}
export function collectHistoryClearSnapshot(context) {
  const ids = new Set()
  for (const reader of snapshotReaders) for (const id of reader(context) || []) {
    if (typeof id === 'string' && id.length > 0 && id.length <= 200) ids.add(id)
  }
  return [...ids]
}

export function historyMessageSurvivesClear(value, minSeq, clearedIDs = []) {
  const boundary = safeSeq(minSeq), seq = safeSeq(value?.seq)
  if (boundary && (!seq || seq < boundary) && clearedIDs.includes(String(value?.clientMsgID || ''))) return false
  // Locally pending/failed messages have no server sequence. Do not destroy
  // an in-flight send as a side effect of clearing acknowledged history.
  return !boundary || !seq || seq >= boundary
}

export function conversationAfterHistoryClear(value, minSeq, existing = null, clearedIDs = []) {
  if (!value || !safeSeq(minSeq) || !Object.hasOwn(value, 'latestMsg')) return value
  const latest = message(value.latestMsg)
  if (latest && historyMessageSurvivesClear(latest, minSeq, clearedIDs)) return value
  const newer = message(existing?.latestMsg)
  if (newer && historyMessageSurvivesClear(newer, minSeq, clearedIDs)) return { ...value, latestMsg: existing.latestMsg, latestMsgSendTime: existing.latestMsgSendTime, unreadCount: existing.unreadCount, groupAtType: existing.groupAtType }
  if (!latest) return value
  return { ...value, latestMsg: '', latestMsgSendTime: 0, unreadCount: 0, groupAtType: 0 }
}

// Only the two audited OpenIM endpoints are allowed. A successful HTTP
// response without an explicit successful OpenIM envelope is not an ACK.
export function createHistoryClearPost({ request, identity }) {
  return (path, data, captured, operation) => new Promise((resolve, reject) => {
    const owns = () => {
      const now = identity()
      return now.ready === true && now.owner === captured.owner && now.sdkOwner === captured.owner
        && now.session === captured.session && now.origin === captured.origin && now.token === captured.token
    }
    const stale = () => failure('登录或线路已改变，请重新进入聊天', { stale: true })
    if (![CLEAR_PATH, READ_PATH].includes(path) || !captured.token || !owns()) return reject(stale())
    request({ url: `${captured.origin}${path}`, method: 'POST', data,
      header: { 'Content-Type': 'application/json', token: captured.token, operationID: operation }, timeout: 15000,
      success(response) {
        if (!owns()) return reject(stale())
        const payload = response.data
        if (response.statusCode >= 200 && response.statusCode < 300 && (payload?.errCode === 0 || payload?.errCode === '0')) return resolve(payload.data || {})
        const explicitRejection = [401, 403].includes(response.statusCode) || (response.statusCode >= 200 && response.statusCode < 300 && Number.isInteger(Number(payload?.errCode)) && Number(payload.errCode) !== 0)
        reject(failure('清理请求未成功，请稍后重试', explicitRejection ? { requestRejected: true } : { outcomeUnknown: true }))
      },
      fail() { reject(owns() ? failure('清理请求结果未确认，请稍后重试', { outcomeUnknown: true }) : stale()) },
    })
  })
}

export function createConversationHistoryClear({ sdk, sdkVersion, identity, post, operationID, confirmedMessageIDs = () => [] }) {
  const pending = new Map(), boundaries = new Map(), cleared = new Map()
  const scope = () => {
    const value = identity()
    if (!value?.owner || value.owner !== value.sdkOwner || !value.session || !value.origin || value.ready !== true) throw failure('消息连接尚未就绪，请稍后重试')
    return { ...value, key: JSON.stringify([value.owner, value.session, value.origin]) }
  }
  const current = captured => {
    let value
    try { value = scope() } catch { throw failure('登录或线路已改变，请重新进入聊天', { stale: true }) }
    if (value.key !== captured.key) throw failure('登录或线路已改变，请重新进入聊天', { stale: true })
  }
  const capabilities = () => {
    const cache = sdk?.messageTrigger?.cache, trigger = sdk?.messageTrigger
    if (sdkVersion !== SUPPORTED_VERSION || typeof post !== 'function' || typeof operationID !== 'function'
      || !['getCachedConversation', 'getCachedMaxReadSeq', 'updateCachedMaxReadSeq', 'clearCachedConversationMessages', 'decreaseTotalUnreadCount'].every(name => typeof cache?.[name] === 'function')
      || typeof trigger?.getOneConversationAndTryChange !== 'function') throw failure('当前消息组件暂不支持安全清空记录，请更新后重试')
    return { cache, trigger }
  }
  function boundary(conversationID) {
    try { return boundaries.get(`${scope().key}:${conversationID}`) || 0 } catch { return 0 }
  }
  function clearedMessageIDs(conversationID) {
    try { return [...(cleared.get(`${scope().key}:${conversationID}`) || [])] } catch { return [] }
  }
  async function clear(conversationID) {
    if (typeof conversationID !== 'string' || !conversationID.trim() || conversationID !== conversationID.trim() || conversationID.length > 512) throw failure('会话信息不完整，请重新进入聊天')
    const captured = scope(), key = `${captured.key}:${conversationID}`, { cache, trigger } = capabilities()
    const previous = pending.get(key)
    if (previous?.running) throw failure('正在清空聊天记录，请稍候')
    const snapshot = cache.getCachedConversation(conversationID)
    if (!snapshot || snapshot.conversationID !== conversationID) throw failure('会话信息尚未同步，请重新进入聊天')
    const latestAtStart = message(snapshot.latestMsg)
    // Send ACKs in this H5 SDK can have seq=0 even though status=2. Snapshot
    // acknowledged IDs BEFORE issuing the clear, never after its response.
    // Later ACKs and pending sends must not be swept into this operation.
    const snapshotIDs = previous ? previous.ids : [...new Set([
      ...confirmedMessageIDs({ owner: captured.owner, session: captured.session, conversationID }),
      ...(latestAtStart?.clientMsgID && Number(latestAtStart.status) === 2 ? [latestAtStart.clientMsgID] : []),
    ].filter(id => typeof id === 'string' && id.length > 0 && id.length <= 200))]
    const job = previous || { acknowledged: false, ids: snapshotIDs, minimum: Math.max(1, (safeSeq(cache.getCachedMaxReadSeq(conversationID)?.maxSeq) || 0) + 1), operation: operationID() }
    job.running = true; pending.set(key, job)
    try {
      current(captured)
      if (!job.acknowledged) {
        try { await post(CLEAR_PATH, { userID: captured.owner, conversationIDs: [conversationID] }, captured, job.operation) }
        catch (error) { if (error?.outcomeUnknown) { job.acknowledged = true; job.uncertain = true }; throw error }
        job.acknowledged = true
      }
      current(captured)
      // Read the server cutoff after ACK. A new message can arrive while the
      // clear request is pending; never infer the cutoff from wall-clock time.
      const data = await post(READ_PATH, { ownerUserID: captured.owner, conversationIDs: [conversationID] }, captured, operationID())
      current(captured)
      const rows = data?.conversations
      if (!Array.isArray(rows) || rows.length !== 1 || rows[0]?.conversationID !== conversationID || rows[0]?.ownerUserID !== captured.owner) throw failure('清理结果暂时无法确认，请重试')
      const minSeq = safeSeq(rows[0].minSeq)
      if (!minSeq || minSeq < job.minimum) throw failure('清理结果暂时无法确认，请重试')
      const existing = cache.getCachedConversation(conversationID)
      if (!existing) throw failure('会话状态已改变，请重新进入聊天')
      const latest = message(existing.latestMsg), seqs = cache.getCachedMaxReadSeq(conversationID)
      const maximum = Math.max(safeSeq(seqs?.maxSeq) || 0, minSeq - 1)
      const read = Math.max(safeSeq(seqs?.hasReadSeq) || 0, minSeq - 1)
      const newUnread = Math.min(Math.max(0, Number(existing.unreadCount) || 0), Math.max(0, maximum - read))
      const patch = { unreadCount: newUnread }
      const clearedIDs = [...new Set([...(cleared.get(key) || []), ...job.ids])]
      if (!latest || !historyMessageSurvivesClear(latest, minSeq, clearedIDs)) Object.assign(patch, { latestMsg: '', latestMsgSendTime: 0, groupAtType: 0 })
      const decrease = Math.max(0, (Number(existing.unreadCount) || 0) - newUnread)
      boundaries.set(key, Math.max(boundaries.get(key) || 0, minSeq))
      cleared.set(key, clearedIDs)
      // These are declared APIs of this exact installed SDK version. Only the
      // selected message cache is evicted, never the conversation itself.
      cache.clearCachedConversationMessages(conversationID)
      if (seqs) cache.updateCachedMaxReadSeq(conversationID, { maxSeq: maximum, hasReadSeq: read })
      cache.decreaseTotalUnreadCount(decrease, job.operation)
      current(captured)
      // The declared SDK method is synchronous for an existing cached row.
      // Refuse its asynchronous fetch branch after a reset/listener side effect.
      if (cache.getCachedConversation(conversationID) !== existing) throw failure('会话状态已改变，请重新进入聊天')
      await trigger.getOneConversationAndTryChange(conversationID, job.operation, patch)
      current(captured)
      pending.delete(key)
      return { errCode: 0, data: { conversationID, minSeq, patch, clearedMessageIDs: clearedIDs } }
    } catch (error) {
      if (!job.acknowledged || error?.stale) pending.delete(key)
      if (error?.stale) throw error
      // A retry after a successful destructive ACK repeats ONLY the read.
      // It must not clear messages that arrived after the first operation.
      if (job.acknowledged) throw failure(job.uncertain ? '清理结果未确认，请重试核对' : '聊天记录已清理，状态刷新未完成，请重试', { serverCleared: !job.uncertain, outcomeUnknown: Boolean(job.uncertain) })
      throw failure('清空未完成，请稍后重试')
    } finally { job.running = false }
  }
  return { clear, boundary, clearedMessageIDs }
}
