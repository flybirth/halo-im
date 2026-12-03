// #ifdef H5
import { CbEvents as OpenIMCbEvents, getSDK } from '@openim/client-sdk'
import openIMPackage from '@openim/client-sdk/package.json'
import { createConversationHistoryClear, createHistoryClearPost, collectHistoryClearSnapshot } from '../utils/conversationHistoryClear.js'
// #endif
import { v4 as uuidv4 } from 'uuid'
// #ifndef H5
import { createNativeIMEvents, createNativeOpenIMSDK, initNativeOpenIMSDK } from './openIMNative.js'
import { createNativeVideoSnapshot, prepareNativeVideoForOpenIM } from '../utils/nativeFilePicker.js'
// #endif

// #ifdef H5
const IMSDK = getSDK()
const IMEvents = OpenIMCbEvents
// #endif

// #ifndef H5
const IMSDK = createNativeOpenIMSDK()
const IMEvents = createNativeIMEvents()
// #endif

IMSDK.uuid = uuidv4
import config from '../config/index.js'
import { getIMToken, getIMUserID, getAuthSessionID, isLoggedIn } from '../utils/storage.js'
import { getOpenIMPlatformID } from '../utils/platform.js'
import realtime from '../services/system-realtime.js'

// 存储当前登录用户 ID
let _currentUserID = null
let _initPromise = null
let _recoveryPromise = null
let _loginPromise = null
let _loginIdentity = ''
let _sessionReady = false
let _sessionEpoch = 0
let _logoutInProgress = 0
let _ownerVerification = null
const _syncWaiters = new Set()

// Sync can finish before the asynchronous owner proof. Only that exact login
// attempt may release deferred sync callbacks; it never releases messages.
export function waitForIMOwnerVerification(userID) {
  const proof = _ownerVerification
  if (!proof || proof.userID !== String(userID)) return Promise.resolve(false)
  return proof.promise.then(verified => Boolean(verified)
    && proof.epoch === _sessionEpoch && _sessionReady
    && String(_currentUserID || '') === proof.userID)
}

/**
 * 初始化 OpenIM SDK（H5 不需要初始化）
 */
export async function initSDK() {
  await config.initializeRuntimeOrigin()
  // #ifdef H5
  return true
  // #endif
  // #ifndef H5
  if (!_initPromise) {
    _initPromise = initNativeOpenIMSDK(config).catch((error) => {
      _initPromise = null
      throw error
    })
  }
  return _initPromise
  // #endif
}

export function isIMSupported() {
  // #ifdef H5
  return true
  // #endif
  // #ifndef H5
  return true
  // #endif
}

// 共享同步完成回调 —— 让 useIMListener.js 的事件订阅通知 loginSDK
function waitForSyncResult(timeoutMs = 8000) {
  let timeout = null
  let settled = false
  let resolvePromise
  const promise = new Promise((resolve) => {
    resolvePromise = resolve
  })
  const waiter = {
    settle(result) {
      if (settled) return
      settled = true
      if (timeout) clearTimeout(timeout)
      _syncWaiters.delete(waiter)
      resolvePromise(result)
    },
  }
  _syncWaiters.add(waiter)
  timeout = setTimeout(() => waiter.settle({ status: 'timeout' }), timeoutMs)
  return { promise, cancel: () => waiter.settle({ status: 'cancelled' }) }
}

/**
 * 由 useIMListener.js 在 OnSyncServerFinish 时调用
 */
export function notifySyncComplete() {
  const waiters = [..._syncWaiters]
  setTimeout(() => {
    waiters.forEach((waiter) => waiter.settle({ status: 'finished' }))
  }, 300)
  return waiters.length > 0
}

/**
 * 由 useIMListener.js 在 OnSyncServerFailed 时调用
 */
export function notifySyncFailed(error) {
  const result = { status: 'failed', error }
  const waiters = [..._syncWaiters]
  waiters.forEach((waiter) => waiter.settle(result))
  return waiters.length > 0
}

/**
 * 登录 IM SDK 并等待同步完成
 */
