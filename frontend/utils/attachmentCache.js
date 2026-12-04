const CACHE_ROOT_DIRECTORY = 'linkx-im-attachment-cache'
const CACHE_INDEX_STORAGE_KEY = 'LinkxAttachmentCacheIndexV1'
const CACHE_INDEX_VERSION = 1
const CACHE_MAX_BYTES = 512 * 1024 * 1024
const CACHE_ACCESS_WRITE_INTERVAL = 60 * 1000
const REMOTE_CACHE_CONCURRENCY = 3

const pendingCaches = new Map()
const remoteCacheQueue = []
let activeRemoteCaches = 0
let cacheIndex = null

export function isRemoteAttachmentURL(value) {
  return /^https?:\/\//i.test(String(value || ''))
}

export async function getCachedAttachmentPath({ kind, remoteUrl, fileName = '' }) {
  if (!isAppFileSystemAvailable() || !kind || !isRemoteAttachmentURL(remoteUrl)) return ''
  const index = loadCacheIndex()
  const key = createIndexKey(kind, remoteUrl)
  const item = index.entries[key]
  if (!item?.path) return ''

  const existingFile = await getFileMetadata(item.path)
  if (!existingFile || Number(existingFile.size || 0) <= 0) {
    delete index.entries[key]
    persistCacheIndex()
    await removeFile(item.path)
    return ''
  }

  const expectedExtension = fileName ? resolveFileExtension(fileName, kind) : ''
  if (expectedExtension && resolveFileExtension(item.path, kind) !== expectedExtension) {
    delete index.entries[key]
    persistCacheIndex()
    await removeFile(item.path)
    return ''
  }

  const now = Date.now()
  if (now - Number(item.lastAccess || 0) >= CACHE_ACCESS_WRITE_INTERVAL) {
    item.lastAccess = now
    persistCacheIndex()
  }
  return item.path
}

export async function cacheRemoteAttachment({ kind, remoteUrl, fileName = '' }) {
  if (!isRemoteAttachmentURL(remoteUrl)) return String(remoteUrl || '')
  if (!isAppFileSystemAvailable()) return remoteUrl

  const cachedPath = await getCachedAttachmentPath({ kind, remoteUrl, fileName })
  if (cachedPath) return cachedPath

  const key = createIndexKey(kind, remoteUrl)
  const pendingKey = `remote:${key}`
  if (pendingCaches.has(pendingKey)) return pendingCaches.get(pendingKey)

  const pending = scheduleRemoteCache(() => downloadTemporaryFile(remoteUrl))
    .then((temporaryPath) => cacheLocalAttachment({
      kind,
      localPath: temporaryPath,
      remoteUrl,
      fileName,
    }))
    .finally(() => pendingCaches.delete(pendingKey))
  pendingCaches.set(pendingKey, pending)
  return pending
}

function scheduleRemoteCache(task) {
  return new Promise((resolve, reject) => {
    remoteCacheQueue.push({ task, resolve, reject })
    drainRemoteCacheQueue()
  })
}

function drainRemoteCacheQueue() {
  while (activeRemoteCaches < REMOTE_CACHE_CONCURRENCY && remoteCacheQueue.length > 0) {
    const job = remoteCacheQueue.shift()
    activeRemoteCaches += 1
    Promise.resolve()
      .then(job.task)
      .then(job.resolve, job.reject)
      .finally(() => {
        activeRemoteCaches -= 1
        drainRemoteCacheQueue()
      })
  }
}

export async function cacheLocalAttachment({
  kind,
  localPath,
  remoteUrl = '',
  fileName = '',
  identity = '',
}) {
  if (!localPath) return ''
  if (!isAppFileSystemAvailable()) return localPath

  const cacheIdentity = remoteUrl || identity || localPath
  const key = createIndexKey(kind, cacheIdentity)
  const existing = loadCacheIndex().entries[key]
  const expectedExtension = fileName ? resolveFileExtension(fileName, kind) : ''
  const existingFile = existing?.path ? await getFileMetadata(existing.path) : null
  if (existingFile) {
    if (Number(existingFile?.size || 0) <= 0) {
      delete loadCacheIndex().entries[key]
      persistCacheIndex()
      await removeFile(existing.path)
    } else if (!expectedExtension || resolveFileExtension(existing.path, kind) === expectedExtension) {
      return existing.path
    } else {
      delete loadCacheIndex().entries[key]
      persistCacheIndex()
      await removeFile(existing.path)
    }
  }
  const pendingKey = `local:${key}`
  if (pendingCaches.has(pendingKey)) return pendingCaches.get(pendingKey)

  const pending = copyIntoCache({ kind, localPath, cacheIdentity, fileName })
    .then(async ({ path, size }) => {
      const now = Date.now()
      const index = loadCacheIndex()
      index.entries[key] = {
        scope: currentCacheScope(),
        kind,
        remoteUrl,
        identity: cacheIdentity,
        path,
        size,
        createdAt: now,
        lastAccess: now,
      }
      persistCacheIndex()
      await enforceCacheLimit(path)
      return path
    })
    .finally(() => pendingCaches.delete(pendingKey))
  pendingCaches.set(pendingKey, pending)
  return pending
}

