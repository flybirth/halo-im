import fs from 'node:fs'
import path from 'node:path'

const root = process.cwd()
const read = (file) => fs.readFileSync(path.join(root, file), 'utf8')
const failures = []
const check = (condition, message) => {
  if (!condition) failures.push(message)
}

const files = {
  login: 'pages/login/index.vue',
  navBar: 'components/NavBar/index.vue',
  chat: 'pages/conversation/chat/index.vue',
  groupSettings: 'pages/conversation/groupSettings/index.vue',
  groupMembers: 'pages/conversation/groupMembers/index.vue',
  groupManage: 'pages/conversation/groupManage/index.vue',
  createGroup: 'pages/common/createGroup/index.vue',
  contactChoose: 'pages/common/contactChoose/index.vue',
  contactIndex: 'pages/contact/index/index.vue',
  profileIndex: 'pages/profile/index/index.vue',
  userCard: 'pages/common/userCard/index.vue',
  conversationList: 'pages/conversation/list/index.vue',
  call: 'pages/call/index.vue',
  conversationStore: 'store/conversation.js',
  messageStore: 'store/message.js',
  userStore: 'store/user.js',
  contactStore: 'store/contact.js',
  constants: 'config/constants.js',
  messageUtils: 'utils/imCommon.js',
  viteConfig: 'vite.config.js',
  openIMSdkwsShim: 'shims/openimSdkws.js',
  packageManifest: 'package.json',
}
const source = Object.fromEntries(Object.entries(files).map(([key, file]) => [key, read(file)]))

