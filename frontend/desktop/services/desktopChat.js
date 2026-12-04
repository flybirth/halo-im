import { normalizeIMObject, normalizeIMObjectList, parseIMContainer, unwrapIMData } from '../../utils/imResponse.js'
import { describeIMError } from '../../utils/imError.js'
import { historyMessageSurvivesClear } from '../../utils/conversationHistoryClear.js'

const HISTORY_SIZE = 40
const MAX_MESSAGES = 600
const SDK_CONNECTING_MESSAGE = '消息服务正在连接，请稍后重试'

export function messageID(message) {
  return String(message?.clientMsgID || message?.serverMsgID || '')
}

export function messageBelongsTo(message, conversation, userID) {
  if (!message || !conversation || !userID) return false
  if (message.conversationID) return String(message.conversationID) === String(conversation.conversationID)
  const type = Number(conversation.conversationType)
  if (Number(message.sessionType) !== type) return false
  if (type === 3) return Boolean(conversation.groupID) && String(message.groupID) === String(conversation.groupID)
  if (type !== 1 || !conversation.userID) return false
  const sender = String(message.sendID || '')
  const receiver = String(message.recvID || '')
  const peer = String(conversation.userID)
  return (sender === userID && receiver === peer) || (sender === peer && receiver === userID)
}

export function safeMediaURL(value) {
  const url = String(value || '').trim()
  if (!url) return ''
  try {
    const parsed = new URL(url)
    return ['https:', 'http:', 'blob:'].includes(parsed.protocol) && !parsed.username && !parsed.password ? url : ''
  } catch { return '' }
}

export function shouldSendOnEnter(event, composing = false) {
  return event?.key === 'Enter' && !event.shiftKey && !event.isComposing && !composing && event.keyCode !== 229
}

export function normalizeDesktopMessage(value) {
  const message = normalizeIMObject(value)
  if (!message) return null
  const normalized = { ...message }
  if (message.contentType !== undefined) normalized.contentType = Number(message.contentType)
  for (const field of ['textElem', 'pictureElem', 'soundElem', 'videoElem', 'fileElem', 'atTextElem', 'quoteElem', 'faceElem', 'customElem', 'notificationElem', 'attachedInfoElem']) {
    if (message[field]) normalized[field] = parseIMContainer(message[field])
  }
  return normalized
}

function mergeMessages(base, updates) {
  const map = new Map()
  for (const message of [...base, ...updates]) {
    const id = messageID(message)
    if (!id) continue
    map.set(id, { ...(map.get(id) || {}), ...message })
  }
  return [...map.values()].sort((a, b) => Number(a.sendTime || a.createTime || 0) - Number(b.sendTime || b.createTime || 0))
    .slice(-MAX_MESSAGES)
}

function resultData(result) {
  const envelope = parseIMContainer(result)
  if (Number(envelope?.errCode || 0) !== 0) throw envelope
  return unwrapIMData(envelope)
}

function mergeMessageEvidence(previous, update) {
  const merged = { ...previous, ...update }
  // Receipt/revocation evidence is monotonic. A delayed create/send/history
  // response may not turn a read or revoked message back into ordinary text.
  if (Number(previous?.contentType) === 111) merged.contentType = 111
  if (previous?.isRead) merged.isRead = true
  return merged
}

function applyMessageUpdates(entry, updates, { event = false } = {}) {
  const existing = new Map(entry.messages.map((message) => [messageID(message), message]))
  const changed = updates.filter(message => !entry.deleted.has(messageID(message)) && historyMessageSurvivesClear({ ...existing.get(messageID(message)), ...message }, entry.minSeq, entry.clearedIDs)).map((message) => {
    const id = messageID(message)
    if (event && id) {
      const versions = entry.fieldVersions.get(id) || new Map()
      const revision = ++entry.revision
      for (const field of Object.keys(message)) versions.set(field, revision)
      entry.fieldVersions.set(id, versions)
    }
    return mergeMessageEvidence(existing.get(id), message)
  })
  entry.messages = mergeMessages(entry.messages, changed)
  const retained = new Set(entry.messages.map(messageID))
  for (const id of entry.fieldVersions.keys()) if (!retained.has(id)) entry.fieldVersions.delete(id)
}

