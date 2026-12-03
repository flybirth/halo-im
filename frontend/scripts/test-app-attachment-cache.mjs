import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const frontendRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const cacheSource = fs.readFileSync(path.join(frontendRoot, 'utils/attachmentCache.js'), 'utf8')
const chatSource = fs.readFileSync(path.join(frontendRoot, 'pages/conversation/chat/index.vue'), 'utf8')
const storageSource = fs.readFileSync(path.join(frontendRoot, 'utils/storage.js'), 'utf8')
const settingsSource = fs.readFileSync(path.join(frontendRoot, 'pages/profile/settings/index.vue'), 'utf8')

assert.match(cacheSource, /plus\.io\.PRIVATE_DOC/, 'APP attachments must live in the private _doc filesystem')
assert.match(cacheSource, /linkx-im-attachment-cache/, 'APP attachments need a dedicated managed cache directory')
assert.match(cacheSource, /currentCacheScope\(\)[\s\S]*IMUserID/, 'attachment cache entries must be isolated by IM account')
assert.match(cacheSource, /source\.copyTo\(/, 'local outgoing attachments must be copied into managed storage')
assert.match(cacheSource, /uni\.downloadFile\(/, 'remote attachments must be downloaded before persistent reuse')
assert.match(cacheSource, /CACHE_MAX_BYTES\s*=\s*512\s*\*\s*1024\s*\*\s*1024/, 'cache must have a bounded capacity')
assert.match(cacheSource, /sort\(\(left, right\) => left\.lastAccess - right\.lastAccess\)/, 'cache eviction must be least-recently-used')
assert.match(cacheSource, /pendingCaches/, 'concurrent downloads must be deduplicated')

assert.match(chatSource, /warmVisibleAttachmentCache\(renderMessageList\.value\)/, 'visible images and video posters must be warmed')
assert.match(chatSource, /ensurePersistentAttachment\('audio'/, 'voice playback must use persistent cache')
assert.match(chatSource, /ensurePersistentAttachment\('video'/, 'video playback must use persistent cache')
assert.match(chatSource, /const remoteUrl = videoRemoteURL\(msg\)[\s\S]*?ensurePersistentAttachment\('video', remoteUrl, videoFileName\(msg, resolvedRemoteUrl\)\)/, 'video playback must use the remote URL as managed-cache source, not a historical sender path')
assert.match(chatSource, /cachedPath && isLocalFileURL\(cachedPath\) && await isExistingLocalFile\(cachedPath\)/, 'iOS cached playback must verify a readable current-installation file')
assert.match(chatSource, /ensurePersistentAttachment\('file'/, 'file opening must use persistent cache')
assert.match(chatSource, /persistSentAttachment\(msg, sentMsg, attachmentSource\)/, 'sent attachments must be indexed after upload')
assert.doesNotMatch(chatSource, /voicePlaybackFileCache/, 'the old page-lifetime voice cache must be removed')

assert.match(storageSource, /ATTACHMENT_CACHE_INDEX/, 'logout cleanup must deliberately preserve the account-scoped cache index')
assert.match(settingsSource, /聊天附件缓存[\s\S]*?attachmentCacheText/, 'APP settings must display attachment cache usage')
assert.match(settingsSource, /await clearAttachmentCache\(\)/, 'APP settings must provide explicit attachment cache cleanup')

console.log('APP attachment cache contract: PASS')