for (const key of ['chat', 'groupSettings', 'groupMembers', 'groupManage', 'createGroup', 'userCard', 'conversationList', 'conversationStore', 'messageStore', 'userStore', 'contactStore']) {
  check(!/console\.(?:log|warn|error)\s*\(/.test(source[key]), `${files[key]} must not write runtime objects or errors to the production console`)
}

check(/const conversationLoadStatus\s*=\s*ref\(['"]idle['"]\)/.test(source.conversationStore), 'conversation store must expose an explicit load status')
check(/const conversationLoadError\s*=\s*ref\(['"]['"]\)/.test(source.conversationStore), 'conversation store must expose an explicit load error')
check(!/catch\s*\([^)]*\)\s*{[\s\S]{0,240}conversationList\.value\s*=\s*\[\]/.test(source.conversationStore), 'conversation load failure must preserve the last usable list')
check(/conversationLoadStatus\.value\s*=\s*['"]error['"]/.test(source.conversationStore), 'conversation failure must set error status')

check(/const historyLoadStatus\s*=\s*ref\(['"]idle['"]\)/.test(source.messageStore), 'message store must expose an explicit history load status')
check(/const historyLoadError\s*=\s*ref\(['"]['"]\)/.test(source.messageStore), 'message store must expose an explicit history load error')
check(/historyLoadStatus\.value\s*=\s*['"]error['"]/.test(source.messageStore), 'message history failure must set error status')
check(/CallRecord:\s*200/.test(source.constants), 'persistent call records must use one canonical custom-message type')
check(/case CustomType\.CallRecord:[\s\S]*?formatCallRecordPreview/.test(source.messageUtils), 'conversation previews must describe persistent call records')

check(/conversation-error-state/.test(source.conversationList), 'conversation list must render a dedicated error state')
check(/retryConversationLoad/.test(source.conversationList), 'conversation list must expose a retry action')
check(/conversationLoadStatus/.test(source.conversationList), 'conversation list must distinguish loading, error and empty')

check(/conversation-context-error/.test(source.chat), 'chat must render a recoverable missing-conversation state')
check(/history-load-error/.test(source.chat), 'chat must render a history load error state')
check(/chat-empty-state/.test(source.chat), 'chat must distinguish a successful empty history')
check(/retryHistory/.test(source.chat), 'chat history error must expose retry')
check(/let voiceAudioContext\s*=\s*null/.test(source.chat), 'chat must retain one voice audio context')
check(/function cleanupVoicePlayback\s*\(/.test(source.chat), 'chat must clean up voice audio resources')
check(/\.emoji-panel\s*{[^}]*height:\s*min\(320px,\s*42vh\)[^}]*height:\s*min\(320px,\s*42dvh\)/s.test(source.chat), 'emoji panel must provide vh before dvh fallback')
check(/\.logo-section\s*{[^}]*min-height:\s*calc\(100vh - 24px\)[^}]*min-height:\s*calc\(100dvh - 24px\)/s.test(source.login), 'landscape login logo must provide vh before dvh fallback')
check(/\.form-section\s*{[^}]*max-height:\s*calc\(100vh - 24px\)[^}]*max-height:\s*calc\(100dvh - 24px\)/s.test(source.login), 'landscape login form must provide vh before dvh fallback')
check(/nav-content:has\(\.chat-header-actions\)[^{]*\{\s*--nav-title-side-guard:\s*140px\s*;/.test(source.navBar), 'portrait chat title guard must reserve actual actions width without double-counting padding')

check(/const pinPending\s*=\s*ref\(false\)/.test(source.groupSettings), 'pin operation needs a pending flag')
check(/isPinned\.value\s*=\s*previousValue/.test(source.groupSettings), 'pin failure must restore local ref')
check(/updateCurrentConversation\(\{\s*isPinned:\s*previousValue\s*\}\)/.test(source.groupSettings), 'pin failure must restore conversation store')
check(/const memberRoleLoaded\s*=\s*computed/.test(source.groupSettings), 'group actions must wait for a loaded role')
check(/isCurrentGroupOwner\(currentGroup\.value, currentMemberInGroup\.value/.test(source.groupSettings), 'group owner checks must use the normalized role helper')
check(/canCurrentUserManageGroup\(currentGroup\.value, currentMemberInGroup\.value/.test(source.groupSettings), 'group manager checks must use the normalized role helper')

check(/const contextError\s*=\s*ref\(/.test(source.groupMembers), 'group members page must expose missing-context and load errors')
check(/query\.(?:groupID|group_id)/.test(source.groupMembers), 'group members page must support a route groupID for refresh recovery')
check(/retryLoadMembers/.test(source.groupMembers), 'group members page must leave loading and offer retry on failure')
check(/v-if="contextError"/.test(source.groupMembers), 'group members template must render a context error state')
check(/groupID=\$\{groupID\}/.test(source.groupSettings), 'group settings must pass groupID to member routes')
check(/groupID=\$\{groupID\}/.test(source.groupManage), 'group management must pass groupID to transfer/admin routes')

check(/video\?\.readyState\s*>=\s*2[\s\S]*?getVideoTracks/.test(source.call), 'call page must detect an actually playing remote stream')
check(/!remoteVideoReady/.test(source.call), 'call page must show a placeholder when no remote stream is playing')
check(/const remoteVideoReady\s*=\s*ref\(false\)/.test(source.call), 'call page must track remote video readiness')
check((source.call.match(/v-if="hasMediaRoom && !isNativeTencent"/g) || []).length === 2, 'Web call video elements must only mount for a non-native media room')
check(!/<linkx-trtc(?:-view)?/.test(source.call), 'native App calls must not use the nvue-only empty TRTC component')
check(/native-tencent-video[\s\S]*?background:\s*transparent/.test(source.call), 'native App calls must expose the Activity-mounted TRTC renderer')
check(/watch\(\s*\[\s*isVideo\s*,\s*status\s*,\s*room\s*\]/.test(source.call), 'call media binding must react when the LiveKit room becomes available')
check(/\.audio-stage\s*{[^}]*18vh[^}]*18dvh/s.test(source.call), 'audio stage must provide vh before dvh fallback')
check(!/\.video-stage \+ \.call-info\s*{[^}]*safe-area-inset-top/s.test(source.call), 'video call info must not double-count the top safe area')

for (const key of ['createGroup', 'contactChoose', 'contactIndex', 'profileIndex', 'groupSettings', 'userCard']) {
  check(/@media\s*\(orientation:\s*landscape\)\s*and\s*\(max-height:\s*500px\)/.test(source[key]), `${files[key]} must provide a short-landscape layout`)
}
check(/grid-template-columns:\s*minmax\(0,\s*\.85fr\)\s*minmax\(0,\s*1\.15fr\)/.test(source.createGroup), 'create group landscape form must use a compact overflow-safe two-column layout')
check(/@media\s*\(orientation:\s*landscape\)\s*and\s*\(max-height:\s*500px\)[\s\S]*?\.target-item\s*\{[^}]*min-height:\s*56px/.test(source.contactChoose), 'contact chooser landscape rows must stay compact and touchable')
check(/\.profile-content\s*\{[^}]*grid-template-columns:/s.test(source.userCard), 'user card landscape must use a two-column layout')
check(/\.group-header\s*\{[^}]*min-height:\s*80px/s.test(source.groupSettings), 'group settings landscape hero must not be sized from wide-screen rpx')

check(/defineConfig\s*\(\s*\(\s*\{\s*mode\s*\}\s*\)\s*=>/.test(source.viteConfig), 'Vite config must distinguish production mode')
check(/drop\s*:\s*mode\s*===\s*['"]production['"]\s*\?\s*\[\s*['"]console['"]\s*,\s*['"]debugger['"]\s*\]/.test(source.viteConfig), 'production build must drop console and debugger statements')
check(/"@openim\/client-sdk":\s*"3\.8\.3-hotfix\.0"/.test(source.packageManifest), 'H5 must retain the OpenIM empty-conversation cache hotfix')
check(/@openim\/protocol\/lib\/pb\/sdkws\/sdkws/.test(source.viteConfig), 'OpenIM hotfix deep import must use the bundled protocol compatibility shim')
check(/PullOrderAsc:\s*0/.test(source.openIMSdkwsShim), 'OpenIM protocol compatibility shim must expose PullOrderAsc')

if (failures.length) {
  console.error(`Release hardening contract: FAIL (${failures.length})`)
  failures.forEach((failure) => console.error(`- ${failure}`))
  process.exit(1)
}
console.log('Release hardening contract: PASS')
