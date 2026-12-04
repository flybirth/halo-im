import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const read = (file) => readFileSync(path.join(root, file), 'utf8')
const page = read('pages/call/index.vue')
const store = read('store/call.js')
const android = read('uni_modules/Linkx-TRTC/utssdk/app-android/session.uts')
const ios = read('uni_modules/Linkx-TRTC/utssdk/app-ios/session.uts')

const restoreLayer = store.match(/function restoreNativeVideoLayer\(\)[\s\S]*?\n  \}/)?.[0] || ''
const openCallPage = store.match(/function openCallPage\(\)[\s\S]*?\n  \}/)?.[0] || ''
const ensureActiveCallPage = store.match(/function ensureActiveCallPage\(\)[\s\S]*?\n  \}/)?.[0] || ''
assert.match(restoreLayer, /nativeVideoSurfaceReady\.value = false[\s\S]*?sync-page-stack[\s\S]*?setNativeTRTCVideoMinimized\(false\)[\s\S]*?mountNativeTRTCVideo\(\)/, 'restore must invalidate the stale surface and remount native video on the new call page')
assert.match(page, /onMounted\(async[\s\S]*?nextTick\(\)[\s\S]*?restoreNativeVideoLayer/, 'the new call page must restore native video only after its view is mounted')
assert.match(android, /setVideoLayoutMinimizedOnUIThread[\s\S]*?mountVideoLayoutOnUIThread\(\)[\s\S]*?startRemoteVideoIfReady/, 'Android restore must remount the layout and restart remote rendering')
assert.match(android, /videoRenderRebindPending = true[\s\S]*?mountVideoLayoutOnUIThread\(\)/, 'Android restore must mark the reused TRTC views for rebinding before remount')
assert.match(android, /if \(this\.videoRenderRebindPending\)[\s\S]*?stopRemoteView[\s\S]*?stopLocalPreview[\s\S]*?remoteViewUserID = ""[\s\S]*?localPreviewStarted = false[\s\S]*?startLocalVideoIfReady\(\)[\s\S]*?startRemoteVideoIfReady\(\)/, 'Android must restart local and remote render targets after the minimized view is reparented')
assert.match(android, /const topWebView = this\.findTopVisibleWebView\(root\)[\s\S]*?topWebView\.setBackgroundColor\(Color\.TRANSPARENT\)[\s\S]*?host\.addView\(container, insertionIndex/, 'Android must make the restored native WebView backing transparent before exposing the healthy TRTC renderer below it')
assert.match(ios, /setVideoLayoutMinimized[\s\S]*?ensureVideoLayout\(\)[\s\S]*?startRemoteVideoIfReady/, 'iOS restore must rebuild layout and restart remote rendering')
assert.match(page, /call-minimize-icon[\s\S]*?call-minimize-copy[\s\S]*?收起通话/, 'the shared minimize control must use a designed icon and consistent copy')
assert.doesNotMatch(page, /call-minimize-glyph[^>]*>[−-]</, 'the minimize control must not use a raw minus glyph')
assert.match(page, /\.call-minimize-button[\s\S]*?var\(--linkx-font-sans\)/, 'the minimize control must use LINKX typography tokens')
assert.match(page, /html\.native-trtc-active[\s\S]*?uni-page-body[\s\S]*?background:\s*transparent\s*!important/, 'the active native call must clear the global LINKX page-shell background that otherwise covers restored TRTC frames')
assert.match(openCallPage, /isMinimized\.value \|\| minimizeNavigationPending/, 'background recovery must not reopen a deliberately minimized call route')
assert.match(ensureActiveCallPage, /isMinimized\.value \|\| minimizeNavigationPending/, 'status polling must preserve an active minimized call')

console.log('Call minimize/restore contract: PASS')
