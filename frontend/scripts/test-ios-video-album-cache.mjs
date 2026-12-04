import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const chat = readFileSync(path.join(root, 'pages/conversation/chat/index.vue'), 'utf8')
const cache = readFileSync(path.join(root, 'utils/attachmentCache.js'), 'utf8')

assert.match(chat, /if \(isIOSApp && isRemoteAttachmentURL\(resolvedRemoteUrl\)\)/, 'iOS video preview must detect remote history videos')
assert.match(chat, /const cachedPath = await ensurePersistentAttachment\('video', remoteUrl, videoFileName\(msg, resolvedRemoteUrl\)\)/, 'iOS video preview must await the persistent video cache')
assert.match(chat, /url = cachedPath/, 'iOS video preview must use the current-installation cached file')
assert.match(chat, /await warmHistoricalVideoCache\(msgList\)/, 'initial history loading must wait for historical video caches')
assert.match(chat, /await warmHistoricalVideoCache\(data\?\.messageList \|\| \[\]\)/, 'older history loading must wait for historical video caches')
assert.match(chat, /const isIOSApp = isIOSVideoRuntime\(\)/, 'video album saving must identify iOS explicitly')
assert.match(chat, /function warmHistoricalVideoCache\(messages\)/, 'historical video cache warming must be explicit')
assert.match(chat, /ensurePersistentAttachment\('video', remoteUrl, videoFileName\(msg, resolvedRemoteUrl\)\)/, 'historical videos must enter the persistent cache')
assert.match(chat, /ensurePersistentAttachment\('video-poster', posterUrl, 'video-poster\.jpg'\)/, 'historical video posters must enter the persistent cache')
assert.match(chat, /function warmHistoricalVideoMessage\(msg\)/, 'historical video cache jobs must validate each message')
assert.match(chat, /createNativeVideoSnapshot\(videoPath\)/, 'historical video first frames must come from the cached video')
assert.match(chat, /const cachedPath = await ensurePersistentAttachment\('video', remoteURL, videoFileName\(msg, remoteURL\)\)/, 'iOS history saves must await the history cache task')
assert.match(chat, /filePath = cachedPath && isLocalFileURL\(cachedPath\)[\s\S]*?await downloadVideoForAlbum\(remoteURL, msg\)/, 'iOS history saves must fall back to a direct download')
assert.match(chat, /function downloadVideoForAlbum\(url, msg\)/, 'video album saving must have a direct remote download path')
assert.match(chat, /albumPath = await cacheLocalAttachment\(\{[\s\S]*?kind: 'video'[\s\S]*?localPath: temporaryPath/, 'fresh iOS downloads must rebuild the shared video cache before saving')
assert.match(chat, /function videoFileName\(msg, remoteURL = ''\)/, 'iOS video saves must provide a real video extension')
assert.match(chat, /albumPath = await cacheLocalAttachment[\s\S]*?\}\s*catch \(error\)/, 'cache failures must fall back without blocking iOS album saving')
assert.match(chat, /function persistVideoForAlbum\(filePath\)/, 'iOS history videos must be copied to a persistent UniApp file before saving')
assert.match(chat, /filePath = await persistVideoForAlbum\(filePath\)/, 'iOS history saves must use the persistent file path')
assert.match(chat, /function saveVideoFileToPhotos\(filePath, isIOSApp\)/, 'album saving must retry compatible iOS path formats')
assert.match(chat, /normalizeNativeMediaPath\(filePath\)/, 'iOS album saving must normalize private app paths')
assert.ok(
  chat.includes("plus.io.convertLocalFileSystemURL(path.replace(/^\\//, ''))"),
  'iOS private paths must become absolute before saving',
)
assert.match(cache, /plus\.io\.PRIVATE_DOC/, 'the shared attachment cache must use the app private writable directory')
assert.match(cache, /linkx-im-attachment-cache/, 'the shared attachment cache must use one common app cache root')
assert.match(cache, /const expectedExtension = fileName \? resolveFileExtension\(fileName, kind\) : ''/, 'cached media must validate its requested extension')
assert.match(cache, /resolveFileExtension\(existing\.path, kind\) === expectedExtension/, 'stale cached video paths must not be reused')
assert.match(cache, /function getFileMetadata\(path\)/, 'cached media must validate the actual local file')
assert.match(cache, /Number\(file\.size \|\| 0\) <= 0/, 'empty cached media files must be rejected')

console.log('iOS video album cache contract: PASS')