export function loginSDK(userID, token, { requireSync = false, waitForSync = true } = {}) {
  if (_logoutInProgress) return Promise.reject(new Error('正在退出聊天账号，请稍后重试'))
  const identity = `${userID}:${token}`
  if (_loginPromise) {
    if (_loginIdentity === identity) return _loginPromise
    return Promise.reject(new Error('Another IM account login is already in progress'))
  }

  _loginIdentity = identity
  _sessionReady = false
  const epoch = ++_sessionEpoch
  _ownerVerification?.settle(false)
  let settleProof
  const proof = { userID: String(userID), epoch,
    promise: new Promise(resolve => { settleProof = resolve }),
    settle: value => settleProof(value) }
  _ownerVerification = proof
  const storedIdentity = [getIMUserID(), getAuthSessionID(), getIMToken()]
  const assertCurrent = () => {
    const current = [getIMUserID(), getAuthSessionID(), getIMToken()]
    if (epoch !== _sessionEpoch || storedIdentity.some((value, index) => value !== current[index])) {
      throw new Error('登录状态已改变，请重新登录')
    }
  }
  const promise = performSDKLogin(userID, token, {
    requireSync, waitForSync, assertCurrent, ownerVerified: () => proof.settle(true),
  }).finally(() => {
    proof.settle(false)
    if (_ownerVerification === proof) _ownerVerification = null
    if (_loginPromise !== promise) return
    _loginPromise = null
    _loginIdentity = ''
  })
  _loginPromise = promise
  return promise
}

async function confirmSDKOwner(userID, assertCurrent) {
  const deadline = Date.now() + 8000
  const timeoutError = () => new Error('聊天账号校验超时，请重新登录')
  const withinDeadline = async (operation) => {
    assertCurrent()
    const remaining = deadline - Date.now()
    if (remaining <= 0) throw timeoutError()
    let timer
    try {
      const result = await Promise.race([
        Promise.resolve().then(() => { assertCurrent(); return operation() }),
        new Promise((_, reject) => { timer = setTimeout(() => reject(timeoutError()), remaining) }),
      ])
      assertCurrent()
      if (Date.now() >= deadline) throw timeoutError()
      return result
    } finally {
      clearTimeout(timer)
    }
  }
  // Browser login resolves at WebSocket open, before the handshake reaches
  // Logged(3). Logout(1) and Logging(2) are still in progress. Neither is
  // authentication. All reads share one total deadline.
  while (true) {
    const status = await withinDeadline(() => IMSDK.getLoginStatus())
    assertCurrent()
    if (status?.errCode != null && Number(status.errCode) !== 0) {
      throw new Error('聊天账号校验未完成，请重新登录')
    }
    const state = Number(status?.data ?? status)
    if (state === 3) break
    // The browser SDK resolves login() at socket open. Status can still be
    // Logout(1) for a moment, then Logging(2), before Logged(3).
    if (state !== 1 && state !== 2) throw new Error('聊天账号校验未完成，请重新登录')
    await withinDeadline(() => new Promise(resolve => setTimeout(resolve, 250)))
    assertCurrent()
  }
  // The browser SDK has no getLoginUserID API. This shared API reads the SDK's
  // own identity (and may query the server), never the requested account cache.
  const self = await withinDeadline(() => IMSDK.getSelfUserInfo())
  assertCurrent()
  const selfData = self?.data ?? self
  if ((self?.errCode != null && Number(self.errCode) !== 0) || !selfData?.userID
    || String(selfData.userID) !== String(userID)) {
    throw new Error('聊天账号校验未完成，请重新登录')
  }
}

