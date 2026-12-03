import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const read = (relative) => readFileSync(path.join(root, relative), 'utf8')
const targets = [
  'pages/call/records.vue',
  'pages/common/contactChoose/index.vue',
  'pages/common/createGroup/index.vue',
  'pages/common/groupCard/index.vue',
  'pages/common/searchUser/index.vue',
  'pages/common/userCard/index.vue',
  'pages/contact/addContact/index.vue',
  'pages/contact/applicationList/index.vue',
  'pages/contact/friendList/index.vue',
  'pages/contact/groupList/index.vue',
  'pages/conversation/groupManage/index.vue',
  'pages/conversation/groupMembers/index.vue',
  'pages/conversation/groupSettings/index.vue',
  'pages/conversation/singleSettings/index.vue',
  'pages/discover/article/index.vue',
  'pages/discover/browser/index.vue',
  'pages/login/forgotPassword.vue',
  'pages/login/index.vue',
  'pages/login/register.vue',
  'pages/profile/help/index.vue',
  'pages/profile/editInfo/index.vue',
  'pages/profile/invite/index.vue',
  'pages/profile/privacy/index.vue',
  'pages/profile/settings/index.vue',
]
const sources = Object.fromEntries(targets.map((file) => [file, read(file)]))
const messageStore = read('store/message.js')