// A conversation preview is server evidence only with an acknowledged status,
// a positive sequence and explicit participant identities. In particular, a
// locally optimistic outgoing preview must never become a delivered message.
function confirmedConversationMessage(conversation, owner) {
  const message = normalizeDesktopMessage(conversation?.latestMsg)
  if (typeof message?.clientMsgID !== 'string' || !message.clientMsgID.trim()
    || typeof message.sendID !== 'string' || !message.sendID.trim()
    || Number(message.status) !== 2 || !Number.isSafeInteger(Number(message.seq)) || Number(message.seq) <= 0
    || !Number.isSafeInteger(Number(message.contentType)) || Number(message.contentType) <= 0 || Number(message.contentType) === 1403
    || !Number.isFinite(Number(message.sendTime || message.createTime)) || Number(message.sendTime || message.createTime) <= 0) return null
  if (message.conversationID && String(message.conversationID) !== String(conversation.conversationID)) return null
  // An asserted conversationID alone is not proof of sender/recipient scope.
  if (!messageBelongsTo({ ...message, conversationID: '' }, conversation, owner)) return null
  return message
}

// Each browser workspace owns its history. No asynchronous response is written
// into the mobile page's global message store. Account changes invalidate even
// operations whose underlying SDK promise cannot be cancelled.
export function createDesktopChatSession(adapter) {
  let account = String(adapter.getUserID() || '')
  let authSession=String(adapter.getSessionID?.()||'')
  let epoch = 0
  let destroyed = false
  let currentID = ''
  let selection = 0
  let active = true
  let activation = 0
  const entries = new Map()

  function entryFor(conversation) {
    const id = String(conversation?.conversationID || '')
    if (!id) return null
    if (!entries.has(id)) entries.set(id, {
      conversation: { ...conversation }, messages: [], status: 'idle', error: '',
      hasMore: false, loadingEarlier: false, sending: false, draft: String(adapter.readDraft?.(account, id) ?? conversation.draftText ?? ''),
      deleted: new Set(), clearedIDs: adapter.getHistoryClearedIDs?.(id) || [], closed: false, minSeq: Number(adapter.getHistoryClearBoundary?.(id) || 0),
      quote: null, lastMinSeq: 0, request: 0, originals: new Map(), revision: 0, fieldVersions: new Map(),
    })
    const entry = entries.get(id)
    entry.conversation = { ...entry.conversation, ...conversation }
    return entry
  }

  function publish() {
    if (!destroyed) adapter.onChange?.(snapshot())
  }

  function syncAccount() {
    const next = String(adapter.getUserID() || '')
    const nextSession=String(adapter.getSessionID?.()||'')
    if (next === account && nextSession===authSession) return
    account = next
    authSession=nextSession
    epoch += 1
    selection += 1
    currentID = ''
    entries.clear()
    publish()
  }

  function snapshot() {
    const entry = entries.get(currentID)
    return {
      account, conversation: entry?.conversation || null, messages: entry?.messages.slice() || [],
      status: entry?.status || 'idle', error: entry?.error || '', hasMore: Boolean(entry?.hasMore),
      loadingEarlier: Boolean(entry?.loadingEarlier), sending: Boolean(entry?.sending),
      draft: entry?.draft || '', quote: entry?.quote || null,
      drafts: Object.fromEntries([...entries].filter(([, item]) => item.draft).map(([id, item]) => [id, item.draft])),
    }
  }

  function valid(capturedEpoch, capturedAccount) {
    return !destroyed && epoch === capturedEpoch && account === capturedAccount
      && String(adapter.getUserID() || '') === capturedAccount && Boolean(capturedAccount) && String(adapter.getSessionID?.()||'')===authSession
  }

  function isSDKReady(userID = account) {
    return Boolean(userID) && String(adapter.getSDKUserID?.() || '') === userID
      && adapter.isSessionReady?.() === true
  }

  function setActive(next) {
    const value = Boolean(next)
    if (active !== value) activation += 1
    active = value
  }

  function assertSDKReady() {
    if (isSDKReady()) return
    const error = new Error(SDK_CONNECTING_MESSAGE)
    error.desktopConnectionPending = true
    throw error
  }

  function reconcilePreview(entry, conversation) {
    if (!account || !isSDKReady() || entry.closed) return false
    const message = confirmedConversationMessage(conversation, account)
    if (!message || !historyMessageSurvivesClear(message, entry.minSeq, entry.clearedIDs) || entry.deleted.has(messageID(message))
      || !messageBelongsTo({ ...message, conversationID: '' }, entry.conversation, account)) return false
    const previous = entry.messages.find(item => messageID(item) === messageID(message))
    // Do not let a stale list snapshot overwrite an already displayed message.
    // A newly confirmed send or a server revocation may strengthen evidence.
    if (previous && (Number(previous.contentType) === 111 || previous.isRevoked
      || (Number(previous.status) === 2 && Number(message.contentType) !== 111))) return false
    const confirmed = { ...message, status: 2, failureReason: '', deliveryUnknown: false }
    applyMessageUpdates(entry, [confirmed], { event: true })
    entry.originals.delete(messageID(confirmed))
    adapter.onReconciled?.(entry.messages.find(item => messageID(item) === messageID(confirmed)) || confirmed)
    return true
  }

  function reconcileConversation(conversation) {
    if (destroyed) return false
    syncAccount()
    const entry = entries.get(String(conversation?.conversationID || ''))
    // A list update must not reopen a removed or never-selected conversation.
    if (!entry || !reconcilePreview(entry, conversation)) return false
    publish()
    return true
  }

  async function select(conversation) {
    if (destroyed) return
    syncAccount()
    selection += 1
    const entry = entryFor(conversation)
    currentID = entry ? String(conversation.conversationID) : ''
    if (entry) reconcilePreview(entry, conversation)
    publish()
    if (entry && account && ['idle', 'error'].includes(entry.status)) await load(false)
  }

  async function load(earlier = false) {
    syncAccount()
    const entry = entries.get(currentID)
    if (!entry || !account || destroyed || !active || entry.status === 'loading' || entry.loadingEarlier) return false
    if (!isSDKReady()) { entry.status = 'error'; entry.error = SDK_CONNECTING_MESSAGE; publish(); return false }
    if (earlier && !entry.hasMore) return false
    const capturedEpoch = epoch
    const capturedAccount = account
    const request = ++entry.request
    const requestedAtRevision = entry.revision
    if (earlier) entry.loadingEarlier = true
    else entry.status = 'loading'
    entry.error = ''
    publish()
    try {
      const response = await adapter.getHistory({
        conversationID: entry.conversation.conversationID,
        startClientMsgID: earlier ? String(entry.messages[0]?.clientMsgID || '') : '',
        count: HISTORY_SIZE, lastMinSeq: earlier ? entry.lastMinSeq : 0,
      })
      if (!valid(capturedEpoch, capturedAccount) || request !== entry.request) return false
      assertSDKReady()
      const data = resultData(response)
      const list = parseIMContainer(data?.messageList)
      if (!data || !Array.isArray(list)) throw new Error('历史消息数据暂时不可用')
      const messages = normalizeIMObjectList(list).map(normalizeDesktopMessage).filter(message => message && historyMessageSurvivesClear(message, entry.minSeq, entry.clearedIDs) && !entry.deleted.has(messageID(message)))
      const existing = new Map(entry.messages.map((message) => [messageID(message), message]))
      const reconciled = messages.map((message) => {
        const id = messageID(message)
        const previous = existing.get(id)
        const merged = mergeMessageEvidence(previous, message)
        // Only changes that arrived after this read started override its
        // server snapshot. In particular, stale local attachment metadata is
        // not allowed to mask a confirmed server download URL.
        for (const [field, revision] of entry.fieldVersions.get(id) || []) {
          if (revision > requestedAtRevision && previous && field in previous) merged[field] = previous[field]
        }
        if (Number(message.contentType) === 111 || Number(previous?.contentType) === 111) merged.contentType = 111
        if (Number(message.status) === 2 || Number(previous?.status) === 2) {
          merged.status = 2; merged.failureReason = ''; merged.deliveryUnknown = false
        }
        return merged
      })
      const confirmed = new Set(reconciled.filter((message) => Number(message.status) === 2).map(messageID))
      confirmed.forEach((id) => entry.originals.delete(id))
      entry.messages = mergeMessages(entry.messages, reconciled)
      for (const message of reconciled) adapter.onReconciled?.(entry.messages.find(item => messageID(item) === messageID(message)) || message)
      entry.lastMinSeq = Number(data.lastMinSeq || 0)
      entry.hasMore = !data.isEnd && messages.length >= HISTORY_SIZE && entry.messages.length < MAX_MESSAGES
      entry.status = 'ready'
      return true
    } catch (error) {
      if (!valid(capturedEpoch, capturedAccount) || request !== entry.request) return false
      entry.status = 'error'
      entry.error = error?.desktopConnectionPending ? SDK_CONNECTING_MESSAGE : describeIMError(error, '消息暂时无法加载，请重试').userMessage
      return false
    } finally {
      if (valid(capturedEpoch, capturedAccount) && request === entry.request) {
        entry.loadingEarlier = false
        publish()
      }
    }
  }

  function setDraft(text) {
    syncAccount()
    const entry = entries.get(currentID)
    if (!entry) return
    entry.draft = String(text || '').slice(0, 10000)
    adapter.onDraftChanged?.(account, currentID, entry.draft)
    publish()
  }

  function setQuote(message) {
    syncAccount()
    const entry = entries.get(currentID)
    if (entry) { entry.quote = message || null; publish() }
  }

  async function sendPrepared(create, { text = null, retry = null } = {}) {
    syncAccount()
    const entry = entries.get(currentID)
    if (!entry || !account || destroyed || !active || entry.sending) return false
    const conversation = { ...entry.conversation }
    const capturedEpoch = epoch
    const capturedAccount = account
    const capturedSelection = selection
    const capturedActivation = activation
    const originalQuote = entry.quote
    const selected = () => !entry.closed && valid(capturedEpoch, capturedAccount) && active && activation === capturedActivation
      && selection === capturedSelection && currentID === conversation.conversationID
    if (![1, 3].includes(Number(conversation.conversationType))) return false
    if ((Number(conversation.conversationType) === 1 && !conversation.userID)
      || (Number(conversation.conversationType) === 3 && !conversation.groupID)) {
      entry.error = '会话信息不完整，请重新打开聊天'
      publish()
      return false
    }
    entry.sending = true
    entry.error = ''
    publish()
    let message = null
    let sdkInvoked = false
    try {
      assertSDKReady()
      const gate = await adapter.checkSendAccess(conversation)
      if (!selected()) return false
      assertSDKReady()
      if (gate) { entry.error = gate; return false }
      message = normalizeDesktopMessage(resultData(retry ? (adapter.prepareRetry ? await adapter.prepareRetry(retry) : retry) : await create()))
      if (!selected()) return false
      assertSDKReady()
      if (!messageID(message)) throw new Error('消息创建失败')
      if (retry && messageID(message) !== messageID(retry)) throw new Error('原消息标识已改变，请重新核对发送结果')
      if (message.sendID && String(message.sendID) !== capturedAccount) {
        const mismatch = new Error(SDK_CONNECTING_MESSAGE)
        mismatch.desktopConnectionPending = true
        throw mismatch
      }
      // The group can be left/kicked while creating or preparing an attachment.
      const finalGate = await adapter.checkSendAccess(conversation)
      if (!selected()) return false
      assertSDKReady()
      if (finalGate) { entry.error = finalGate; return false }
      entry.originals.set(messageID(message), message)
      applyMessageUpdates(entry, [{ ...message, sendID: capturedAccount, sessionType: Number(conversation.conversationType), status: 1, failureReason: '', deliveryUnknown: false }])
      if (text !== null && entry.draft === text) { entry.draft = ''; adapter.onDraftChanged?.(account, conversation.conversationID, '') }
      if (text !== null && entry.quote === originalQuote) entry.quote = null
      publish()
      sdkInvoked = true
      const response = await adapter.send({
        recvID: Number(conversation.conversationType) === 1 ? conversation.userID : '',
        groupID: Number(conversation.conversationType) === 3 ? conversation.groupID : '',
        message,
        offlinePushInfo: {
          title: '新消息', desc: '', iOSPushSound: 'linkx-message.wav',
          ex: JSON.stringify({ conversationID: conversation.conversationID, conversationType: conversation.conversationType, userID: conversation.userID || '', groupID: conversation.groupID || '' }),
        },
      })
      if (!valid(capturedEpoch, capturedAccount)) return false
      if (entry.closed || entry.deleted.has(messageID(message))) return false
      const sent = normalizeDesktopMessage(resultData(response))
      // An empty acknowledgement is not proof of delivery. Keep the same ID
      // available for an explicit retry rather than inventing a success.
      if (!messageID(sent)) throw new Error('发送失败')
      if (messageID(sent) !== messageID(message) || (sent.sendID && String(sent.sendID) !== capturedAccount)) throw new Error('发送失败')
      applyMessageUpdates(entry, [{ ...message, ...sent, clientMsgID: message.clientMsgID, status: 2, uploadProgress: 100, deliveryUnknown: false, failureReason: '' }], { event: true })
      entry.originals.delete(messageID(message))
      const reconciled = entry.messages.find((item) => messageID(item) === messageID(message))
      if (reconciled) adapter.onSent?.(conversation, reconciled)
      return true
    } catch (error) {
      if (!valid(capturedEpoch, capturedAccount)) return false
      if (entry.closed || entry.deleted.has(messageID(message))) return false
      if (sdkInvoked && entry.messages.some((item) => messageID(item) === messageID(message) && Number(item.status) === 2)) return true
      const diagnostic = describeIMError(error, sdkInvoked ? '发送失败' : '发送失败，请重试')
      let reason = error?.desktopConnectionPending ? SDK_CONNECTING_MESSAGE : (!sdkInvoked && adapter.prepareErrorMessage?.(error)) || diagnostic.userMessage
      if (Number(conversation.conversationType) === 3 && diagnostic.category === 'permission' && isSDKReady(capturedAccount)) {
        reason = await adapter.onPermissionError?.(conversation) || '暂时无法发送，请检查群聊权限'
        if (!valid(capturedEpoch, capturedAccount)) return false
      }
      if (sdkInvoked && messageID(message)) {
        applyMessageUpdates(entry, [{ ...message, status: 3, failureReason: diagnostic.category === 'permission' ? reason : '发送失败', deliveryUnknown: diagnostic.category !== 'permission' }])
        if (diagnostic.category !== 'permission' && !error?.desktopConnectionPending) entry.error = ''
        else entry.error = reason
      } else {
        entry.error = reason
      }
      return false
    } finally {
      if (valid(capturedEpoch, capturedAccount)) { entry.sending = false; publish() }
    }
  }

  async function sendText() {
    syncAccount()
    const entry = entries.get(currentID)
    const text = entry?.draft || ''
    if (!text.trim()) return false
    const quote = entry.quote
    return sendPrepared(() => quote && adapter.createQuote ? adapter.createQuote(text.trim(), quote) : adapter.createText(text.trim()), { text })
  }

  async function retryMessage(id) {
    syncAccount()
    const entry = entries.get(currentID)
    const message = entry?.originals.get(id)
    if (!message || !entry.messages.some((item) => messageID(item) === id && Number(item.status) === 3)) return false
    return sendPrepared(() => message, { retry: message })
  }

  function receive(messages) {
    if (destroyed) return
    syncAccount()
    if (!isSDKReady()) return
    let changed = false
    for (const entry of entries.values()) {
      const matching = messages.map(normalizeDesktopMessage).filter((message) => messageBelongsTo(message, entry.conversation, account) && historyMessageSurvivesClear(message, entry.minSeq, entry.clearedIDs) && !entry.deleted.has(messageID(message)) && Number(message.contentType) !== 1403)
      if (matching.length) {
        changed = true
        applyMessageUpdates(entry, matching.map((message) => ({ ...message, status: 2, failureReason: '', deliveryUnknown: false })), { event: true })
        matching.forEach((message) => entry.originals.delete(messageID(message)))
        for (const message of matching) adapter.onReconciled?.(entry.messages.find(item => messageID(item) === messageID(message)) || { ...message, status: 2, failureReason: '', deliveryUnknown: false })
      }
    }
    if (changed) publish()
  }

  function patchMessages(predicate, update, { local = false } = {}) {
    if (destroyed) return
    syncAccount()
    if (!local && !isSDKReady()) return
    let changed = false
    for (const entry of entries.values()) {
      const updates = entry.messages.filter(predicate).map((message) => ({ clientMsgID: message.clientMsgID, serverMsgID: message.serverMsgID, ...(typeof update === 'function' ? update(message) : update) }))
      if (updates.length) {
        changed = true; applyMessageUpdates(entry, updates, { event: true })
        for (const message of updates) adapter.onReconciled?.(entry.messages.find(item => messageID(item) === messageID(message)))
      }
    }
    if (changed) publish()
  }

  function destroy() {
    destroyed = true
    epoch += 1
    entries.clear()
    currentID = ''
  }

  function removeMessage(conversationID, id) {
    syncAccount();const entry=entries.get(conversationID);if(!entry)return
    entry.deleted.add(id);entry.originals.delete(id);entry.fieldVersions.delete(id)
    entry.messages=entry.messages.filter(item=>messageID(item)!==id)
    if(messageID(entry.quote)===id)entry.quote=null
    publish()
  }
  function forgetConversation(id) {
    syncAccount();const entry=entries.get(id),ids=entry?.messages.map(messageID)||[];if(entry){entry.closed=true;entry.request++;entries.delete(id)}
    adapter.onDraftChanged?.(account,id,'');if(currentID===id){currentID='';selection++}publish()
    return ids
  }
  function clearConversation(id, minSeq = 0, clearedIDs = []) {
    syncAccount();const entry=entries.get(id);if(!entry)return []
    if (Number.isSafeInteger(minSeq) && minSeq > 0) {
      entry.minSeq = Math.max(entry.minSeq, minSeq)
      // A clear snapshot is not a permanent single-message deletion. A later
      // authoritative sequence at/above the server cutoff must still survive.
      entry.clearedIDs = [...new Set([...entry.clearedIDs, ...clearedIDs])]
      const removed = entry.messages.filter(message => entry.deleted.has(messageID(message)) || !historyMessageSurvivesClear(message, entry.minSeq, entry.clearedIDs)).map(messageID)
      entry.messages = entry.messages.filter(message => !entry.deleted.has(messageID(message)) && historyMessageSurvivesClear(message, entry.minSeq, entry.clearedIDs))
      for (const messageID of removed) { entry.originals.delete(messageID); entry.fieldVersions.delete(messageID) }
      if (entry.deleted.has(messageID(entry.quote)) || !historyMessageSurvivesClear(entry.quote, entry.minSeq, entry.clearedIDs)) entry.quote = null
      entry.request++; entry.loadingEarlier = false; entry.hasMore = false; entry.status = 'ready'; entry.error = ''
      // Do not close this entry: a pending send created after the clear must
      // still accept its own ACK, and new unread messages must remain visible.
      publish(); return removed
    }
    const ids=entry.messages.map(messageID),draft=entry.draft
    entry.closed=true;entry.request++;entries.delete(id)
    const fresh=entryFor(entry.conversation);fresh.draft=draft;fresh.status='ready';fresh.deleted=new Set([...entry.deleted,...ids])
    if(currentID===id)selection++
    publish();return ids
  }
  function clearDrafts(){syncAccount();for(const entry of entries.values()){entry.draft='';entry.quote=null}publish()}
  function confirmedMessageIDs(id) {
    syncAccount()
    return (entries.get(id)?.messages || []).filter(message => Number(message.status) === 2).map(messageID).filter(Boolean)
  }

  function containsMessage(conversationID, id) {
    syncAccount()
    return Boolean(entries.get(conversationID)?.messages.some((message) => messageID(message) === id))
  }
  function getMessage(conversationID, id) {
    syncAccount()
    const message = entries.get(conversationID)?.messages.find(item => messageID(item) === id)
    return message ? { ...message } : null
  }

  return { snapshot, syncAccount, isSDKReady, setActive, select, reconcileConversation, load, setDraft, setQuote, sendText, sendPrepared, retryMessage, receive, patchMessages, containsMessage, getMessage, removeMessage, forgetConversation, clearConversation, clearDrafts, confirmedMessageIDs, destroy }
}