async function performSDKLogin(userID, token, { requireSync = false, waitForSync = true, assertCurrent, ownerVerified } = {}) {
  await initSDK()
  assertCurrent()
  const sync = waitForSyncResult()
  let repeated = false
  try {
    const loginResult = await IMSDK.login({
      userID,
      token,
      platformID: getOpenIMPlatformID(),
      wsAddr: config.getWsUrl(),
      apiAddr: config.getApiUrl(),
    })
    assertCurrent()
    if (loginResult?.errCode != null && Number(loginResult.errCode) !== 0) {
      const error = new Error('聊天登录未完成，请重新登录')
      const code = Number(loginResult.errCode)
      if (Number.isSafeInteger(code)) error.errCode = code
      throw error
    }
  } catch (e) {
    if (Number(e?.errCode) === 10102) repeated = true
    else {
      sync.cancel()
      // Retain a bounded failure code for diagnostics without credentials,
      // provider URLs or raw SDK messages in browser logs.
      console.warn('[IMSDK] Login failed', {
        name: /^[A-Za-z]{1,40}$/.test(String(e?.name || '')) ? String(e.name) : 'SDKError',
        code: Number.isSafeInteger(Number(e?.errCode ?? e?.code)) ? Number(e.errCode ?? e.code) : null,
      })
      const error = new Error('聊天登录未完成，请重新登录')
      const code = Number(e?.errCode ?? e?.code)
      if (Number.isSafeInteger(code)) error.errCode = code
      throw error
    }
  }

  try {
    await confirmSDKOwner(userID, assertCurrent)
    assertCurrent()
  } catch (error) {
    sync.cancel()
    throw new Error('聊天账号校验未完成，请重新登录')
  }

  _currentUserID = userID
  _sessionReady = true
  ownerVerified()
  if (repeated) {
    // Repeat means only "some account is logged in". It is usable only after
    // the SDK's actual owner and this attempt's lifetime have been verified.
    sync.cancel()
    return
  }
  if (!waitForSync && !requireSync) {
    // Notification cold starts only need an authenticated SDK session before
    // opening the target page. Keep applying the server snapshot in the
    // background instead of holding navigation behind the sync timeout.
    void sync.promise.then((result) => {
      if (result.status !== 'finished') {
        console.warn(`[IMSDK] Background sync ${result.status}; continuing with cached data`)
      }
    })
    return
  }
  const result = await sync.promise
  try { assertCurrent() } catch (error) {
    _sessionReady = false
    throw error
  }
  if (result.status === 'finished') return
  if (!requireSync) {
    console.warn(`[IMSDK] Sync ${result.status}; continuing with cached data`)
    return
  }
  _sessionReady = false
  throw result.error instanceof Error
    ? result.error
    : new Error(`[IMSDK] Required message sync ${result.status}`)
}

/**
 * 登出 IM SDK
 */
export async function logoutSDK() {
  ++_sessionEpoch
  ++_logoutInProgress
  _sessionReady = false
  _ownerVerification?.settle(false)
  _ownerVerification = null
  for (const waiter of [..._syncWaiters]) waiter.settle({ status: 'cancelled' })
  try {
    realtime.close()
    await IMSDK.logout()
    _currentUserID = null
    return true
  } catch (e) {
    // Keep the previous owner for recovery, but never reopen sending or log a
    // raw provider exception. Some callers intentionally do not await logout.
    console.warn('[IMSDK] Logout failed; session remains unavailable')
    return false
  } finally {
    --_logoutInProgress
  }
}

/**
 * 获取登录状态
 * @returns {number} 1-已登出 2-登录中 3-已登录
 */
export async function getLoginStatus() {
  try {
    const response = await IMSDK.getLoginStatus()
    return Number(response?.data ?? response ?? 1)
  } catch {
    return 1
  }
}

/**
 * Re-establish the SDK session after H5 resumes or the browser comes online.
 * Calls are serialized because several browser lifecycle events often fire
 * together (pageshow, visibilitychange and online).
 */
export async function recoverIMConnection({ force = false, resetSession = false } = {}) {
  if (_recoveryPromise) return _recoveryPromise
  _recoveryPromise = (async () => {
    if (resetSession) return reloginForRecovery()
    const status = await getLoginStatus()
    if (status === 3) {
      if (!force) return true
      // #ifndef H5
      // The bundled native OpenIM plugin does not expose forceReconnect.
      // Returning from an album/camera/file picker is also not evidence of a
      // broken connection, so keep the active native session untouched.
      return true
      // #endif
      // #ifdef H5
      const sync = waitForSyncResult()
      try {
        await IMSDK.forceReconnect()
      } catch (error) {
        sync.cancel()
        console.warn('[IMSDK] Force reconnect failed; rebuilding the session:', error)
        return reloginForRecovery()
      }
      const result = await sync.promise
      if (result.status === 'finished') return true
      console.warn(`[IMSDK] Reconnect sync ${result.status}; rebuilding the session`)
      return reloginForRecovery()
      // #endif
    }
    if (status === 2) {
      const sync = waitForSyncResult()
      const result = await sync.promise
      if (result.status === 'finished') return true
    }
    return reloginForRecovery()
  })().finally(() => {
    _recoveryPromise = null
  })
  return _recoveryPromise
}