for (const [file, source] of Object.entries(sources)) {
  assert.doesNotMatch(source, /#f46f4c|rgba\(244\s*,\s*111\s*,\s*76|#e36545|#d95c3e/i, `${file} still contains coral branding`)
}

const sharedStyles = `${read('App.vue')}\n${read('styles/linkx.css')}`
assert.match(sharedStyles, /\.save-btn,[\s\S]*?\.create-btn,[\s\S]*?\.submit[\s\S]*?min-height:\s*44px/, 'shared save/create controls must be 44 CSS px')
assert.doesNotMatch(sources['pages/conversation/groupSettings/index.vue'], /color="#f46f4c"/, 'group setting switches must not use coral')
assert.match(sources['pages/conversation/groupSettings/index.vue'], /safe-area-inset-bottom/, 'group danger actions must account for the bottom safe area')
assert.match(sources['pages/conversation/groupSettings/index.vue'], /\.menu-item[\s\S]*?min-height:\s*44px/, 'group setting rows must be 44 CSS px')
assert.match(sources['pages/conversation/groupSettings/index.vue'], /class="group-profile-card"[\s\S]*?class="members-card"[\s\S]*?class="menu-section basic-section"[\s\S]*?class="menu-section preference-section"/, 'group settings must preserve the reference profile, member-grid, basic, and preference hierarchy')
assert.match(sources['pages/conversation/groupSettings/index.vue'], /getGroupMemberList[\s\S]*?groupPreviewMembers[\s\S]*?groupApi\.setAnnouncement[\s\S]*?chatSettingApi\.setPinned/, 'group settings presentation must preserve real member, group, and conversation APIs')
assert.match(sources['pages/conversation/groupSettings/index.vue'], /<view class="preview-member invite-member" @click="goInviteMembers">[\s\S]*?reference-user-plus-blue\.png[\s\S]*?>邀请</, 'every group member must see the trailing member-grid invite action')
assert.match(sources['pages/conversation/groupSettings/index.vue'], /list\.slice\(0, 4\)/, 'the member preview must reserve its fifth slot for the invite action')
assert.match(sources['pages/conversation/groupSettings/index.vue'], /group-profile-card,\.members-card,\.menu-section\s*\{[^}]*border-radius:\s*24px/, 'group settings must preserve the reference 24px cards')
assert.match(sources['pages/conversation/groupSettings/index.vue'], /preview-member :deep\(\.avatar-wrapper\)[\s\S]*?width:\s*44px\s*!important/, 'group settings must preserve the reference 44px member avatars')
assert.match(sources['pages/conversation/groupSettings/index.vue'], /\.reference-subpage\s*\{[^}]*display:\s*flex[^}]*flex-direction:\s*column[^}]*height:\s*100vh[^}]*height:\s*100dvh[^}]*overflow:\s*hidden/, 'group settings must constrain the App viewport with a column flex container')
assert.match(sources['pages/conversation/groupSettings/index.vue'], /\.settings-scroll\s*\{[^}]*height:\s*0[^}]*flex:\s*1[^}]*min-height:\s*0/, 'group settings must give the native scroll-view a definite shrinkable height')
assert.match(sources['pages/conversation/groupSettings/index.vue'], /class="announcement-editor"[\s\S]*?<textarea[\s\S]*?v-model="announcementDraft"[\s\S]*?\.announcement-input\s*\{[^}]*color:\s*#0f172a[^}]*background:\s*#f8fafc/, 'group announcement editing must use a controlled dark-text field on a light surface')
assert.doesNotMatch(sources['pages/conversation/groupSettings/index.vue'], /title:\s*'编辑群公告'[\s\S]{0,120}editable:\s*true/, 'group announcement editing must not inherit unreadable native modal theme colors')
assert.match(sources['pages/conversation/groupSettings/index.vue'], /class="group-text-editor"[\s\S]*?<input[\s\S]*?v-model="textEditorDraft"[\s\S]*?\.group-text-input\s*\{[^}]*color:\s*#0f172a[^}]*background:\s*#f8fafc/, 'group name and member nickname editing must use a controlled dark-text field on a light surface')
assert.doesNotMatch(sources['pages/conversation/groupSettings/index.vue'], /editable:\s*true/, 'group settings must not use native editable modals with theme-dependent text colors')
assert.doesNotMatch(sources['pages/conversation/groupSettings/index.vue'], /\.page-container\s*\{[^}]*padding-bottom/, 'group settings outer viewport must not grow beyond 100dvh with bottom padding')
assert.match(sources['pages/conversation/groupMembers/index.vue'], /class="members-overview"[\s\S]*?class="member-filter"[\s\S]*?class="member-list"/, 'group members must preserve the reference summary, search, and compact-list hierarchy')
assert.match(sources['pages/conversation/groupMembers/index.vue'], /getGroupMemberList[\s\S]*?roleAllowsMode[\s\S]*?groupApi\.removeMember[\s\S]*?groupApi\.setMemberMute/, 'group members presentation must preserve real loading, permissions, removal, and mute APIs')
assert.match(sources['pages/conversation/groupMembers/index.vue'], /groupMemberDisplayName[\s\S]*?canOpenGroupMemberProfile[\s\S]*?source=group/, 'group member discovery must use the shared display policy and verified group profile source')
assert.match(sources['pages/conversation/groupMembers/index.vue'], /\.member-item\s*\{[^}]*min-height:\s*64px[\s\S]*?avatar-wrapper\)[^}]*width:\s*44px\s*!important/, 'group members must preserve the reference 64px row and 44px avatar geometry')
assert.doesNotMatch(sources['pages/conversation/groupMembers/index.vue'], />ID:\s*\{\{\s*(?:member\.userID|user\.user_id)/, 'group member rows must not expose internal IM identifiers')
assert.match(sources['pages/conversation/groupManage/index.vue'], /class="manage-intro"[\s\S]*?class="setting-icon"[\s\S]*?class="section-heading"/, 'group management must preserve the reference role summary, icon settings, and administrator hierarchy')
assert.match(sources['pages/conversation/groupManage/index.vue'], /const isMemberFriendAddDisabled = ref\(false\)[\s\S]*?groupPolicyDisabled[\s\S]*?setMemberFriendAdd/, 'group member-add restriction must be disabled unless an administrator explicitly enables it')
for (const contract of ['requireManagePermission', 'requireOwnerPermission', 'setJoinApproval', 'setMemberFriendAdd', 'setAllMute']) {
  assert.match(sources['pages/conversation/groupManage/index.vue'], new RegExp(contract), `group management must preserve ${contract}`)
}
assert.match(sources['pages/conversation/singleSettings/index.vue'], /class="peer-card"[\s\S]*?class="settings-list"[\s\S]*?class="settings-list action-list"/, 'single-chat settings must preserve the reference identity, preference, and action hierarchy')
assert.match(sources['pages/conversation/singleSettings/index.vue'], /setConversation[\s\S]*?chatSettingApi\.setPinned[\s\S]*?clearConversationAndDeleteAllMsg/, 'single-chat settings presentation must preserve real conversation and clearing APIs')
assert.match(sources['pages/conversation/singleSettings/index.vue'], /clearConversationAndDeleteAllMsg[\s\S]*?clearConversationMessages/, 'single-chat clearing must evict the cleared conversation from the local message cache')
assert.match(sources['pages/conversation/groupSettings/index.vue'], /clearConversationAndDeleteAllMsg[\s\S]*?clearConversationMessages/, 'group-chat clearing must evict the cleared conversation from the local message cache')
assert.match(messageStore, /function clearConversationMessages\(conversationID, minSeq = 0\)[\s\S]*?delete nextCache\[targetID\][\s\S]*?historyMessageList\.value = \[\]/, 'unbounded clearing must remove both rendered messages and fallback history')
assert.match(messageStore, /Number\.isSafeInteger\(minSeq\) && minSeq > 0[\s\S]*?historyClearFilter\(targetID, minSeq\)[\s\S]*?messageCache\.value\[targetID\]\.filter\(survives\)[\s\S]*?historyMessageList\.value\.filter\(survives\)/, 'bounded clear must consistently filter both cache and rendered messages, retaining later messages')
assert.match(sources['pages/common/contactChoose/index.vue'], /\.confirm-btn[\s\S]*?min-height:\s*44px/, 'contact confirm button must be 44 CSS px')
assert.match(sources['pages/common/contactChoose/index.vue'], /keyword\.value = String\(options\?\.keyword \|\| ''\)\.trim\(\)/, 'contact chooser must accept the new-chat dialog search term')
assert.match(sources['pages/common/contactChoose/index.vue'], /class="choose-search"[\s\S]*?class="target-list"[\s\S]*?class="choose-footer"/, 'contact chooser must preserve the reference search, compact list, and confirmation hierarchy')
assert.match(sources['pages/common/contactChoose/index.vue'], /\.target-item\s*\{[^}]*min-height:\s*64px[\s\S]*?\.checkbox\s*\{[^}]*width:\s*20px[^}]*border-radius:\s*6px/, 'contact chooser must preserve the reference row and square-checkbox geometry')
assert.match(sources['pages/common/createGroup/index.vue'], /class="group-card"[\s\S]*?class="group-name-field"[\s\S]*?class="member-section"[\s\S]*?class="create-btn"/, 'group creation must preserve the reference name, contact selection, and primary-action hierarchy')
assert.match(sources['pages/common/createGroup/index.vue'], /createGroup\(\{ name, member_ids: memberIds \}\)/, 'group creation presentation must preserve the real LINKX create API')
assert.match(sources['pages/common/createGroup/index.vue'], /\.group-card\s*\{[^}]*border-radius:\s*32px[\s\S]*?\.group-name-input\s*\{[^}]*height:\s*48px[\s\S]*?\.create-btn\s*\{[^}]*height:\s*48px/, 'group creation must preserve the reference card, field, and action geometry')
assert.doesNotMatch(sources['pages/call/records.vue'], /<text[^>]*>\s*\{\{[^}]*\?\s*'视'\s*:\s*'语'/, 'call records must not use single Chinese characters as icons')
assert.match(sources['pages/call/records.vue'], /class="record-controls"[\s\S]*?class="records-card"[\s\S]*?class="direction-icon"[\s\S]*?class="record-trailing"/, 'call records must preserve the reference filters, card, direction, and trailing action hierarchy')
assert.match(sources['pages/call/records.vue'], /getCallRecords[\s\S]*?loadMore[\s\S]*?callStore\.startOutgoing/, 'call records presentation must preserve the real paginated API and callback flow')
assert.match(sources['pages/call/records.vue'], /friendList\.value\.find[\s\S]*?friend\?\.remark[\s\S]*?'LINKX 用户'/, 'call records must resolve friend names without exposing internal IM identifiers')
assert.match(sources['pages/call/records.vue'], /\.records-card\s*\{[^}]*border-radius:\s*32px[\s\S]*?\.record-item\s*\{[^}]*min-height:\s*64px/, 'call records must preserve the reference modal-card geometry')
assert.match(sources['pages/call/records.vue'], /\.call-record-page\s*\{[^}]*height:\s*100vh;[^}]*height:\s*100dvh;[^}]*display:\s*flex;[^}]*flex-direction:\s*column;[^}]*overflow:\s*hidden;/, 'call records must give the inner scroll-view a stable viewport-height flex parent')
assert.match(sources['pages/common/userCard/index.vue'], /class="profile-card"[\s\S]*?class="primary-actions"[\s\S]*?class="security-card"/, 'user card must separate the reference identity, primary action, and safety hierarchy')
assert.match(sources['pages/common/userCard/index.vue'], /startDirectCall\('c101'\)[\s\S]*?语音通话[\s\S]*?startDirectCall\('c100'\)[\s\S]*?视频通话[\s\S]*?callStore\.startOutgoing/, 'friend details must preserve the reference message, audio, and video action hierarchy with the real call store')
assert.doesNotMatch(sources['pages/common/userCard/index.vue'], /conversationID:\s*`si_/, 'friend details must never fabricate an empty conversation identifier')
assert.match(sources['pages/common/userCard/index.vue'], /conversationStore\.conversationList\.find[\s\S]*?getOneConversation[\s\S]*?if \(!targetConv\?\.conversationID\)/, 'friend details must resolve an existing or SDK-backed real conversation before opening chat')
assert.match(sources['pages/common/userCard/index.vue'], /sourceGroupID[\s\S]*?can_add_from_group/, 'group-origin user cards must apply the server-verified group entry capability')
assert.doesNotMatch(sources['pages/common/userCard/index.vue'], /LINKX ID|UID：/, 'public user cards must not expose internal user identifiers')
assert.match(sources['pages/common/userCard/index.vue'], /class="registration-number">LINKX号：/, 'public user cards must label the public numeric identity consistently')
assert.match(sources['pages/common/userCard/index.vue'], /profile-card :deep\(\.avatar-wrapper\)[\s\S]*?width:\s*64px\s*!important[\s\S]*?border-radius:\s*16px/, 'user card must preserve the reference 64px rounded-square avatar')
assert.match(sharedStyles, /#app \.page-container\s*\{[^}]*animation:\s*linkx-subpage-enter \.2s ease-out both[\s\S]*?@keyframes linkx-subpage-enter/, 'secondary pages must preserve the reference slide-in transition')
assert.match(sources['pages/contact/addContact/index.vue'], /class="tabs"[\s\S]*?class="search-card"[\s\S]*?class="guide-card"/, 'add-contact page must adapt the reference search hierarchy to the real people and group flows')
assert.match(sources['pages/contact/addContact/index.vue'], /searchUser\(keyword\.value\.trim\(\)\)[\s\S]*?resolveGroupInviteCode/, 'add-contact people and group search must preserve the real LINKX APIs')
assert.doesNotMatch(sources['pages/contact/addContact/index.vue'], /扫一扫|手机通讯录|面对面建群/, 'reference mock-only acquisition channels must not leak into LINKX business')
assert.match(sources['pages/common/groupCard/index.vue'], /class="group-profile-card"[\s\S]*?class="enter-chat"/, 'group detail must preserve the reference identity and primary-action hierarchy')
assert.match(sources['pages/common/groupCard/index.vue'], /getSpecifiedGroupsInfo[\s\S]*?getOneConversation/, 'group detail must preserve real group and conversation APIs')
assert.doesNotMatch(sources['pages/common/groupCard/index.vue'], /举报|reportGroup|submitReport/, 'group detail must not expose group reporting')
assert.doesNotMatch(sources['pages/common/userCard/index.vue'], /举报|reportUser|submitReport/, 'user detail must not expose user reporting')
assert.match(sources['pages/common/groupCard/index.vue'], /group-profile-card :deep\(\.avatar-wrapper\)[\s\S]*?width:\s*64px\s*!important[\s\S]*?border-radius:\s*16px/, 'group detail must preserve the reference 64px rounded-square avatar')
assert.match(sources['pages/common/searchUser/index.vue'], /class="search-heading"[\s\S]*?class="search-card"[\s\S]*?class="result-card"/, 'user search must preserve the reference heading, search field, and result hierarchy')
assert.match(sources['pages/common/searchUser/index.vue'], /searchUser\(value\)[\s\S]*?goUserCard/, 'user search presentation must preserve the real search API and profile route')
assert.doesNotMatch(sources['pages/common/searchUser/index.vue'], /UID：|用户ID|内部ID/, 'public user search must not expose internal identity labels')
assert.doesNotMatch(sources['pages/contact/addContact/index.vue'], /输入[^"']*UID|UID:/, 'add-contact page must use public identity language')
assert.match(sources['pages/contact/applicationList/index.vue'], /class="request-controls"[\s\S]*?class="request-copy"[\s\S]*?class="app-footer"/, 'application list must expose the reference segmented controls, request context, and action hierarchy')
assert.match(sources['pages/contact/applicationList/index.vue'], /app-main :deep\(\.avatar-wrapper\)[\s\S]*?width:\s*48px\s*!important[\s\S]*?border-radius:\s*16px/, 'application rows must preserve the reference 48px rounded-square avatar')
assert.match(sources['pages/contact/applicationList/index.vue'], /function applicationTime[\s\S]*?applicationTimestamp/, 'application timestamps must use the shared normalized request time')
assert.match(read('utils/application.mjs'), /normalizeApplicationTimestamp[\s\S]*?Number\.isFinite/, 'application timestamps must fail safely for malformed values')
assert.match(sources['pages/contact/groupList/index.vue'], /v-model="keyword"[\s\S]*?v-for="group in filteredGroups"/, 'group list must search and render the real group dataset')
assert.match(sources['pages/contact/groupList/index.vue'], /group-item[\s\S]*?min-height:\s*64px[\s\S]*?avatar-wrapper[\s\S]*?width:\s*44px\s*!important/, 'group list must preserve the reference compact long-list geometry')
assert.match(sources['pages/contact/friendList/index.vue'], /friendSections[\s\S]*?class="friend-section"[\s\S]*?class="friend-item"/, 'friend list must group the real searchable dataset for long-list compatibility')
assert.match(sources['pages/contact/friendList/index.vue'], /contactStore\.getFriendList\(\)[\s\S]*?goUserCard/, 'friend list presentation must preserve real direct-load and profile navigation behavior')
assert.match(sources['pages/contact/friendList/index.vue'], /\.friend-item\s*\{[^}]*min-height:\s*64px[\s\S]*?avatar-wrapper\)[^}]*width:\s*44px\s*!important/, 'friend list must preserve the reference compact row and avatar geometry')
assert.match(sources['pages/discover/article/index.vue'], /class="article-card"[\s\S]*?class="article-header"[\s\S]*?class="article-content"[\s\S]*?class="article-footer"/, 'discover article must preserve the reference modal-card reading hierarchy')
assert.match(read('pages/discover/index/index.vue'), /<NavBar title="发现" :showBack="false"[\s\S]*?class="discover-browser-search"[\s\S]*?openBrowser/, 'discover must use the shared primary-page title while preserving DApp search')
assert.match(sources['pages/discover/article/index.vue'], /getDiscoverArticle[\s\S]*?query\.id/, 'discover article presentation must preserve the real configured article routing')
assert.match(sources['pages/discover/article/index.vue'], /\.article-card\s*\{[^}]*border-radius:\s*32px[\s\S]*?\.article-title\s*\{[^}]*font-size:\s*20px/, 'discover article must preserve the reference 32px card and reading title geometry')
assert.match(sources['pages/discover/browser/index.vue'], /class="browser-chrome"[\s\S]*?class="address-shell"[\s\S]*?class="browser-start"[\s\S]*?class="web-stage"/, 'discover browser must preserve chrome, address, start, and web-content hierarchy')
assert.match(sources['pages/discover/browser/index.vue'], /normalizeTarget[\s\S]*?historyItems[\s\S]*?remember\(target\)[\s\S]*?openExternal/, 'discover browser presentation must preserve URL normalization, history, recents, and external fallback')
assert.match(sources['pages/discover/browser/index.vue'], /\.chrome-button,\.address-submit\s*\{[^}]*min-width:\s*44px[^}]*min-height:\s*44px/, 'discover browser toolbar controls must preserve 44px touch targets')
assert.match(sources['pages/profile/editInfo/index.vue'], /class="avatar-section"[\s\S]*?class="fields"[\s\S]*?class="profile-save"/, 'profile editing must preserve the reference avatar, field, and save hierarchy')
assert.match(sources['pages/profile/editInfo/index.vue'], /upload_avatar[\s\S]*?updateProfile[\s\S]*?setSelfInfo/, 'profile editing must preserve real avatar, business profile, and IM profile writes')
assert.match(sources['pages/profile/editInfo/index.vue'], /updateProfile[\s\S]*?try\s*\{[\s\S]*?await setSelfInfo\(imData\)[\s\S]*?catch/, 'profile saving must not fail after the business profile was saved when OpenIM is unavailable')
assert.match(read('store/user.js'), /Promise\.allSettled\([\s\S]*?sdkGetSelfUserInfo\(\)[\s\S]*?getProfile\(\)/, 'profile refresh must load business profile independently when OpenIM is unavailable')
assert.match(sources['pages/profile/editInfo/index.vue'], /avatar-wrapper[\s\S]*?width:\s*80px\s*!important[\s\S]*?box-shadow:\s*0 0 0 4px #dbeafe/, 'profile editing must preserve the reference 80px ringed avatar without changing its runtime box')
assert.match(sources['pages/login/register.vue'], /input-label[\s\S]*?border-bottom:\s*2px solid #2563eb/, 'register labels must use the reference brand underline')
assert.match(sources['pages/login/register.vue'], /input-item[\s\S]*?border:\s*0/, 'register fields must not render a redundant outer frame')
assert.match(sources['pages/login/register.vue'], /registerByEmail[\s\S]*?sendRegistrationCode[\s\S]*?await completeAppAuthentication\(data\)/, 'register presentation must preserve email verification and the shared complete IM authentication flow')
assert.doesNotMatch(sources['pages/login/register.vue'], /手机号|registerByPhone|registerType/, 'register presentation must not expose phone registration')
assert.match(sources['pages/login/register.vue'], /\.input-field\s*\{[^}]*height:\s*46px[^}]*border-radius:\s*16px[\s\S]*?\.primary-btn\s*\{[^}]*height:\s*52px/, 'register must preserve the reference input and primary-action geometry')
assert.match(sources['pages/login/forgotPassword.vue'], /class="reset-fields"[\s\S]*?class="field-label">邮箱/, 'password recovery must use a labeled email field')
assert.match(sources['pages/login/forgotPassword.vue'], /\.input\s*\{[^}]*height:\s*44px[^}]*border-radius:\s*16px/, 'password recovery fields must preserve the reference rounded input geometry')
assert.match(sources['pages/login/forgotPassword.vue'], /sendResetCode[\s\S]*?resetPassword/, 'password recovery presentation must preserve the real verification and reset APIs')
assert.match(sources['pages/login/index.vue'], /class="logo-section"[\s\S]*?class="form-section"[\s\S]*?class="register-row"/, 'login must preserve the reference brand, form, and registration hierarchy')
assert.match(sources['pages/login/index.vue'], /\.form-section\s*\{[^}]*border-radius:\s*28px[\s\S]*?\.input-control\s*\{[^}]*border-radius:\s*16px[\s\S]*?\.primary-btn\s*\{[^}]*height:\s*52px/, 'login must preserve the reference card, input, and primary-action geometry')
assert.match(sources['pages/login/index.vue'], /await login\([\s\S]*?await completeAppAuthentication\(data\)/, 'login presentation must preserve business login and shared complete IM authentication')
assert.match(read('services/app-authentication.js'), /await loginSDK\(data\.user_id,\s*data\.im_token,[\s\S]*?saveAuthPayload\(data\)/, 'shared completion must authenticate IM before persisting the session; dedicated auth runtime tests cover ownership and failure')
assert.match(sources['pages/profile/settings/index.vue'], /<NavBar title="设置"[\s\S]*?账户与隐私[\s\S]*?登录密码[\s\S]*?隐私管理[\s\S]*?存储管理[\s\S]*?聊天附件缓存[\s\S]*?清除本地数据[\s\S]*?账号操作[\s\S]*?退出当前账号/, 'settings must group account, privacy, storage, and session capabilities')
assert.match(sources['pages/profile/settings/index.vue'], /goPrivacy[\s\S]*?confirmClearAttachmentCache[\s\S]*?clearCache[\s\S]*?handleLogout/, 'settings must preserve its account and storage action chains')
assert.doesNotMatch(sources['pages/profile/settings/index.vue'], /邀请好友|帮助与反馈|goInvite|goHelp|pages\/profile\/(?:invite|help)\/index/, 'invite and help must be exposed only from profile, not duplicated in settings')
assert.match(sources['pages/profile/settings/index.vue'], /class="password-fields"[\s\S]*?class="password-label">当前密码[\s\S]*?class="password-label">新密码/, 'change-password dialog must expose the reference labeled fields')
assert.match(sources['pages/profile/settings/index.vue'], /\.password-dialog\s*\{[^}]*max-width:\s*352px[^}]*border-radius:\s*32px/, 'change-password dialog must preserve the reference modal geometry')
assert.match(sources['pages/profile/settings/index.vue'], /changePassword[\s\S]*?logoutBusiness[\s\S]*?logoutSDK/, 'account security must preserve the real password and logout APIs')
assert.match(sources['pages/profile/settings/index.vue'], /class="app-version">版本 \{\{ appVersionName \}\}/, 'settings must show the current app version')
assert.match(sources['pages/profile/settings/index.vue'], /VERSION_TAP_COUNT = 5/, 'the API origin must stay hidden until five consecutive version taps')
assert.match(sources['pages/profile/settings/index.vue'], /now - lastVersionTapAt > VERSION_TAP_WINDOW_MS[\s\S]*?versionTapCount = 0/, 'slow taps must restart the five-tap sequence')
assert.match(sources['pages/profile/settings/index.vue'], /function currentApiOrigin[\s\S]*?getBusinessUrl/, 'the revealed origin must be the current business API domain')
assert.match(sources['pages/profile/settings/index.vue'], /function revealApiOrigin[\s\S]*?currentApiOrigin/, 'five consecutive taps must reveal the live API origin')
assert.match(sources['pages/profile/privacy/index.vue'], /class="privacy-card"[\s\S]*?在线状态可见性[\s\S]*?谁能邀请我进群[\s\S]*?允许群聊中发起好友添加/, 'privacy must preserve the reference settings hierarchy')
assert.match(sources['pages/profile/privacy/index.vue'], /getPrivacy[\s\S]*?updatePrivacy/, 'privacy presentation must preserve the real read and write APIs')
assert.match(sources['pages/profile/help/index.vue'], /class="help-card faq-card"[\s\S]*?class="help-card feedback-card"/, 'help must preserve the reference FAQ and feedback card hierarchy')
assert.match(sources['pages/profile/help/index.vue'], /submitFeedbackApi[\s\S]*?device_info/, 'help presentation must preserve the real feedback API and device evidence')
assert.match(sources['pages/profile/invite/index.vue'], /class="invite-card"[\s\S]*?class="report-section"[\s\S]*?class="records-section"[\s\S]*?class="invite-guide"/, 'invite must preserve the reference hero, report, records, and guide hierarchy')
assert.match(sources['pages/profile/invite/index.vue'], /getInviteInfo[\s\S]*?uni\.setClipboardData/, 'invite presentation must preserve the real invite API and clipboard actions')
assert.match(sources['pages/profile/invite/index.vue'], /\.invite-card,\.report-section,\.records-section,\.invite-guide\s*\{[^}]*border-radius:\s*32px[\s\S]*?\.invite-brand\s*\{[^}]*width:\s*56px/, 'invite must preserve the reference 32px cards and 56px hero symbol')
assert.doesNotMatch(read('pages.json'), /pages\/(?:wallet|redPacket)\//, 'removed wallet and red-packet pages must not remain registered')
assert.doesNotMatch(sources['pages/conversation/singleSettings/index.vue'], /客服会话固定置顶|isCustomerService/, 'customer-service conversations must use ordinary pin controls')
console.log(`Secondary page presentation contract: PASS (${targets.length} files)`)
