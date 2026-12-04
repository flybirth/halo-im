import assert from 'node:assert/strict'
import { existsSync, readFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const store = readFileSync(path.join(root, 'store/call.js'), 'utf8')
const page = readFileSync(path.join(root, 'pages/call/index.vue'), 'utf8')
const manifest = readFileSync(path.join(root, 'manifest.json'), 'utf8')
const nativeBridge = readFileSync(path.join(root, 'services/native-trtc.js'), 'utf8')
const nativeCallMini = readFileSync(path.join(root, 'services/native-call-mini.js'), 'utf8')
const androidComponent = readFileSync(path.join(root, 'uni_modules/Linkx-TRTC/utssdk/app-android/index.vue'), 'utf8')
const iosComponent = readFileSync(path.join(root, 'uni_modules/Linkx-TRTC/utssdk/app-ios/index.vue'), 'utf8')
const iosSession = readFileSync(path.join(root, 'uni_modules/Linkx-TRTC/utssdk/app-ios/session.uts'), 'utf8')
const nativeMinimizeBridge = nativeBridge.match(/export function setNativeTRTCVideoMinimized\(minimized\)[\s\S]*?\r?\n\}/)?.[0] || ''
const finishLocallyBlock = store.match(/function finishLocally\([\s\S]*?\r?\n  \}\r?\n\r?\n  function resetState/)?.[0] || ''
const nativeTencentConnectBlock = store.match(/async function connectNativeTencentRoom\([\s\S]*?\r?\n  \}\r?\n\r?\n  async function attachTencentRemoteVideo/)?.[0] || ''
const restoreCallBlock = store.match(/function restoreCall\(\)[\s\S]*?\r?\n  \}/)?.[0] || ''
const minimizeCallBlock = store.match(/function minimizeCall\(\)[\s\S]*?\r?\n  \}/)?.[0] || ''
const nativeCallMiniBlock = nativeCallMini.match(/export function showNativeCallMini\([\s\S]*?export function updateNativeCallMini/)?.[0] || ''

assert.match(page, /lang="renderjs"/, 'App call page must include a renderjs media layer')
assert.match(page, /:change:native-media-command="nativeMedia\.onCommand"/, 'logic and view layers must bind the native media command bridge')
assert.match(page, /defineExpose\(\{[^}]*\bonNativeMediaEvent:\s*forwardNativeMediaEvent\b[^}]*\}\)/, 'renderjs callback must remain exposed alongside desktop close controls after production compilation')
const forwardEvent = page.match(/function forwardNativeMediaEvent\(event\) \{[\s\S]*?\n\}/)?.[0]
assert.ok(forwardEvent, 'Exposed native event handler must exist')
{
  const events = [], remoteVideoReady = { value: false }
  const forward = new Function('callStore', 'remoteVideoReady', 'console', `${forwardEvent}; return forwardNativeMediaEvent`)(
    { handleNativeMediaEvent: (event) => events.push(event) }, remoteVideoReady, { log() {} },
  )
  const ready = { type: 'remote-video', data: { available: true } }
  forward(ready); assert.equal(events[0], ready); assert.equal(remoteVideoReady.value, true)
  forward({ type: 'remote-video', data: { available: false } }); assert.equal(remoteVideoReady.value, false)
  forward({ type: 'room-ready', data: {} }); assert.equal(events.length, 3)
}
assert.match(page, /disposed: false[\s\S]*?beforeDestroy\(\) \{\s*this\.disposed = true[\s\S]*?async onCommand\(command\) \{\s*if \(this\.disposed[\s\S]*?attachLocalTrack\(track[\s\S]*?if \(this\.disposed[\s\S]*?attachRemoteTrack\(track[\s\S]*?if \(this\.disposed/, 'Destroyed RenderJS media instances must stop commands and delayed track work')
assert.match(page, /emit\(type, data = \{\}\) \{\s*if \(this\.disposed\) return false\s*const owner = this\.\$ownerInstance\s*if \(!owner \|\| typeof owner\.callMethod !== 'function'\) return false[\s\S]*?owner\.callMethod\('onNativeMediaEvent'/, 'RenderJS events must guard a missing owner instance before crossing into logic context')
assert.match(page, /export default \{[\s\S]*?methods:\s*\{[\s\S]*?onNativeMediaEvent\(event\)[\s\S]*?handleNativeMediaEvent\(event\)/, 'App renderjs callbacks must also use an Options API method that ownerInstance.callMethod can resolve')
assert.match(page, /room\.on\(RoomEvent\.Connected, emitRoomReady\)[\s\S]*?const connectPromise = room\.connect/, 'App renderjs must acknowledge the SDK connected event without waiting for the connect promise')
assert.match(page, /roomReadyEmitted[\s\S]*?this\.emit\('room-ready'/, 'App renderjs must emit room readiness at most once per media room')
assert.match(page, /const commandID = this\.currentCommandID[\s\S]*?this\.currentCommandID !== commandID/, 'App renderjs must reject stale room events by command identity instead of comparing reactive SDK objects')
assert.doesNotMatch(page, /this\.mediaRoom !== room/, 'App renderjs must not compare a Vue-observed LiveKit room with its original SDK object')
assert.match(page, /const roomConnected = new Promise[\s\S]*?resolveRoomConnected\(\)[\s\S]*?await Promise\.race\(\[connectPromise, roomConnected\]\)/, 'App renderjs must continue media publication when either the Connected event or connect promise settles')
assert.match(page, /await Promise\.race\(\[connectPromise, roomConnected\]\)[\s\S]*?emitRoomReady\(\)[\s\S]*?setMicrophoneEnabled/, 'App renderjs must retain an idempotent readiness fallback before device publication')
assert.match(page, /const microphonePromise[\s\S]*?this\.enableMicrophone\(room\)[\s\S]*?const cameraPromise[\s\S]*?this\.enableCamera\(room\)[\s\S]*?Promise\.all\(\[microphonePromise, cameraPromise\]\)/, 'App microphone and camera startup must run independently')
assert.match(page, /async enableCamera\(room\)[\s\S]*?setCameraEnabled\(true[\s\S]*?videoTrackPublications[\s\S]*?摄像头未生成可发布的视频轨道/, 'App camera startup must verify that a local video track was published')
assert.match(page, /findVideoElement\(id\)[\s\S]*?document\.createElement\('video'\)[\s\S]*?container\.appendChild\(element\)/, 'App renderjs must create video elements before attaching local and remote tracks')
assert.match(page, /element\.dataset\.livekitCallMedia = id/, 'App-created video elements must be marked for deterministic cleanup')
assert.doesNotMatch(page, /class="video-placeholder"/, 'connected App video must not be covered by a full-screen placeholder')
assert.match(page, /this\.emit\('media-state'[\s\S]*?microphoneEnabled:[\s\S]*?cameraEnabled:/, 'App renderjs must report final local media publication state separately')
assert.match(page, /command\.action === 'disconnect'[\s\S]*?restoreNativeVideoPageStack\(\)[\s\S]*?disconnectRoom\(\)/, 'App disconnect must restore covered pages before the call page is destroyed')
assert.match(page, /native-video-stack-active[\s\S]*?Boolean\(room\)/, 'App must not cover the chat page before an accepted native video room exists')
assert.match(page, /!callPage\.classList\.contains\('native-video-stack-active'\)[\s\S]*?restoreNativeVideoPageStack/, 'App page-stack sync must restore chat visibility while video is still dialing')
assert.match(store, /sendNativeMediaCommand\('sync-page-stack'\)[\s\S]*?if \(room\.value\) \{[\s\S]*?mountNativeTRTCVideo\(\)[\s\S]*?\}/, 'native video must mount only after an accepted room exists')
assert.match(store, /type === 'media-error'[\s\S]*?scope === 'camera'/, 'App media startup errors must identify camera failures without dropping the room')
assert.match(store, /let cameraDisabledByUser = false/, 'camera preference must distinguish user action from provider startup failure')
assert.match(store, /if \(isVideo\.value && !cameraDisabledByUser\) cameraEnabled\.value = true[\s\S]*?connectRoom\(\{ reconnect: false, session \}\)/, 'Tencent-to-CN2 failover must start video unless the user explicitly disabled it')
assert.match(page, /new Room\(/, 'renderjs media layer must create a LiveKit room')
assert.match(page, /setMicrophoneEnabled/, 'renderjs media layer must publish and control microphone audio')
assert.match(page, /setCameraEnabled/, 'renderjs media layer must publish and control camera video')
assert.match(page, /Track\.Kind\.Audio/, 'renderjs media layer must attach remote audio')
assert.match(page, /Track\.Kind\.Video/, 'renderjs media layer must attach remote video')
assert.match(store, /requestNativeCallPermissions/, 'App calls must request runtime microphone and camera permissions')
assert.match(store, /bindNativeTRTCEvents\(\(eventName, data = \{\}\) => \{/, 'App call state must subscribe through the persistent native TRTC event bridge')
assert.doesNotMatch(store, /\.setEventListener\(/, 'App call state must not use a one-shot native UTS callback')
assert.match(nativeBridge, /nativeEngine\.onEvent\(eventListener\)/, 'Native TRTC events must use the HBuilder keepAlive naming contract')
assert.doesNotMatch(page, /<linkx-trtc(?:-view)?/, 'App Vue pages must not use the nvue-only UTS compatibility component')
assert.match(androidComponent, /name: "linkx-trtc"/, 'Android UTS component name must match its uni_modules directory')
assert.match(iosComponent, /name: "linkx-trtc"/, 'iOS UTS component name must match its uni_modules directory')
assert.match(store, /handleNativeMediaEvent/, 'call state must consume renderjs media events')
assert.match(store, /\[Call\] CN2 credentials applied:[\s\S]*?mediaNode:[\s\S]*?serverURL:/, 'App debugging must expose the selected CN2 signaling path without logging its token')
assert.match(store, /setNativeSpeakerEnabled/, 'App calls must configure Android communication audio routing')
assert.match(store, /import \{ hideNativeCallMini, showNativeCallMini, updateNativeCallMini \} from '..\/services\/native-call-mini\.js'/, 'App call state must use the NativeObj fallback mini-window service')
assert.ok(nativeCallMiniBlock, 'NativeObj fallback call mini-window service must remain directly inspectable')
assert.match(nativeCallMiniBlock, /plus\.nativeObj\?\.View/, 'Native call mini-window must require the plus NativeObj View API')
assert.match(nativeCallMiniBlock, /new plus\.nativeObj\.View\(/, 'Native call mini-window must be backed by a plus.nativeObj.View')
assert.match(nativeCallMiniBlock, /view\.addEventListener\('click'/, 'Native call mini-window must expose restore and hangup hit targets')
assert.match(nativeCallMiniBlock, /view\.show\(\)/, 'Native call mini-window must be shown above the app WebView')
assert.match(nativeCallMini, /attachDrag\(view[\s\S]*?view\.setStyle[\s\S]*?touchstart[\s\S]*?touchmove[\s\S]*?touchend/, 'Fallback mini-window must support dragging and edge snapping')
assert.match(nativeCallMini, /function closeView\(view\)[\s\S]*?view\.hide\(\)[\s\S]*?view\.close\(\)/, 'Native call mini-window cleanup must hide and close the NativeObj View')
assert.match(minimizeCallBlock, /if \(!isNativeAppRuntime\(\) \|\| !isNativeTencent\.value \|\| !isActive\.value \|\| status\.value === 'ringing'\) return false/, 'Call minimization must support active App audio and video calls')
assert.match(minimizeCallBlock, /const useNativeVideoMini = isVideo\.value && Boolean\(room\.value\)[\s\S]*?setNativeTRTCVideoMinimized\(true\)[\s\S]*?if \(useNativeVideoMini\) return/, 'Connected native video must use the native TRTC renderer instead of an icon-only bubble')
assert.match(minimizeCallBlock, /showNativeCallMini\([\s\S]*?onRestore:[\s\S]*?openCallPage\(\)[\s\S]*?onHangup:[\s\S]*?hangup\(\)/, 'Call minimization must wire NativeObj restore and hangup callbacks')
assert.match(minimizeCallBlock, /closeCallPage\(\s*\(closed\)\s*=>[\s\S]*?if \(!closed[\s\S]*?showNativeCallMini\(/, 'Call minimization must confirm the call route was removed before exposing the NativeObj bubble')
assert.match(store, /if \(closed && restoreAfterMinimizeNavigation[\s\S]*?function requestRestoreCall\(\)[\s\S]*?restoreAfterMinimizeNavigation = true[\s\S]*?restore queued until minimize navigation settles/, 'Restore taps during minimize navigation must be queued instead of discarded')
assert.match(store, /function minimizeCall\([\s\S]*?closeCallPage\(\(closed\)[\s\S]*?preferConversationTab: isNativeAppRuntime\(\)[\s\S]*?if \(preferConversationTab\)[\s\S]*?uni\.switchTab/, 'App minimization must avoid the known-slow navigateBack path')
assert.match(page, /usesNativeVideoControls[\s\S]*?status !== 'ended' && !usesNativeVideoControls/, 'Native Tencent video must not render a duplicate Vue control bar')
assert.match(store, /function openCallPage\(\)[\s\S]*?let navigationStarted = false[\s\S]*?const fallbackTimer = setTimeout\(navigate, 160\)[\s\S]*?uni\.hideTabBar\(\{[\s\S]*?complete: \(\) => \{[\s\S]*?navigate\(\)[\s\S]*?function waitForCallPageClosed/, 'App call restore must hide the native TabBar and survive a missing iOS completion callback before creating the full-screen call WebView')
assert.match(page, /onMounted\(async \(\) => \{[\s\S]*?await hideCallTabBar\(\)[\s\S]*?refreshNativeVideoLayer/, 'Call page lifecycle must hide the TabBar before mounting native video')
assert.doesNotMatch(page, /onUnmounted\(\(\) => \{[\s\S]{0,160}showAppTabBar/, 'Call page unmount must not race target-route navigation when restoring the TabBar')
assert.match(finishLocallyBlock, /const finishingConversation = returnConversation[\s\S]*?resolveReturnConversation\(finishingConversation\)[\s\S]*?closeCallPage\(\(closed\) => \{[\s\S]*?resetState\(\)[\s\S]*?if \(closed && resolvedConversation\)[\s\S]*?openReturnConversation\(resolvedConversation, finishingSession\)[\s\S]*?targetConversation: resolvedConversation/, 'Every App call end must resolve and close directly into the matching peer chat')
assert.match(store, /function rememberReturnConversation\([\s\S]*?function resolveReturnConversation\([\s\S]*?getOneConversation\([\s\S]*?function openReturnConversation\([\s\S]*?setCurrentConversation\(conversation\)[\s\S]*?pages\/conversation\/chat\/index/, 'Call completion must restore or resolve the matching chat instead of leaving the user in the inbox')
assert.match(store, /previousRoute === 'pages\/conversation\/chat\/index'[\s\S]*?targetConversation\?\.conversationID[\s\S]*?navigateBack[\s\S]*?if \(targetConversation\?\.conversationID\)[\s\S]*?redirectTo\([\s\S]*?pages\/conversation\/chat\/index/, 'Call exit must return to an existing chat even without a refreshed snapshot, or replace a cold-start call directly with its resolved chat')
{
  const closeSource = store.match(/  function closeCallPage\([\s\S]*?\n  \}/)?.[0]
  assert.ok(closeSource)
  const target = { conversationID: 'fixture-chat', conversationType: 1 }
  for (const [previous, resolved, expected] of [
    ['pages/conversation/chat/index', null, 'back'],
    ['pages/conversation/chat/index', target, 'back'],
    ['pages/conversation/list/index', target, 'redirect'],
  ]) {
    const actions = []
    const run = new Function('getCurrentPages', 'uni', 'useConversationStore', 'SessionType', 'waitForCallPageClosed', 'showTabBarAfterCallNavigation', `let callPageOpening = false; const clearCallPageOpenRetry = () => {}; ${closeSource}; return closeCallPage`)(
      () => [{ route: previous }, { route: 'pages/call/index' }],
      { navigateBack: () => actions.push('back'), redirectTo: (options) => { assert.equal(options.url, '/pages/conversation/chat/index'); actions.push('redirect') }, switchTab: () => actions.push('switch') },
      () => ({ setCurrentConversation: (value) => { assert.equal(value, target); actions.push('context') } }),
      { Group: 3 }, (fn) => fn(true), (fn) => { actions.push('tabbar'); fn() },
    )
    run((closed) => { assert.equal(closed, true); actions.push('closed') }, { targetConversation: resolved })
    assert.ok(actions.includes(expected)); assert.ok(!actions.includes('switch'))
    assert.deepEqual(actions.slice(-2), ['tabbar', 'closed'])
  }
}
assert.match(store, /function showTabBarAfterCallNavigation\([\s\S]*?uni\.showTabBar\(\{ animation: false \}\)[\s\S]*?setTimeout\(onShown, 50\)[\s\S]*?function closeCallPage\([\s\S]*?if \(closed\)[\s\S]*?showTabBarAfterCallNavigation\(\(\) => onClosed\(true\)\)/, 'TabBar restoration must run after the call route is confirmed closed without a stale native completion callback')
assert.match(store, /uni\.navigateTo\(\{[\s\S]*?fail:\s*\(error\) => \{[\s\S]*?callPageOpening = false[\s\S]*?showTabBarAfterCallNavigation\(\(\) => scheduleCallPageOpenRetry\(attempt, error\)\)/, 'A failed call-page open must release its lock, restore the TabBar and schedule a retry')
assert.match(page, /function returnToConversations\(\)[\s\S]*?uni\.reLaunch\(\{[\s\S]*?setTimeout\(showAppTabBarAfterNavigation, 80\)[\s\S]*?uni\.switchTab\(\{[\s\S]*?setTimeout\(showAppTabBarAfterNavigation, 80\)/, 'Invalid call-page exits must restore the TabBar without completion callbacks bound to a destroyed page')
const closeCallPageBlock = store.match(/\n  function closeCallPage\([\s\S]*?\r?\n  \}/)?.[0] || ''
assert.ok(closeCallPageBlock, 'Call exit implementation must be inspected, not an empty regex match')
assert.doesNotMatch(closeCallPageBlock, /complete:/, 'Call-page destruction navigation must never retain native completion callbacks that target removed nodes')
assert.match(store, /const CALL_PAGE_CLOSE_TIMEOUT_MS = 3000[\s\S]*?function waitForCallPageClosed\([\s\S]*?currentRoute !== 'pages\/call\/index'[\s\S]*?onClosed\(false\)[\s\S]*?function closeCallPage\([\s\S]*?call page did not close after navigateBack; switching to conversation tab[\s\S]*?uni\.switchTab/, 'Call minimization must confirm route closure and fall back to the conversation tab after a bounded timeout')
assert.doesNotMatch(minimizeCallBlock, /if \(isVideo\.value && !isAndroidAppRuntime\(\)\) return false/, 'iOS video calls must fall back to the global NativeObj mini card')
assert.doesNotMatch(`${page}\n${store}\n${nativeBridge}`, /webview\.opener\s*\(/, 'Call mini-window implementation must not depend on a WebView opener')
assert.ok(nativeMinimizeBridge, 'App bridge must define a native video minimization method')
assert.doesNotMatch(nativeMinimizeBridge, /if \(!isAndroidAppRuntime\(\)\) return/, 'native video minimization must also be available to iOS App runtime')
assert.match(nativeMinimizeBridge, /const nativeEngine = getNativeTRTCEngine\(\)[\s\S]*?if \(!nativeEngine \|\| typeof nativeEngine\.setVideoLayoutMinimized !== 'function'\) return[\s\S]*?nativeEngine\.setVideoLayoutMinimized\(Boolean\(minimized\)\)/, 'native minimization bridge must guard missing engines and methods before forwarding')
assert.match(store, /eventName === 'native-control'[\s\S]*?action === 'speaker'[\s\S]*?toggleSpeaker\(\)[\s\S]*?action === 'minimize'[\s\S]*?minimizeCall\(\)[\s\S]*?action === 'restore'[\s\S]*?restoreCall\(\)[\s\S]*?openCallPage\(\)/, 'App state must route minimize and restore controls through the existing call actions')
assert.ok(restoreCallBlock, 'App call state must define a restoreCall transition')
assert.match(restoreCallBlock, /if \(!isMinimized\.value \|\| minimizeNavigationPending\) return false[\s\S]*?hideNativeCallMini\(\)[\s\S]*?isMinimized\.value = false/, 'restoreCall must close the NativeObj mini-window before clearing minimized state')
assert.doesNotMatch(restoreCallBlock, /setNativeTRTCVideoMinimized|mountNativeTRTCVideo|restoreNativeVideoLayer/, 'restoreCall must leave native video restoration to the normal call-page lifecycle')
assert.ok(restoreCallBlock.indexOf('hideNativeCallMini()') < restoreCallBlock.indexOf('isMinimized.value = false'), 'restoreCall must hide the NativeObj bubble before changing reactive state')
assert.match(nativeTencentConnectBlock, /speaker: speakerEnabled\.value/, 'native Tencent room entry must preserve the current speaker or earpiece preference for video calls')
assert.doesNotMatch(nativeTencentConnectBlock, /speaker:\s*(?:isVideo\.value\s*\?\s*)?true/, 'native Tencent video entry must not force speaker output on')
assert.ok(existsSync(path.join(root, 'uni_modules/Linkx-TRTC/utssdk/app-android/res/drawable/linkx_ic_speaker.xml')), 'Android speaker control icon must be packaged with the UTS module')
assert.ok(existsSync(path.join(root, 'uni_modules/Linkx-TRTC/utssdk/app-android/res/drawable/linkx_ic_minimize.xml')), 'Android minimize control icon must be packaged with the UTS module')
const iosMinimizeButton = iosSession.match(/\n  private makeMinimizeButton\(\): UIButton \{[\s\S]*?\n  \}/)?.[0] || ''
assert.ok(iosMinimizeButton, 'Inspect only the actual iOS minimize button, not unrelated later meeting controls')
assert.match(iosMinimizeButton, /UIImage\(systemName\s*=\s*"rectangle\.compress\.vertical"\)[\s\S]*?setImage\([\s\S]*?imageEdgeInsets/, 'iOS minimize control must use the same window-collapse semantics as Android instead of a minus glyph')
assert.doesNotMatch(iosMinimizeButton, /setTitle\(/, 'iOS minimize control must not render a platform-font minus glyph')
assert.ok(existsSync(path.join(root, 'uni_modules/Linkx-TRTC/utssdk/app-android/res/drawable/linkx_ic_earpiece.xml')), 'Android earpiece control icon must be packaged with the UTS module')
assert.match(store, /sendNativeMediaCommand\('camera', \{ enabled: false \}\)/, 'remote video-to-audio signals must stop the App camera')
assert.match(store, /setNativeCallWakeLock/, 'App calls must keep the screen awake while media is active')
assert.match(store, /clearNativeConnectWaiter\(new Error\('App 音视频连接超时，请检查网络后重试'\)\)/, 'App media timeout must reject the pending connection')
assert.match(manifest, /android\.permission\.RECORD_AUDIO/, 'Android manifest must request microphone permission')
assert.match(manifest, /android\.permission\.CAMERA/, 'Android manifest must request camera permission')
assert.match(manifest, /android\.permission\.MODIFY_AUDIO_SETTINGS/, 'Android manifest must allow call audio routing')
assert.match(manifest, /android\.permission\.WAKE_LOCK/, 'Android manifest must allow the call screen to stay awake')
assert.match(manifest, /"VideoPlayer"\s*:\s*\{\}/, 'App package must include the native VideoPlayer module used by chat and call video elements')

const servicePath = path.join(root, 'dist/build/app/app-service.js')
const renderPath = path.join(root, 'dist/build/app/app-renderjs.js')
if (existsSync(servicePath) && existsSync(renderPath)) {
  const service = readFileSync(servicePath, 'utf8')
  const render = readFileSync(renderPath, 'utf8')
  assert.match(service, /onEventByJs:\{[^}]*params:\[\{name:"listener",type:"UTSCallback"\}\]/, 'App build must expose native TRTC events through an on-prefixed UTSCallback proxy')
  assert.doesNotMatch(service, /setEventListenerByJs/, 'App build must not retain the one-shot native TRTC event proxy')
  assert.doesNotMatch(service, /RTCPeerConnection/, 'LiveKit WebRTC must stay outside the App logic startup bundle')
  assert.match(service, /onNativeMediaEvent/, 'App logic bundle must retain the renderjs callback')
  assert.match(render, /RTCPeerConnection/, 'App renderjs bundle must contain the LiveKit WebRTC engine')
  assert.match(render, /setMicrophoneEnabled/, 'App renderjs bundle must contain microphone control')
  assert.match(render, /setCameraEnabled/, 'App renderjs bundle must contain camera control')
  assert.match(service, /mountVideoLayoutByJs/, 'App build must expose direct Android native video mounting')
  assert.doesNotMatch(service, /resolveDynamicComponent\(["']linkx-trtc["']\)/, 'App call page must not compile the nvue-only TRTC component')

  const generatedAndroid = path.join(root, 'dist/build/app/uni_modules/Linkx-TRTC/utssdk/app-android/src/index.kt')
  assert.ok(existsSync(generatedAndroid), 'App build must generate the Android TRTC Kotlin source')
  const androidKotlin = readFileSync(generatedAndroid, 'utf8')
  assert.match(androidKotlin, /videoLayoutRetries:\s*Int\s*=\s*0/, 'Generated Kotlin video retry counter must be an Int')
  assert.match(androidKotlin, /findTopVisibleWebView[\s\S]*?indexOfChild\(topWebView\)[\s\S]*?host\.addView\(container/, 'Generated Kotlin must place native video immediately below the current WebView')
  assert.match(androidKotlin, /insertionIndex:\s*Int[\s\S]*?host\.addView\(container, insertionIndex/, 'Generated Kotlin WebView insertion index must use the Android Int overload')
  assert.match(androidKotlin, /root\.addView\(container, root\.childCount[\s\S]*?root\.addView\(controls, root\.childCount/, 'Generated Kotlin fallback host must use the Android Int childCount overload')
  assert.doesNotMatch(androidKotlin, /addView\(container, Math\.max/, 'Generated Kotlin must not pass Number-valued Math.max results into addView')
  assert.match(androidKotlin, /muteLocalVideo\(TRTCCloudDef\.TRTC_VIDEO_STREAM_TYPE_BIG, false\)/, 'Generated Kotlin must explicitly publish camera video')
  assert.match(androidKotlin, /hideVideoLayoutImmediately[\s\S]*?HideVideoLayoutRunnable/, 'Generated Kotlin must synchronously schedule native video hiding')
  assert.match(androidKotlin, /hideVideoLayoutOnUIThread[\s\S]*?View\.GONE[\s\S]*?stopVideoRendering/, 'Generated Kotlin must hide both native video surfaces before room cleanup')
  assert.match(androidKotlin, /class NativeControlClickListener\s*:\s*View\.OnClickListener[\s\S]*?handleNativeControlClick/, 'Generated Kotlin must use native Android click listeners for video controls')
  assert.match(androidKotlin, /host\.addView\(container, insertionIndex[\s\S]*?root\.addView\(controls, root\.childCount/, 'Generated Kotlin must put the native controls at the Activity content root above the WebView and video surface')
  assert.match(androidKotlin, /createVideoLayout[\s\S]*?setBackgroundColor\(Color\.parseColor\("#050A14"\)/, 'Generated Kotlin must cover the underlying chat page while native video is warming up')
  assert.match(androidKotlin, /surfaceTouch\.setOnClickListener[\s\S]*?"surface"/, 'Generated Kotlin must restore controls when the video stage is tapped')
  assert.match(androidKotlin, /thumbnailTouch\.setOnClickListener[\s\S]*?"thumbnail"/, 'Generated Kotlin must make the visible native thumbnail switchable')
  assert.match(androidKotlin, /AutoHideNativeControlsRunnable[\s\S]*?postDelayed[\s\S]*?3000/, 'Generated Kotlin must auto-hide native controls after three seconds')
  assert.match(androidKotlin, /createControlButton\(viewContext, "挂断", "hangup", true\)/, 'Generated Kotlin must expose a native hangup control')
  assert.match(androidKotlin, /createControlButton\(viewContext, [^\n]*, "speaker", false\)[\s\S]*?createControlButton\(viewContext, [^\n]*, "minimize", false\)/, 'Generated Kotlin must contain native speaker and minimize controls')
  assert.match(androidKotlin, /class MiniVideoTouchListener\s*:\s*View\.OnTouchListener[\s\S]*?handleMiniVideoTouch/, 'Generated Kotlin must expose a draggable native video mini-window')
  assert.match(androidKotlin, /mountMinimizedVideoLayoutOnUIThread[\s\S]*?root\.addView\(container, root\.childCount, params\)[\s\S]*?container\.visibility = View\.VISIBLE[\s\S]*?ensureMiniHangupControl/, 'Generated Kotlin must keep the TRTC video visible above the app while minimized')
  assert.match(androidKotlin, /applyMinimizedVideoContent[\s\S]*?remote\.visibility[\s\S]*?local\.visibility[\s\S]*?bringChildToFront/, 'Generated Kotlin mini-window must prefer peer video and fall back to local preview')
  assert.match(androidKotlin, /setVideoLayoutMinimizedByJs\(minimized: Boolean\)[\s\S]*?setVideoLayoutMinimized\(minimized\)/, 'App build must expose native video minimization to JavaScript')
  assert.match(androidKotlin, /setSpeakerByJs\(enabled: Boolean\)[\s\S]*?setSpeaker\(enabled\)/, 'App build must expose native speaker routing to JavaScript')
  assert.match(androidKotlin, /createControlButton[\s\S]*?item\.contentDescription = label[\s\S]*?ImageView\(viewContext\)[\s\S]*?item\.addView\(icon/, 'Generated Kotlin native controls must be accessible icon-only buttons')
  assert.doesNotMatch(androidKotlin, /item\.addView\(text/, 'Generated Kotlin native controls must not add visible device-font labels')
  assert.match(androidKotlin, /linkx_ic_earpiece/, 'Generated Kotlin must include the earpiece icon state')
  assert.match(androidKotlin, /ImageView\(viewContext\)[\s\S]*?createMinimizeBackground[\s\S]*?val iconSize = \(\(if \(action == "minimize"\) \{\s*60\.0\s*\} else \{\s*52\.0/, 'Generated Kotlin native controls must preserve enlarged minimize and standard control icon sizes')
  assert.match(androidKotlin, /GradientDrawable\.RECTANGLE[\s\S]*?18\.0 \* context\.resources\.displayMetrics\.density/, 'Generated Kotlin native controls must use H5 mobile corner radii')
  assert.match(androidKotlin, /GradientDrawable\.RECTANGLE[\s\S]*?#26FFFFFF/, 'Generated Kotlin native controls must use translucent controls')
  assert.match(androidKotlin, /GradientDrawable\.RECTANGLE[\s\S]*?#FFFF2D55/, 'Generated Kotlin native controls must use the H5 hangup red')
  assert.match(store, /eventName === 'native-control'[\s\S]*?action === 'hangup'[\s\S]*?hangup\(\)[\s\S]*?action === 'mute'[\s\S]*?toggleMute\(\)[\s\S]*?action === 'speaker'[\s\S]*?toggleSpeaker\(\)[\s\S]*?action === 'minimize'[\s\S]*?minimizeCall\(\)[\s\S]*?action === 'restore'/, 'App state must route native full-screen and mini-window controls to existing call actions')
}

console.log('App LiveKit media bridge contract: PASS')
