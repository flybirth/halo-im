import { parseIMContainer } from '../utils/imResponse.js'

const PLUGIN_ID = 'Tuoyun-OpenIMSDK'
const PLUGIN_MARKET_URL = 'https://ext.dcloud.net.cn/plugin?id=6577'

const synchronousMethods = new Set([
  'getLoginStatus',
  'getLoginUserID',
  'getAtAllTag',
  'createAdvancedTextMessage',
  'createTextAtMessage',
  'createTextMessage',
  'createLocationMessage',
  'createCustomMessage',
  'createQuoteMessage',
  'createAdvancedQuoteMessage',
  'createCardMessage',
  'createImageMessage',
  'createImageMessageFromFullPath',
  'createImageMessageByURL',
  'createSoundMessage',
  'createSoundMessageFromFullPath',
  'createSoundMessageByURL',
  'createVideoMessage',
  'createVideoMessageFromFullPath',
  'createVideoMessageByURL',
  'createFileMessage',
  'createFileMessageFromFullPath',
  'createFileMessageByURL',
  'createMergerMessage',
  'createFaceMessage',
  'createForwardMessage',
  'getConversationIDBySessionType',
  'getSdkVersion',
])

const noArgumentMethods = new Set([
  'logout',
  'getSelfUserInfo',
  'getAllConversationList',
  'getTotalUnreadMsgCount',
  'getBlackList',
  'getJoinedGroupList',
  'getFriendApplicationListAsRecipient',
  'getFriendApplicationListAsApplicant',
  'getGroupApplicationListAsRecipient',
  'getGroupApplicationListAsApplicant',
])

let nativePlugin = null
let globalEvent = null
const nativeEventHandlers = new Map()

function getNativePlugin() {
  if (!nativePlugin) nativePlugin = uni.requireNativePlugin(PLUGIN_ID)
  if (!nativePlugin || typeof nativePlugin.initSDK !== 'function') {
    throw new Error(`未检测到 OpenIM 原生插件，请在 manifest.json 中启用插件 6577 后重新云打包：${PLUGIN_MARKET_URL}`)
  }
  return nativePlugin
}

function getGlobalEvent() {
  if (!globalEvent) globalEvent = uni.requireNativePlugin('globalEvent')
  if (!globalEvent?.addEventListener) throw new Error('globalEvent 原生模块不可用')
  return globalEvent
}

function parseNativeValue(value) {
  const parsed = parseIMContainer(value)
  if (Array.isArray(parsed)) return parsed
  if (!parsed || typeof parsed !== 'object') return parsed
  if (!Object.prototype.hasOwnProperty.call(parsed, 'data')) return parsed
  return { ...parsed, data: parseIMContainer(parsed.data) }
}

function normalizeError(result) {
  const error = new Error(result?.errMsg || 'OpenIM 原生接口调用失败')
  error.errCode = Number(result?.errCode || -1)
  error.errMsg = result?.errMsg || error.message
  error.data = parseNativeValue(result?.data)
  return error
}

function normalizeArguments(method, inputArguments) {
  if (noArgumentMethods.has(method)) return []
  const args = [...inputArguments]

  if (method === 'getBlackList'
    || method === 'getFriendApplicationListAsRecipient'
    || method === 'getFriendApplicationListAsApplicant'
    || method === 'getGroupApplicationListAsRecipient'
    || method === 'getGroupApplicationListAsApplicant') return []

  if (method === 'clearConversationAndDeleteAllMsg' || method === 'quitGroup') {
    const value = args[0]
    return [typeof value === 'string' ? value : value?.conversationID || value?.groupID || '']
  }

  if (method === 'sendMessage') {
    return [{ isOnlineOnly: false, ...args[0] }]
  }

  if (method === 'createImageMessageFromFullPath') {
    return [getPurePath(args[0])]
  }

  if (method === 'createSoundMessageFromFullPath') {
    return [{ ...args[0], soundPath: getPurePath(args[0]?.soundPath) }]
  }

  if (method === 'createVideoMessageFromFullPath') {
    return [{
      ...args[0],
      videoPath: getPurePath(args[0]?.videoPath),
      snapshotPath: getPurePath(args[0]?.snapshotPath),
    }]
  }

  if (method === 'createFileMessageFromFullPath') {
    return [{ ...args[0], filePath: getPurePath(args[0]?.filePath) }]
  }

  if (method === 'createQuoteMessage' && typeof args[0]?.message === 'string') {
    return [{ ...args[0], message: parseNativeValue(args[0].message) }]
  }

  return args
}