async function reloginForRecovery() {
  if (!isLoggedIn()) return false
  const userID = getIMUserID()
  const token = getIMToken()
  if (!userID || !token) return false
  await logoutSDK()
  await loginSDK(userID, token, { requireSync: true })
  return true
}

// ========== 用户相关 ==========
export async function getUsersInfo(userIDs) {
  return await IMSDK.getUsersInfo(userIDs)
}

export async function getSelfUserInfo() {
  return await IMSDK.getSelfUserInfo()
}

export async function getLoginUserID() {
  let data = await IMSDK.getSelfUserInfo()
  return data.data.userID
}

export function getLoginUserIDSync() {
  return _currentUserID
}

// Storage can say that an account is logged in before the native SDK has
// completed its cold-start login. Callers that would enter native OpenIM must
// use this in-memory gate instead of relying on persisted credentials alone.
export function isIMSessionReady() {
  return _sessionReady
}

export function setCurrentUserID(userID) {
  _currentUserID = userID
}

// ========== 好友相关 ==========
export async function addFriend(params) {
  return await IMSDK.addFriend(params)
}

export async function checkFriend(userIDs) {
  return await IMSDK.checkFriend(userIDs)
}

export async function deleteFriend(userID) {
  return await IMSDK.deleteFriend(userID)
}

export async function addBlack(params) {
  return await IMSDK.addBlack(params)
}

export async function removeBlack(userID) {
  return await IMSDK.removeBlack(userID)
}

export async function getOneConversation(params) {
  return await IMSDK.getOneConversation(params)
}

export async function markConversationMessageAsRead(conversationID) {
  try {
    return await IMSDK.markConversationMessageAsRead(conversationID)
  } catch (e) {
    if (e?.errCode !== 10002) {
      throw e
    }
  }
}

export async function getFriendList() {
  return await IMSDK.getFriendListPage({ offset: 0, count: 999 })
}

export async function getBlackList() {
  return await IMSDK.getBlackList({ offset: 0, count: 999 })
}

export async function getJoinedGroupList() {
  return await IMSDK.getJoinedGroupListPage({ offset: 0, count: 999 })
}

export async function getFriendApplicationListAsRecipient() {
  return await IMSDK.getFriendApplicationListAsRecipient({ offset: 0, count: 999 })
}

export async function getFriendApplicationListAsApplicant() {
  return await IMSDK.getFriendApplicationListAsApplicant({ offset: 0, count: 999 })
}

export async function getGroupApplicationListAsRecipient() {
  return await IMSDK.getGroupApplicationListAsRecipient({ offset: 0, count: 999 })
}

export async function getGroupApplicationListAsApplicant() {
  return await IMSDK.getGroupApplicationListAsApplicant({ offset: 0, count: 999 })
}

export async function acceptFriendApplication(params) {
  return await IMSDK.acceptFriendApplication(params)
}

export async function refuseFriendApplication(params) {
  return await IMSDK.refuseFriendApplication(params)
}

export async function joinGroup(params) {
  return await IMSDK.joinGroup(params)
}

export async function acceptGroupApplication(params) {
  return await IMSDK.acceptGroupApplication(params)
}

export async function refuseGroupApplication(params) {
  return await IMSDK.refuseGroupApplication(params)
}

// ========== 消息相关 ==========
export async function createTextMessage(text) {
  const res = await IMSDK.createTextMessage(text)
  return res?.data || res
}

export async function createTextAtMessage(params) {
  const res = await IMSDK.createTextAtMessage(params)
  return res?.data || res
}

export async function getAtAllTag() {
  if (typeof IMSDK.getAtAllTag !== 'function') return 'AtAllTag'
  const res = await IMSDK.getAtAllTag()
  let value = res?.data ?? res
  for (let depth = 0; depth < 2 && typeof value === 'string'; depth += 1) {
    const text = value.trim()
    if (!text.startsWith('{') && !text.startsWith('[') && !text.startsWith('"')) break
    try {
      const parsed = JSON.parse(text)
      value = parsed?.data ?? parsed
    } catch {
      break
    }
  }
  return typeof value === 'string' && value.trim() ? value.trim() : 'AtAllTag'
}

