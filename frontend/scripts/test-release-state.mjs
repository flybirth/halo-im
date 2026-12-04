import fs from 'node:fs'
import path from 'node:path'
import { conversationAfterHistoryClear, historyMessageSurvivesClear } from '../utils/conversationHistoryClear.js'
import {
  extractIMArray,
  normalizeIMObject,
  normalizeIMObjectList,
  parseIMContainer,
  unwrapIMData,
} from '../utils/imResponse.js'

const root = process.cwd()
const read = (file) => fs.readFileSync(path.join(root, file), 'utf8')
const ref = (value) => ({ value })
const defineStore = (_id, setup) => setup

function stripImports(source) {
  const output = []
  let skipping = false
  for (const line of source.split(/\r?\n/)) {
    const trimmed = line.trim()
    if (!skipping && trimmed.startsWith('import ')) {
      if (!/\sfrom\s+['"]/.test(trimmed)) skipping = true
      continue
    }
    if (skipping) {
      if (/\sfrom\s+['"]/.test(trimmed)) skipping = false
      continue
    }
    output.push(line)
  }
  return output.join('\n').replace(/export\s+const\s+/g, 'const ')
}

function createConversationStore(IMSDK, contactStore = null) {
  const body = `${stripImports(read('store/conversation.js'))}\nreturn useConversationStore()`
  return new Function(
    'defineStore', 'ref', 'IMSDK', 'getLoginUserIDSync', 'conversationSort',
    'isRetiredCustomerService', 'SessionType', 'useContactStore',
    'extractIMArray', 'normalizeIMObject', 'unwrapIMData', 'getIMUserID', 'getAuthSessionID', 'updateUnreadBadge', 'getConversationHistoryClearBoundary', 'getConversationHistoryClearedIDs', 'conversationAfterHistoryClear', body,
  )(
    defineStore, ref, IMSDK, () => 'self', (list) => list,
    () => false, { Single: 1, Group: 2 }, () => contactStore || ({ friendList: [{ friendUserID: 'fixture-friend' }], getFriendList: async () => {} }),
    extractIMArray, normalizeIMObject, unwrapIMData, () => 'self', () => 'test-session', () => {}, () => 0, () => [], conversationAfterHistoryClear,
  )
}

function createMessageStore(IMSDK) {
  const body = `${stripImports(read('store/message.js'))}\nreturn useMessageStore()`
  return new Function(
    'defineStore', 'ref', 'IMSDK',
    'normalizeIMObject', 'normalizeIMObjectList', 'parseIMContainer', 'unwrapIMData', 'logIMError', 'getConversationHistoryClearBoundary', 'getConversationHistoryClearedIDs', 'historyMessageSurvivesClear', body,
  )(
    defineStore, ref, IMSDK,
    normalizeIMObject, normalizeIMObjectList, parseIMContainer, unwrapIMData, () => ({userMessage:'消息加载失败，请重试'}), () => 0, () => [], historyMessageSurvivesClear,
  )
}

const failures = []
const check = (condition, message) => { if (!condition) failures.push(message) }

{
  let attempts = 0
  const store = createConversationStore({
    getConversationListSplit: async () => {
      attempts += 1
      if (attempts === 1) throw new Error('SDK login is still starting')
      return { data: [{ conversationID: 'recovered-conversation' }] }
    },
  })
  await store.getConversationList()
  check(attempts === 2, 'Transient inbox initialization failure must retry automatically')
  check(store.conversationLoadStatus?.value === 'ready', 'Successful inbox retry must recover the ready state')
  check(store.conversationList.value[0]?.conversationID === 'recovered-conversation',
    'Successful inbox retry must expose the synchronized conversation list')
}

{
  let rejectFirst
  let attempt = 0
  const store = createConversationStore({
    getConversationListSplit: async () => {
      attempt += 1
      if (attempt === 1) return new Promise((_resolve, reject) => { rejectFirst = reject })
      return { data: [{ conversationID: 'newer-conversation' }] }
    },
  })
  const staleRequest = store.getConversationList(0, true)
  const currentRequest = store.getConversationList(0, true)
  await currentRequest
  rejectFirst(new Error('stale request failure'))
  await staleRequest
  check(store.conversationLoadStatus?.value === 'ready', 'A stale failed request must not replace a newer ready inbox')
  check(store.conversationList.value[0]?.conversationID === 'newer-conversation',
    'A stale failed request must not overwrite newer conversation data')
}

{
  const contactStore = {
    friendList: [],
    getFriendList: async () => { throw new Error('fixture contact failure') },
  }
  const store = createConversationStore({
    getConversationListSplit: async () => ({ data: [{ conversationID: 'usable-conversation' }] }),
  }, contactStore)
  await store.getConversationList()
  await Promise.resolve()
  check(store.conversationLoadStatus?.value === 'ready', 'Contact enrichment failure must not fail a usable inbox')
  check(store.conversationList.value[0]?.conversationID === 'usable-conversation',
    'Contact enrichment failure must preserve usable conversation data')
}

{
  const store = createConversationStore({
    getConversationListSplit: async () => ({ errCode: 500, errMsg: 'fixture failure' }),
  })
  const old = { conversationID: 'fixture-conversation', showName: 'Existing conversation' }
  store.conversationList.value = [old]
  await store.getConversationList()
  check(store.conversationList.value.length === 1 && store.conversationList.value[0] === old,
    'SDK error response must preserve the last usable conversation list')
  check(store.conversationLoadStatus?.value === 'error', 'SDK error response must expose conversationLoadStatus=error')
  check(Boolean(store.conversationLoadError?.value), 'SDK error response must expose a user-safe conversationLoadError')
  store.addNewConversations({ conversationID: 'event-conversation', showName: 'Recovered by event' })
  check(store.conversationLoadStatus?.value === 'ready', 'valid OpenIM conversation event must clear a stale load error')
  check(store.conversationLoadError?.value === '', 'valid OpenIM conversation event must clear conversationLoadError')
}

{
  const store = createConversationStore({
    getConversationListSplit: async () => {
      const error = new Error('Cannot convert undefined or null to object')
      error.errCode = 10006
      error.errMsg = 'Cannot convert undefined or null to object'
      throw error
    },
  })
  store.conversationList.value = [{ conversationID: 'stale-fixture' }]
  await store.getConversationList()
  check(store.conversationList.value.length === 0,
    'OpenIM empty-cache boundary error must resolve to an empty inbox')
  check(store.conversationLoadStatus?.value === 'ready',
    'OpenIM empty-cache boundary error must expose a ready inbox state')
  check(store.conversationLoadError?.value === '',
    'OpenIM empty-cache boundary error must not expose a network failure')
}

{
  const store = createConversationStore({
    getConversationListSplit: async () => { throw new Error('fixture network failure') },
  })
  const old = { conversationID: 'fixture-conversation' }
  store.conversationList.value = [old]
  await store.getConversationList()
  check(store.conversationList.value.length === 1, 'Thrown SDK error must preserve the last usable conversation list')
  check(store.conversationLoadStatus?.value === 'error', 'Thrown SDK error must expose conversationLoadStatus=error')
}

{
  const store = createConversationStore({
    getConversationListSplit: async () => ({ errCode: 0, data: { unexpected: true } }),
  })
  const old = { conversationID: 'fixture-conversation' }
  store.conversationList.value = [old]
  await store.getConversationList()
  check(store.conversationList.value.length === 1 && store.conversationList.value[0] === old,
    'Malformed conversation response must preserve the last usable list')
  check(store.conversationLoadStatus?.value === 'error', 'Malformed conversation response must expose conversationLoadStatus=error')
}

{
  const store = createConversationStore({
    getConversationListSplit: async () => undefined,
  })
  const old = { conversationID: 'fixture-conversation' }
  store.conversationList.value = [old]
  await store.getConversationList()
  check(store.conversationList.value.length === 1 && store.conversationList.value[0] === old,
    'Missing conversation response must preserve the last usable list')
  check(store.conversationLoadStatus?.value === 'error', 'Missing conversation response must expose conversationLoadStatus=error')
}

{
  const store = createConversationStore({
    getConversationListSplit: async () => ({ errCode: 0, data: [] }),
  })
  store.conversationList.value = [{ conversationID: 'stale-fixture' }]
  await store.getConversationList()
  check(store.conversationList.value.length === 0, 'Explicit empty conversation array must replace stale data')
  check(store.conversationLoadStatus?.value === 'ready', 'Explicit empty conversation array must expose conversationLoadStatus=ready')
}

{
  const store = createMessageStore({
    getAdvancedHistoryMessageList: async () => { throw new Error('fixture history failure') },
  })
  const old = { clientMsgID: 'fixture-message', textElem: { content: 'cached text' } }
  store.historyMessageList.value = [old]
  await store.getHistoryMessageList({ conversationID: 'fixture-conversation', count: 20 })
  check(store.historyMessageList.value.length === 1 && store.historyMessageList.value[0] === old,
    'History error must preserve currently usable messages')
  check(store.historyLoadStatus?.value === 'error', 'History error must expose historyLoadStatus=error')
  check(Boolean(store.historyLoadError?.value), 'History error must expose a user-safe historyLoadError')
}

{
  let attempts = 0
  const store = createMessageStore({
    getAdvancedHistoryMessageList: async () => {
      attempts += 1
      if (attempts === 1) throw new Error('fixture sync race')
      return { data: { isEnd: true, messageList: [{ clientMsgID: 'recovered-message' }] } }
    },
  })
  await store.getHistoryMessageList({ conversationID: 'fixture-conversation', count: 20 })
  check(attempts === 2, 'Transient history failure must retry automatically')
  check(store.historyLoadStatus?.value === 'ready', 'Successful history retry must recover the ready state')
  check(store.historyMessageList.value[0]?.clientMsgID === 'recovered-message',
    'Successful history retry must expose recovered messages')
}

{
  const store = createMessageStore({
    getAdvancedHistoryMessageList: async () => ({ data: { data: { isEnd: true, messageList: [] } } }),
  })
  await store.getHistoryMessageList({ conversationID: 'fixture-conversation', count: 20 })
  check(store.historyLoadStatus?.value === 'ready', 'Nested SDK history payload must be accepted')
}

{
  const store = createMessageStore({
    getAdvancedHistoryMessageList: async () => ({ data: { isEnd: false, unexpected: true } }),
  })
  const old = { clientMsgID: 'fixture-message' }
  store.historyMessageList.value = [old]
  await store.getHistoryMessageList({ conversationID: 'fixture-conversation', count: 20 })
  check(store.historyMessageList.value.length === 1 && store.historyMessageList.value[0] === old,
    'Malformed message response must preserve currently usable messages')
  check(store.historyLoadStatus?.value === 'error', 'Malformed message response must expose historyLoadStatus=error')
}

{
  const store = createMessageStore({
    getAdvancedHistoryMessageList: async () => ({ data: { isEnd: true, messageList: [] } }),
  })
  store.historyMessageList.value = [{ clientMsgID: 'stale-fixture' }]
  await store.getHistoryMessageList({ conversationID: 'fixture-conversation', count: 20 })
  check(store.historyMessageList.value.length === 0, 'Explicit empty messageList must replace stale data')
  check(store.historyLoadStatus?.value === 'ready', 'Explicit empty messageList must expose historyLoadStatus=ready')
}

if (failures.length) {
  console.error(`Release state behavior tests: FAIL (${failures.length})`)
  failures.forEach((failure) => console.error(`- ${failure}`))
  process.exit(1)
}
console.log('Release state behavior tests: PASS')