export async function clearAttachmentCache({ currentAccountOnly = true } = {}) {
  if (!isAppFileSystemAvailable()) return
  const index = loadCacheIndex()
  const scope = currentCacheScope()
  const entries = Object.entries(index.entries)
    .filter(([, item]) => !currentAccountOnly || item.scope === scope)

  const paths = [...new Set(entries.map(([, item]) => item.path).filter(Boolean))]
  await Promise.allSettled(paths.map(removeFile))
  entries.forEach(([key]) => delete index.entries[key])
  persistCacheIndex()
}

export function getAttachmentCacheStats({ currentAccountOnly = true } = {}) {
  const scope = currentCacheScope()
  const items = Object.values(loadCacheIndex().entries)
    .filter((item) => !currentAccountOnly || item.scope === scope)
  const files = new Map()
  items.forEach((item) => {
    if (item?.path) files.set(item.path, Math.max(0, Number(item.size || 0)))
  })
  return {
    fileCount: files.size,
    totalBytes: [...files.values()].reduce((total, size) => total + size, 0),
    maxBytes: CACHE_MAX_BYTES,
  }
}

function isAppFileSystemAvailable() {
  return typeof plus !== 'undefined' && Boolean(plus.io)
}

function currentCacheScope() {
  const userID = String(uni.getStorageSync('IMUserID') || 'anonymous')
  return stableHash(userID)
}

function createIndexKey(kind, identity) {
  return `${currentCacheScope()}|${kind}|${String(identity || '')}`
}

function loadCacheIndex() {
  if (cacheIndex) return cacheIndex
  let stored = null
  let invalid = false
  try {
    stored = uni.getStorageSync(CACHE_INDEX_STORAGE_KEY)
    if (typeof stored === 'string') stored = JSON.parse(stored)
  } catch (error) {
    invalid = true
    console.warn('[AttachmentCache] cache index is invalid:', error)
  }
  const valid = stored?.version === CACHE_INDEX_VERSION
    && stored?.entries
    && typeof stored.entries === 'object'
    && !Array.isArray(stored.entries)
  cacheIndex = valid
    ? stored
    : { version: CACHE_INDEX_VERSION, entries: {} }
  // A truncated JSON value can otherwise be parsed and warned on every app
  // launch. Replace it immediately with a clean index. Existing media files
  // are left untouched; future cache writes rebuild valid index entries.
  if (invalid || !valid) {
    try {
      uni.setStorageSync(CACHE_INDEX_STORAGE_KEY, cacheIndex)
    } catch (error) {
      console.warn('[AttachmentCache] failed to reset cache index:', error)
    }
  }
  return cacheIndex
}

function persistCacheIndex() {
  try {
    uni.setStorageSync(CACHE_INDEX_STORAGE_KEY, loadCacheIndex())
  } catch (error) {
    console.warn('[AttachmentCache] failed to persist cache index:', error)
  }
}

async function copyIntoCache({ kind, localPath, cacheIdentity, fileName }) {
  const sourceEntry = await resolveFileEntry(localPath)
  const targetDirectory = await getKindDirectory(kind)
  const extension = resolveFileExtension(fileName || sourceEntry.name || localPath, kind)
  const targetName = `${stableHash(cacheIdentity)}.${extension}`
  const existingEntry = await getFileEntry(targetDirectory, targetName)
  let targetEntry = existingEntry
  if (targetEntry) {
    const existingFile = await readFileMetadata(targetEntry)
    if (!existingFile || Number(existingFile.size || 0) <= 0) {
      await removeFileEntry(targetEntry)
      targetEntry = null
    }
  }
  if (!targetEntry) targetEntry = await copyFileEntry(sourceEntry, targetDirectory, targetName)
  const file = await readFileMetadata(targetEntry)
  if (!file || Number(file.size || 0) <= 0) throw new Error('缓存附件为空')
  return {
    path: entryLocalPath(targetEntry),
    size: Math.max(0, Number(file?.size || 0)),
  }
}

async function getKindDirectory(kind) {
  const fileSystem = await requestPrivateFileSystem()
  const root = await getDirectory(fileSystem.root, CACHE_ROOT_DIRECTORY)
  const accountDirectory = await getDirectory(root, currentCacheScope())
  return getDirectory(accountDirectory, sanitizeDirectoryName(kind))
}

function requestPrivateFileSystem() {
  return new Promise((resolve, reject) => {
    plus.io.requestFileSystem(plus.io.PRIVATE_DOC, resolve, reject)
  })
}