export async function createImageMessage(path, metadata = {}) {
  // #ifndef H5
  const nativeResult = await IMSDK.createImageMessageFromFullPath(path)
  return nativeResult?.data || nativeResult
  // #endif
  // #ifdef H5
  const file = await resolveBrowserFile(path, metadata.file, {
    name: metadata.name,
    type: metadata.type,
    fallbackName: `${createMediaUUID('image')}.jpg`,
  })
  const sourcePath = typeof path === 'string' && path ? path : URL.createObjectURL(file)
  const dimensions = await readBrowserImageDimensions(sourcePath, metadata)
  const pictureUUID = createMediaUUID('image')
  const picInfo = {
    uuid: pictureUUID,
    type: getFileExtension(file.name, file.type, 'jpg'),
    url: sourcePath,
    width: dimensions.width,
    height: dimensions.height,
    size: file.size,
  }
  const result = await IMSDK.createImageMessageByFile({
    sourcePath,
    sourcePicture: { ...picInfo },
    bigPicture: { ...picInfo },
    snapshotPicture: { ...picInfo },
    file,
  })
  return result?.data || result
  // #endif
}

export async function createSoundMessage(file, duration = 0) {
  // #ifndef H5
  const soundPath = typeof file === 'string' ? file : file?.path || file?.tempFilePath || ''
  if (!soundPath) throw new Error('录音文件路径不可用')
  const nativeResult = await IMSDK.createSoundMessageFromFullPath({
    soundPath,
    duration: Math.max(1, Math.round(duration)),
  })
  return nativeResult?.data || nativeResult
  // #endif
  // #ifdef H5
  const sourcePath = URL.createObjectURL(file)
  const result = await IMSDK.createSoundMessageByFile({
    uuid: createMediaUUID('audio'),
    soundPath: sourcePath,
    sourceUrl: '',
    dataSize: file.size,
    duration: Math.max(1, Math.round(duration)),
    soundType: file.type || 'audio/webm',
    file,
  })
  return result?.data || result
  // #endif
}

export async function createVideoMessage(path, metadata = {}) {
  // #ifndef H5
  const prepared = await prepareNativeVideoForOpenIM(path, metadata)
  let snapshotPath = prepared.snapshotPath || metadata.snapshotPath || ''
  if (!snapshotPath) snapshotPath = await createNativeVideoSnapshot(prepared.videoPath)
  const nativeResult = await IMSDK.createVideoMessageFromFullPath({
    videoPath: prepared.videoPath,
    videoType: getFileExtension(metadata.name || prepared.videoPath, metadata.type || '', 'mp4'),
    duration: Math.max(1, Math.round(metadata.duration || 1)),
    snapshotPath,
  })
  return nativeResult?.data || nativeResult
  // #endif
  // #ifdef H5
  const videoFile = await resolveBrowserFile(path, metadata.file, {
    name: metadata.name,
    type: metadata.type,
    fallbackName: `${createMediaUUID('video')}.mp4`,
  })
  const videoPath = typeof path === 'string' && path ? path : URL.createObjectURL(videoFile)
  const snapshot = await createVideoSnapshot(videoFile, metadata)
  const result = await IMSDK.createVideoMessageByFile({
    videoPath,
    duration: Math.max(1, Math.round(metadata.duration || snapshot.duration || 1)),
    videoType: getFileExtension(videoFile.name, videoFile.type, 'mp4'),
    snapshotPath: snapshot.url,
    videoUUID: createMediaUUID('video'),
    videoUrl: '',
    videoSize: videoFile.size,
    snapshotUUID: createMediaUUID('snapshot'),
    snapshotSize: snapshot.file.size,
    snapshotUrl: '',
    snapshotWidth: snapshot.width,
    snapshotHeight: snapshot.height,
    snapShotType: getFileExtension(snapshot.file.name, snapshot.file.type, 'jpg'),
    videoFile,
    snapshotFile: snapshot.file,
  })
  return result?.data || result
  // #endif
}

