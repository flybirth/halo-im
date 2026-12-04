import { parseIMContainer } from '../../utils/imResponse.js'
import { describeIMError } from '../../utils/imError.js'
import { normalizeDesktopMessage, messageID, messageBelongsTo } from './desktopChat.js'

const PAGE_SIZE = 50
const BATCH_PAGES = 4
const RESULT_LIMIT = 200
const TYPES = [101, 102, 103, 104, 105, 106, 107, 108, 109, 110, 114, 115]

export function searchableMessageText(value) {
  const message = normalizeDesktopMessage(value)
  if (!message || Number(message.contentType) === 111) return ''
  const content = parseIMContainer(message.textElem?.content)
  return [typeof content === 'string' ? content : content?.text,
    message.atTextElem?.text, message.quoteElem?.text, message.fileElem?.fileName,
    parseIMContainer(message.cardElem)?.nickname, parseIMContainer(message.mergeElem)?.title,
    parseIMContainer(message.locationElem)?.description, message.senderNickname].filter(Boolean).join(' ')
}

function historyData(response) {
  let data = parseIMContainer(response)
  for (let depth = 0; depth < 8; depth++) {
    if (!data || typeof data !== 'object' || Array.isArray(data)) break
    if ((data.errCode != null && Number(data.errCode) !== 0) || (data.code != null && ![0, 200].includes(Number(data.code)))) throw data
    if (!Object.hasOwn(data, 'data')) break
    data = parseIMContainer(data.data)
  }
  // parseIMContainer intentionally removes null array entries elsewhere; a
  // malformed history page must not become an apparently successful empty end.
  let list = data?.messageList
  for (let depth = 0; depth < 8 && typeof list === 'string'; depth++) {
    try { list = JSON.parse(list) } catch { throw new Error('消息记录暂时无法读取') }
  }
  if (!Array.isArray(list) || list.some(item => !normalizeDesktopMessage(item))) throw new Error('消息记录暂时无法读取')
  return { ...data, messageList: list.map(normalizeDesktopMessage) }
}