function getDirectory(parent, name) {
  return new Promise((resolve, reject) => {
    parent.getDirectory(name, { create: true }, resolve, reject)
  })
}

function getFileEntry(directory, name) {
  return new Promise((resolve) => {
    directory.getFile(name, { create: false }, resolve, () => resolve(null))
  })
}

function resolveFileEntry(path) {
  return new Promise((resolve, reject) => {
    plus.io.resolveLocalFileSystemURL(normalizeLocalPath(path), resolve, reject)
  })
}

function copyFileEntry(source, directory, name) {
  return new Promise((resolve, reject) => {
    source.copyTo(directory, name, resolve, reject)
  })
}

function removeFileEntry(entry) {
  return new Promise((resolve) => entry.remove(resolve, resolve))
}

function readFileMetadata(entry) {
  return new Promise((resolve, reject) => entry.file(resolve, reject))
}

function fileExists(path) {
  if (!path) return Promise.resolve(false)
  return resolveFileEntry(path).then(() => true, () => false)
}

function getFileMetadata(path) {
  if (!path) return Promise.resolve(null)
  return resolveFileEntry(path)
    .then((entry) => readFileMetadata(entry))
    .catch(() => null)
}

function removeFile(path) {
  if (!path) return Promise.resolve()
  return resolveFileEntry(path)
    .then((entry) => new Promise((resolve) => entry.remove(resolve, resolve)))
    .catch(() => {})
}

function downloadTemporaryFile(url) {
  return new Promise((resolve, reject) => {
    uni.downloadFile({
      url,
      success(result) {
        const statusCode = Number(result.statusCode || 0)
        if (statusCode < 200 || statusCode >= 300 || !result.tempFilePath) {
          reject(new Error(`附件下载失败(${statusCode})`))
          return
        }
        getFileMetadata(result.tempFilePath).then((file) => {
          if (!file || Number(file.size || 0) <= 0) {
            reject(new Error('附件下载结果为空'))
            return
          }
          resolve(result.tempFilePath)
        }, reject)
      },
      fail: reject,
    })
  })
}

async function enforceCacheLimit(protectedPath = '') {
  const index = loadCacheIndex()
  const files = new Map()
  Object.entries(index.entries).forEach(([key, item]) => {
    if (!item?.path) return
    const current = files.get(item.path) || {
      path: item.path,
      size: Math.max(0, Number(item.size || 0)),
      lastAccess: Number(item.lastAccess || item.createdAt || 0),
      keys: [],
    }
    current.keys.push(key)
    current.lastAccess = Math.max(current.lastAccess, Number(item.lastAccess || 0))
    files.set(item.path, current)
  })

  let totalBytes = [...files.values()].reduce((total, item) => total + item.size, 0)
  if (totalBytes <= CACHE_MAX_BYTES) return

  const candidates = [...files.values()]
    .filter((item) => item.path !== protectedPath)
    .sort((left, right) => left.lastAccess - right.lastAccess)
  for (const item of candidates) {
    if (totalBytes <= CACHE_MAX_BYTES) break
    await removeFile(item.path)
    item.keys.forEach((key) => delete index.entries[key])
    totalBytes -= item.size
  }
  persistCacheIndex()
}

function normalizeLocalPath(path) {
  let value = String(path || '')
  if (/^\/?_(?:doc|documents|downloads)\//i.test(value)
    && typeof plus !== 'undefined'
    && typeof plus.io?.convertLocalFileSystemURL === 'function') {
    try {
      value = plus.io.convertLocalFileSystemURL(value.replace(/^\//, '')) || value
    } catch {}
  }
  if (!value.startsWith('file://')) return value
  try {
    return decodeURI(value)
  } catch {
    return value
  }
}

function entryLocalPath(entry) {
  return entry.toLocalURL?.() || entry.fullPath || ''
}

function sanitizeDirectoryName(value) {
  return String(value || 'file').replace(/[^a-z0-9_-]/gi, '_').slice(0, 32) || 'file'
}

function resolveFileExtension(value, kind) {
  const cleanValue = String(value || '').split(/[?#]/)[0]
  const match = cleanValue.match(/\.([a-z0-9]{1,10})$/i)
  if (match) return match[1].toLowerCase()
  const fallbacks = {
    image: 'jpg',
    'video-poster': 'jpg',
    video: 'mp4',
    audio: 'mp3',
    file: 'bin',
  }
  return fallbacks[kind] || 'bin'
}

function stableHash(value) {
  const input = String(value || '')
  let first = 2166136261
  let second = 5381
  for (let index = 0; index < input.length; index += 1) {
    const code = input.charCodeAt(index)
    first ^= code
    first = Math.imul(first, 16777619)
    second = Math.imul(second, 33) ^ code
  }
  return `${(first >>> 0).toString(16).padStart(8, '0')}${(second >>> 0).toString(16).padStart(8, '0')}`
}