export async function createFileMessage(file, path = '') {
  // #ifndef H5
  const filePath = path || file?.path || file?.tempFilePath || ''
  if (!filePath) throw new Error('文件路径不可用')
  const nativeResult = await IMSDK.createFileMessageFromFullPath({
    filePath,
    fileName: file?.name || filePath.split('/').pop() || '文件',
  })
  return nativeResult?.data || nativeResult
  // #endif
  // #ifdef H5
  const actualFile = await resolveBrowserFile(path, file, {
    name: file?.name,
    type: file?.type,
    fallbackName: `${createMediaUUID('file')}.bin`,
  })
  const result = await IMSDK.createFileMessageByFile({
    filePath: path || URL.createObjectURL(actualFile),
    fileName: actualFile.name,
    uuid: createMediaUUID('file'),
    sourceUrl: '',
    fileSize: actualFile.size,
    fileType: actualFile.type || 'application/octet-stream',
    file: actualFile,
  })
  return result?.data || result
  // #endif
}

function createMediaUUID(prefix) {
  const random = typeof crypto !== 'undefined' && crypto.randomUUID
    ? crypto.randomUUID()
    : `${Date.now()}_${Math.random().toString(36).slice(2, 10)}`
  return `${prefix}_${random}`
}

function getFileExtension(name, type, fallback) {
  const fromName = String(name).split('.').pop()
  if (fromName && fromName !== name) return fromName.toLowerCase()
  const fromType = String(type).split('/').pop()?.split(';')[0]
  return fromType || fallback
}

async function resolveBrowserFile(path, candidate, options = {}) {
  if (typeof File !== 'undefined' && candidate instanceof File) return candidate

  if (typeof Blob !== 'undefined' && candidate instanceof Blob) {
    return new File(
      [candidate],
      options.name || options.fallbackName || `${createMediaUUID('file')}.bin`,
      { type: options.type || candidate.type || 'application/octet-stream' },
    )
  }

  if (!path || typeof fetch !== 'function') throw new Error('浏览器文件不可用')
  const response = await fetch(path)
  if (!response.ok) throw new Error(`读取浏览器文件失败：HTTP ${response.status}`)
  const blob = await response.blob()
  return new File(
    [blob],
    options.name || options.fallbackName || `${createMediaUUID('file')}.bin`,
    { type: options.type || blob.type || 'application/octet-stream' },
  )
}

function readBrowserImageDimensions(path, metadata = {}) {
  const fallback = {
    width: Math.max(0, Math.round(Number(metadata.width) || 0)),
    height: Math.max(0, Math.round(Number(metadata.height) || 0)),
  }
  if (typeof Image === 'undefined' || !path) return Promise.resolve(fallback)

  return new Promise((resolve) => {
    const image = new Image()
    let settled = false
    const finish = (dimensions = fallback) => {
      if (settled) return
      settled = true
      image.onload = null
      image.onerror = null
      resolve(dimensions)
    }
    const timeout = setTimeout(() => finish(), 3000)
    image.onload = () => {
      clearTimeout(timeout)
      finish({
        width: image.naturalWidth || fallback.width,
        height: image.naturalHeight || fallback.height,
      })
    }
    image.onerror = () => {
      clearTimeout(timeout)
      finish()
    }
    image.src = path
  })
}

function createVideoSnapshot(videoFile, metadata = {}) {
  if (typeof document === 'undefined') return Promise.resolve(createFallbackSnapshot(metadata))
  return new Promise((resolve) => {
    const video = document.createElement('video')
    const url = URL.createObjectURL(videoFile)
    video.preload = 'metadata'
    video.muted = true
    video.playsInline = true
    video.src = url

    const finish = (snapshot) => {
      URL.revokeObjectURL(url)
      resolve(snapshot)
    }
    const fallback = () => finish(createFallbackSnapshot(metadata))

    video.onerror = fallback
    video.onloadeddata = () => {
      try {
        const width = video.videoWidth || Number(metadata.width) || 320
        const height = video.videoHeight || Number(metadata.height) || 240
        const ratio = Math.min(1, 640 / width)
        const canvas = document.createElement('canvas')
        canvas.width = Math.max(1, Math.round(width * ratio))
        canvas.height = Math.max(1, Math.round(height * ratio))
        canvas.getContext('2d').drawImage(video, 0, 0, canvas.width, canvas.height)
        canvas.toBlob((blob) => {
          if (!blob) return fallback()
          const file = new File([blob], `${createMediaUUID('snapshot')}.jpg`, { type: 'image/jpeg' })
          finish({
            file,
            url: URL.createObjectURL(file),
            width: canvas.width,
            height: canvas.height,
            duration: Number(video.duration) || Number(metadata.duration) || 1,
          })
        }, 'image/jpeg', 0.82)
      } catch (error) {
        fallback()
      }
    }
  })
}