// Search the existing history API in bounded, explicitly requested batches.
// No unguarded 2,000-message background scan, new API or global message-store writes.
export function createDesktopMessageSearch(adapter) {
  let epoch = 0, contextSerial = 0, destroyed = false, run = null
  let state = initial()
  function initial() { return { status: 'idle', error: '', results: [], scanned: 0, hasMore: false, limited: false, context: null, contextLoading: false, contextError: '' } }
  function publish() { if (!destroyed) adapter.onChange?.({ ...state, results: [...state.results] }) }
  function capture() { return { epoch, owner: String(adapter.getOwner() || ''), context: adapter.getContext() } }
  function knownContext(value) { return ['string', 'number'].includes(typeof value) && String(value).trim().length > 0 }
  function valid(ticket) { return sameScope(ticket) && String(adapter.getSDKOwner() || '') === ticket.owner && adapter.ready() }
  function sameScope(ticket) { return !destroyed && ticket.epoch === epoch && ticket.owner && ticket.owner === String(adapter.getOwner() || '') && knownContext(ticket.context) && ticket.context === adapter.getContext() && adapter.current() }
  function reset() { epoch++; contextSerial++; run = null; state = initial(); publish() }
  function requireReady() {
    const ticket = run?.ticket
    if (ticket && valid(ticket)) return true
    if (ticket && !sameScope(ticket)) reset()
    state.error = ticket && !sameScope(ticket) ? '会话已改变，请重新搜索' : '消息服务正在连接，请稍后重试'
    state.status = 'error'; publish(); return false
  }
  function settleInvalid(ticket, expectedRun) {
    if (destroyed || run !== expectedRun || ticket.epoch !== epoch) return
    if (!sameScope(ticket)) { reset(); return }
    // A disconnect invalidates the SDK result but must not leave a permanent
    // loading lock when this same conversation reconnects.
    state.status = 'error'; state.error = '消息服务正在连接，请稍后重试'
    state.contextLoading = false; publish()
  }

  async function start({ conversation, keyword = '', types = [], targetID = '' }) {
    reset()
    const query = String(keyword).trim().slice(0, 100).toLocaleLowerCase()
    const filter = types.map(Number).filter(type => TYPES.includes(type))
    if (!conversation?.conversationID || (!query && !filter.length && !targetID)) { state.error = '请输入关键词，或选择一种消息类型'; publish(); return false }
    run = { ticket: capture(), conversation: { ...conversation }, query, filter, targetID:String(targetID),cursor: '', minSeq: 0, seen: new Set(), cursors: new Set(), revoked: new Set(), newerWindow:[], afterContexts:new Map() }
    state.hasMore = true
    return more()
  }

  async function more() {
    if (!run || state.status === 'loading' || !state.hasMore || state.limited || !requireReady()) return false
    const ticket = run.ticket, currentRun = run
    state.status = 'loading'; state.error = ''; publish()
    try {
      for (let index = 0; index < BATCH_PAGES && state.hasMore && !state.limited; index++) {
        if (!valid(ticket)) return false
        const data = historyData(await adapter.sdk.getAdvancedHistoryMessageList({
          conversationID: currentRun.conversation.conversationID, startClientMsgID: currentRun.cursor,
          count: PAGE_SIZE, lastMinSeq: currentRun.minSeq,
        }))
        if (!valid(ticket)) return false
        const messages = data.messageList
        const scoped = messages.filter(message => messageID(message) && messageBelongsTo(message, currentRun.conversation, ticket.owner))
        if (messages.length && !scoped.length) throw new Error('消息会话信息不匹配')
        const nextCursor = String(scoped[0]?.clientMsgID || '')
        const end = [true, 1, '1', 'true'].includes(data.isEnd) || messages.length === 0
        if (!end && (!nextCursor || currentRun.cursors.has(nextCursor))) throw new Error('消息分页未前进')
        // H5's published SDK lacks reverse-history. While walking backwards,
        // retain verified newer neighbours for each result (at most 200 per
        // result, 200 results), not an invented reverse endpoint or a rescan.
        for (const message of [...messages].sort((a,b)=>Number(b.sendTime||b.createTime||0)-Number(a.sendTime||a.createTime||0))) {
          const id = messageID(message)
          if (!id || !messageBelongsTo(message, currentRun.conversation, ticket.owner)) continue
          // A newer page may include a revoked form of an already-seen ID.
          // Process this before de-duplication so old text cannot survive.
          if (Number(message.contentType) === 111) rememberRevoked(id)
          if (!id || currentRun.seen.has(id)) continue
          currentRun.seen.add(id); state.scanned++
          const newer = currentRun.newerWindow.slice()
          currentRun.newerWindow.unshift(message);currentRun.newerWindow.length=Math.min(currentRun.newerWindow.length,200)
          if (currentRun.revoked.has(id)) continue
          if (currentRun.targetID && id!==currentRun.targetID && String(message.serverMsgID||'')!==currentRun.targetID) continue
          if (!TYPES.includes(Number(message.contentType))) continue
          if (currentRun.filter.length && !currentRun.filter.includes(Number(message.contentType))) continue
          if (currentRun.query && !searchableMessageText(message).toLocaleLowerCase().includes(currentRun.query)) continue
          currentRun.afterContexts.set(id,newer)
          state.results.push(message)
        }
        state.results.sort((a, b) => Number(b.sendTime || b.createTime || 0) - Number(a.sendTime || a.createTime || 0))
        state.limited = state.results.length >= RESULT_LIMIT
        state.results = state.results.slice(0, RESULT_LIMIT)
        for(const id of currentRun.afterContexts.keys())if(!state.results.some(item=>messageID(item)===id))currentRun.afterContexts.delete(id)
        currentRun.cursor = nextCursor; currentRun.minSeq = Number(data.lastMinSeq || 0)
        currentRun.cursors.add(nextCursor); state.hasMore = !end && !(currentRun.targetID && state.results.length)
        publish()
      }
      state.status = 'ready'; return true
    } catch (error) {
      if (valid(ticket)) { state.status = 'error'; state.error = describeIMError(error, '暂时无法搜索消息，请重试').userMessage }
      return false
    } finally { if (valid(ticket)) publish(); else settleInvalid(ticket, currentRun) }
  }

  async function context(message, { count = 20 } = {}) {
    if (!run || state.contextLoading || !requireReady() || !state.results.some(item => messageID(item) === messageID(message))) return false
    const ticket = run.ticket, currentRun = run, conversation = run.conversation, serial = ++contextSerial
    const selected = state.results.find(item => messageID(item) === messageID(message))
    const limit=Math.min(200,Math.max(20,Number(count)||20)),newer=currentRun.afterContexts.get(messageID(selected))||[]
    const previous=state.context?.selectedID===messageID(selected)?state.context.messages:[selected]
    state.contextLoading = true; state.contextError = ''; state.context = { selectedID: messageID(selected), messages: previous, count:limit, hasMore:true }; publish()
    try {
      const data = historyData(await adapter.sdk.getAdvancedHistoryMessageList({ conversationID: conversation.conversationID, startClientMsgID: selected.clientMsgID, count: limit, lastMinSeq: 0 }))
      if (!valid(ticket) || serial !== contextSerial) return false
      const map = new Map([[messageID(selected), selected]])
      for (const item of [...newer.slice(0,limit),...data.messageList]) if (messageID(item) && messageBelongsTo(item, conversation, ticket.owner)) {
        if (Number(item.contentType) === 111) rememberRevoked(messageID(item))
        map.set(messageID(item), item)
      }
      state.context = { selectedID: messageID(selected), count:limit, hasMore:limit<200 && (newer.length>limit || ![true,1,'1','true'].includes(data.isEnd)), messages: [...map.values()].map(item => currentRun.revoked.has(messageID(item)) ? {clientMsgID:messageID(item),contentType:111,sendTime:item.sendTime} : item).sort((a,b) => Number(a.sendTime || a.createTime || 0) - Number(b.sendTime || b.createTime || 0)) }
      return true
    } catch (error) { if (valid(ticket) && serial === contextSerial) state.contextError = describeIMError(error, '暂时无法加载上下文，请重试').userMessage; return false }
    finally { if (valid(ticket) && serial === contextSerial) { state.contextLoading = false; publish() } else if (!valid(ticket)) settleInvalid(ticket, currentRun) }
  }
  function closeContext() { contextSerial++; state.context = null; state.contextLoading = false; state.contextError = ''; publish() }
  function moreContext(){const selected=state.results.find(item=>messageID(item)===state.context?.selectedID);return selected?context(selected,{count:Math.min(200,(state.context?.count||20)+20)}):false}
  function rememberRevoked(id) {
    run?.revoked.add(id)
    state.results = state.results.filter(item => messageID(item) !== id)
    state.limited = state.results.length >= RESULT_LIMIT
    if (state.context) state.context = { ...state.context, messages: state.context.messages.map(item => messageID(item) === id ? { clientMsgID: id, contentType: 111, sendTime: item.sendTime } : item) }
  }
  function revoke(id) {
    // Revocation is monotonic evidence, not an outgoing SDK action. Retain it
    // during a same-account reconnect, but never across account/context changes.
    if (!run || !sameScope(run.ticket) || String(adapter.getSDKOwner() || '') !== run.ticket.owner || !id) return
    rememberRevoked(String(id))
    publish()
  }
  return { start, more, context, moreContext, closeContext, reset, revoke, isCurrent: () => Boolean(run && valid(run.ticket)), destroy() { destroyed = true; epoch++; contextSerial++; run = null; state = initial() } }
}
