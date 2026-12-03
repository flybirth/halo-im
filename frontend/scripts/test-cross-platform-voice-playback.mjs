import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const frontendRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const chatSource = fs.readFileSync(path.join(frontendRoot, 'pages/conversation/chat/index.vue'), 'utf8')
const cacheSource = fs.readFileSync(path.join(frontendRoot, 'utils/attachmentCache.js'), 'utf8')

assert.match(
  chatSource,
  /manager\.start\(\{[\s\S]*?format:\s*['"]mp3['"][\s\S]*?\}\)/,
  'native Android recording fixture must encode MP3 audio',
)

assert.match(
  chatSource,
  /ensurePersistentAttachment\('audio',\s*url,\s*[^)]+\)/,
  'voice playback must pass an MP3 filename hint when the OpenIM remote URL has no extension',
)

assert.match(
  cacheSource,
  /audio:\s*['"]mp3['"]/,
  'extensionless native voice downloads must retain the Android MP3 container for iOS playback',
)

assert.match(
  cacheSource,
  /expectedExtension[\s\S]*?resolveFileExtension\(item\.path, kind\)\s*!==\s*expectedExtension[\s\S]*?removeFile\(item\.path\)/,
  'legacy M4A-named cache entries must be discarded before retrying the MP3 download',
)

console.log('Cross-platform Android-to-iOS voice playback contract: PASS')