function createFallbackSnapshot(metadata = {}) {
  const binary = atob('/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAP//////////////////////////////////////////////////////////////////////////////////////2wBDAf//////////////////////////////////////////////////////////////////////////////////////wAARCAABAAEDASIAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAX/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIQAxAAAAEf/8QAFBABAAAAAAAAAAAAAAAAAAAAAP/aAAgBAQABBQJ//8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAgBAwEBPwF//8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAgBAgEBPwF//8QAFBABAAAAAAAAAAAAAAAAAAAAAP/aAAgBAQAGPwJ//8QAFBABAAAAAAAAAAAAAAAAAAAAAP/aAAgBAQABPyF//9oADAMBAAIAAwAAABB//8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAgBAwEBPxB//8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAgBAgEBPxB//8QAFBABAAAAAAAAAAAAAAAAAAAAAP/aAAgBAQABPxB//9k=')
  const bytes = Uint8Array.from(binary, (char) => char.charCodeAt(0))
  const file = new File([bytes], `${createMediaUUID('snapshot')}.jpg`, { type: 'image/jpeg' })
  return {
    file,
    url: URL.createObjectURL(file),
    width: Number(metadata.width) || 1,
    height: Number(metadata.height) || 1,
    duration: Number(metadata.duration) || 1,
  }
}

export async function sendMessage(params) {
  const owner = String(getIMUserID() || '')
  if (!_sessionReady || !owner || owner !== String(_currentUserID || '')
    || (params?.message?.sendID && String(params.message.sendID) !== owner)) {
    throw new Error('聊天账号尚未就绪，请重新登录后发送')
  }
  const res = await IMSDK.sendMessage(params)
  return res?.data || res
}

export async function createCustomMessage(data, extension, description) {
  const res = await IMSDK.createCustomMessage({ data, extension, description })
  return res?.data || res
}

export async function createFaceMessage(index, data) {
  const res = await IMSDK.createFaceMessage({ index, data })
  return res?.data || res
}

export async function createQuoteMessage(text, quotedMessage) {
  const res = await IMSDK.createQuoteMessage({
    text,
    message: typeof quotedMessage === 'string' ? quotedMessage : JSON.stringify(quotedMessage),
  })
  return res?.data || res
}

export async function createForwardMessage(message) {
  const res = await IMSDK.createForwardMessage(message)
  return res?.data || res
}

export async function deleteConversationAndDeleteAllMsg(conversationID) {
  return await IMSDK.deleteConversationAndDeleteAllMsg(conversationID)
}

export async function getSpecifiedGroupsInfo(groupIDList) {
  return await IMSDK.getSpecifiedGroupsInfo(groupIDList)
}

export async function changeGroupMute(params) {
  return await IMSDK.changeGroupMute(params)
}

export async function inviteUserToGroup(params) {
  return await IMSDK.inviteUserToGroup(params)
}

export async function transferGroupOwner(params) {
  return await IMSDK.transferGroupOwner(params)
}

export async function setGroupInfo(params) {
  return await IMSDK.setGroupInfo(params)
}

export async function getGroupMemberList(params) {
  return await IMSDK.getGroupMemberList(params)
}

export async function kickGroupMember(params) {
  return await IMSDK.kickGroupMember(params)
}

export async function setGroupMemberInfo(params) {
  return await IMSDK.setGroupMemberInfo(params)
}

export async function searchLocalMessages(params) {
  try {
    if (typeof IMSDK.searchLocalMessages === 'function') {
      return await IMSDK.searchLocalMessages(params)
    }
  } catch (error) {
    console.warn('[IMSDK] Native local message search unavailable; using history fallback:', error)
  }
  return fallbackSearchLocalMessages(params)
}