function callNative(method, ...inputArguments) {
  const plugin = getNativePlugin()
  const nativeMethod = plugin[method]
  if (typeof nativeMethod !== 'function') {
    return Promise.reject(new Error(`当前 OpenIM 原生插件不支持接口：${method}`))
  }

  const operationID = createOperationID()
  const args = normalizeArguments(method, inputArguments)
  if (synchronousMethods.has(method)) {
    try {
      return Promise.resolve(parseNativeValue(nativeMethod.call(plugin, operationID, ...args)))
    } catch (error) {
      return Promise.reject(error)
    }
  }

  return new Promise((resolve, reject) => {
    nativeMethod.call(plugin, operationID, ...args, (nativeResult = {}) => {
      const result = parseNativeValue(nativeResult)
      if (Number(result?.errCode || 0) !== 0) {
        reject(normalizeError(result || nativeResult))
        return
      }
      if (!result || typeof result !== 'object' || Array.isArray(result)) {
        resolve({ errCode: 0, errMsg: '', data: result })
        return
      }
      resolve(result)
    })
  })
}

export function createNativeOpenIMSDK() {
  return new Proxy({
    uuid: createOperationID,
    on(eventName, handler) {
      if (typeof handler !== 'function') return
      const eventHandlers = nativeEventHandlers.get(eventName) || new Map()
      if (eventHandlers.has(handler)) return
      const nativeHandler = (result) => handler(parseNativeValue(result))
      eventHandlers.set(handler, nativeHandler)
      nativeEventHandlers.set(eventName, eventHandlers)
      getGlobalEvent().addEventListener(eventName, nativeHandler)
    },
    off(eventName, handler) {
      const eventHandlers = nativeEventHandlers.get(eventName)
      const nativeHandler = eventHandlers?.get(handler) || handler
      getGlobalEvent().removeEventListener(eventName, nativeHandler)
      eventHandlers?.delete(handler)
      if (eventHandlers?.size === 0) nativeEventHandlers.delete(eventName)
    },
  }, {
    get(target, property) {
      if (property in target) return target[property]
      return (...args) => callNative(String(property), ...args)
    },
  })
}

export function createNativeIMEvents() {
  return new Proxy({}, {
    get(_target, property) {
      const name = String(property)
      return name ? `${name.charAt(0).toLowerCase()}${name.slice(1)}` : name
    },
  })
}

export async function initNativeOpenIMSDK(config) {
  const plugin = getNativePlugin()
  const dataDir = await getDatabaseDirectory()
  const initialized = plugin.initSDK(createOperationID(), {
    systemType: 'uni-app',
    apiAddr: config.getApiUrl(),
    wsAddr: config.getWsUrl(),
    dataDir,
    logLevel: 4,
    logFilePath: dataDir,
    isLogStandardOutput: false,
    isExternalExtensions: false,
  })
  if (!initialized) throw new Error('OpenIM 原生 SDK 初始化失败')
  return true
}

function getDatabaseDirectory() {
  return new Promise((resolve, reject) => {
    if (typeof plus === 'undefined' || !plus.io) {
      reject(new Error('无法访问 App 私有数据目录'))
      return
    }
    plus.io.requestFileSystem(plus.io.PRIVATE_DOC, (fileSystem) => {
      fileSystem.root.getDirectory('openim', { create: true }, (entry) => {
        resolve(entry.fullPath)
      }, reject)
    }, reject)
  })
}

function createOperationID() {
  return `${Date.now()}_${Math.random().toString(36).slice(2, 12)}`
}

function getPurePath(path = '') {
  let value = String(path || '').replace(/^file:\/\//, '')
  if (/^\/?_(?:doc|documents|downloads)\//i.test(value) && typeof plus !== 'undefined' && plus.io) {
    value = plus.io.convertLocalFileSystemURL(value.replace(/^\//, ''))
  }
  return value
}