async function fallbackSearchLocalMessages(params = {}) {
  const conversationID = String(params.conversationID || '')
  const keywords = (params.keywordList || [])
    .map((value) => String(value || '').trim().toLocaleLowerCase())
    .filter(Boolean)
  if (!conversationID || keywords.length === 0) return { data: [] }

  const matches = []
  let startClientMsgID = ''
  let scanned = 0
  while (scanned < 2000) {
    const response = await IMSDK.getAdvancedHistoryMessageList({
      conversationID,
      startClientMsgID,
      count: 100,
      lastMinSeq: 0,
    })
    const payload = response?.data?.data || response?.data || response || {}
    const messages = Array.isArray(payload.messageList) ? payload.messageList : []
    messages.forEach((message) => {
      const searchable = localMessageSearchText(message).toLocaleLowerCase()
      const matchAll = Number(params.keywordListMatchType || 0) === 1
      const matched = matchAll
        ? keywords.every((keyword) => searchable.includes(keyword))
        : keywords.some((keyword) => searchable.includes(keyword))
      if (matched) matches.push(message)
    })
    scanned += messages.length
    if (payload.isEnd || messages.length === 0) break
    const nextCursor = messages[0]?.clientMsgID
    if (!nextCursor || nextCursor === startClientMsgID) break
    startClientMsgID = nextCursor
  }

  matches.sort((left, right) => Number(right.sendTime || 0) - Number(left.sendTime || 0))
  const count = Math.max(1, Number(params.count || 50))
  const pageIndex = Math.max(1, Number(params.pageIndex || 1))
  const pageMessages = matches.slice((pageIndex - 1) * count, pageIndex * count)
  return {
    data: pageMessages.length > 0
      ? [{ conversationID, messageCount: matches.length, messageList: pageMessages }]
      : [],
  }
}

function localMessageSearchText(message) {
  const values = [
    message?.textElem?.content?.text,
    message?.textElem?.content,
    message?.atTextElem?.text,
    message?.quoteElem?.text,
    message?.quoteElem?.quoteMessage?.textElem?.content,
    message?.fileElem?.fileName,
    message?.senderNickname,
  ]
  return values.map((value) => typeof value === 'string' ? value : '').filter(Boolean).join(' ')
}

export async function setConversation(params) {
  return await IMSDK.setConversation(params)
}

export async function clearConversationAndDeleteAllMsg(conversationID) {
  // #ifdef H5
  const owner = getIMUserID(), session = getAuthSessionID()
  await config.initializeRuntimeOrigin()
  if (owner !== getIMUserID() || session !== getAuthSessionID()) throw new Error('登录状态已改变，请重新进入聊天')
  return historyClear.clear(conversationID)
  // #endif
  // #ifndef H5
  return await IMSDK.clearConversationAndDeleteAllMsg({ conversationID })
  // #endif
}

// #ifdef H5
const historyClearIdentity = () => ({ owner: getIMUserID(), sdkOwner: getLoginUserIDSync(), session: getAuthSessionID(), origin: config.getApiUrl(), token: getIMToken(), ready: isIMSessionReady() })
const historyClear = createConversationHistoryClear({ sdk: IMSDK, sdkVersion: openIMPackage.version,
  identity: historyClearIdentity, operationID: uuidv4,
  confirmedMessageIDs: collectHistoryClearSnapshot,
  post: createHistoryClearPost({ request: options => uni.request(options), identity: historyClearIdentity }),
})
// #endif
export function getConversationHistoryClearBoundary(conversationID) {
  // #ifdef H5
  return historyClear.boundary(conversationID)
  // #endif
  // #ifndef H5
  return 0
  // #endif
}
export function getConversationHistoryClearedIDs(conversationID) {
  // #ifdef H5
  return historyClear.clearedMessageIDs(conversationID)
  // #endif
  // #ifndef H5
  return []
  // #endif
}

export async function quitGroup(groupID) {
  if (typeof groupID !== 'string' || !groupID.trim()) throw new Error('群聊信息不完整，请重新进入群聊')
  // H5 SDK takes the ID directly. The native bridge also normalizes this
  // string form; passing an object nests groupID inside the browser payload.
  return await IMSDK.quitGroup(groupID)
}

export async function setSelfInfo(params) {
  return await IMSDK.setSelfInfo(params)
}

export async function revokeMessage(params) {
  return await IMSDK.revokeMessage(params)
}

export async function deleteMessage(params) {
  return await IMSDK.deleteMessage(params)
}

export { IMSDK, IMEvents }
