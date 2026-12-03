import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const read = (relative) => readFileSync(path.join(root, relative), 'utf8')
const conversationPage = read('pages/conversation/list/index.vue')
const conversationStyles = read('pages/conversation/list/message-list-reference.css')
const pages = {
  login: read('pages/login/index.vue'),
  conversations: `${conversationPage}\n${conversationStyles}`,
  contacts: read('pages/contact/index/index.vue'),
  profile: read('pages/profile/index/index.vue'),
  profileEdit: read('pages/profile/editInfo/index.vue'),
  discover: read('pages/discover/index/index.vue'),
  discoverApi: read('api/discover.js'),
  browser: read('pages/discover/browser/index.vue'),
  conversationStore: read('store/conversation.js'),
  contactStore: read('store/contact.js'),
  conversationUtils: read('utils/imCommon.js'),
}

for (const [name, source] of Object.entries(pages).filter(([name]) => !['discoverApi', 'conversationStore', 'contactStore', 'conversationUtils'].includes(name))) {
  assert.doesNotMatch(source, /#f46f4c|rgba\(244\s*,\s*111\s*,\s*76|#e36545|#d95c3e/i, `${name} still contains coral branding`)
  assert.match(source, /100dvh/, `${name} does not use dynamic viewport height`)
  assert.ok(source.includes('var(--im-'), `${name} does not consume shared LINKX tokens`)
}

assert.doesNotMatch(pages.conversations, /搜索联系人或聊天记录/, 'conversation search must not promise unsupported message search')
assert.match(pages.conversations, /class="search-placeholder">搜索</, 'conversation search must use the compact reference label')
assert.match(pages.conversations, /\(conversationLoadStatus !== 'ready' \|\| isSyncing\) && conversationList\.length === 0[\s\S]*?conversation-skeleton-row/, 'the inbox must show skeleton rows until both loading and IM sync complete')
assert.match(pages.conversations, /conversationLoadStatus === 'ready' && !isSyncing && conversationList\.length === 0[\s\S]*?<EmptyState text="暂无消息"/, 'the inbox empty state must appear only after a confirmed empty result and completed IM sync')
assert.match(pages.conversations, /const \{ isSyncing \} = storeToRefs\(userStore\)/, 'the inbox must observe the durable IM sync state')
assert.match(pages.conversations, /\.header-icon-button[\s\S]*?min-width:\s*38px[\s\S]*?min-height:\s*38px/, 'conversation header actions must preserve the redesign reference control scale')
assert.match(pages.conversations, /class="quick-action-popover"[\s\S]*?添加好友[\s\S]*?发起群聊/, 'conversation add control must use the reference header popover business')
assert.doesNotMatch(pages.conversations, /class="quick-action-popover"[\s\S]*?扫一扫/, 'unsupported scan business must stay out of the reference popover')
assert.match(pages.conversations, /function showActions\(\)[\s\S]*?showQuickActions\.value = true/, 'conversation add action must open the reference popover')
assert.match(pages.conversations, /function closeQuickActions\(\)[\s\S]*?showQuickActions\.value = false/, 'conversation popover backdrop must close the menu')
assert.match(pages.conversations, /class="new-chat-dialog"[\s\S]*?发起新会话[\s\S]*?联系人名称 \/ 昵称[\s\S]*?确认发起/, 'conversation compose action must use the reference new-chat dialog')
assert.match(pages.conversations, /function confirmNewConversation\(\)[\s\S]*?friendList\.value\.filter[\s\S]*?startSingleConversation[\s\S]*?openNewConversation/, 'new-chat dialog must resolve against real friends and fall back to real contact selection')
assert.match(pages.conversations, /async function startSingleConversation[\s\S]*?getOneConversation[\s\S]*?conversationStore\.setCurrentConversation/, 'conversation compose action must start a real IM conversation')
assert.match(pages.conversations, /function openNewConversation\(initialKeyword = ''\)[\s\S]*?contactChoose[\s\S]*?keyword=/, 'ambiguous new-chat searches must continue into the real filtered contact chooser')
assert.match(pages.conversations, /class="edit-action-bar"[\s\S]*?取消全选[\s\S]*?标记已读[\s\S]*?deleteSelectedConversations/, 'conversation edit mode must preserve the reference bulk action bar')
assert.match(pages.conversations, /class="selection-checkbox"[\s\S]*?reference-check\.png/, 'conversation edit mode must expose the reference selection control')
assert.match(pages.conversations, /function markSelectedAsRead\(\)[\s\S]*?Promise\.allSettled[\s\S]*?markConversationMessageAsRead/, 'bulk mark-as-read must call the real IM API')
assert.match(pages.conversations, /function deleteSelectedConversations\(\)[\s\S]*?deleteConversationAndDeleteAllMsg/, 'bulk deletion must call the real IM API')
assert.match(pages.contacts, /\.add-icon[\s\S]*?min-width:\s*44px[\s\S]*?min-height:\s*44px/, 'contact add shell must compensate to a >=44 CSS px runtime target')
assert.match(pages.contacts, /v-model="searchKeyword"[\s\S]*?placeholder="搜索好友、群组"/, 'contacts must expose the redesign reference search field')
assert.match(pages.contacts, /class="quick-actions"[\s\S]*?新的好友[\s\S]*?入群申请[\s\S]*?群聊与频道/, 'contacts must preserve all real LINKX quick destinations in the reference row treatment')
assert.match(pages.contacts, /const filteredFriendList = computed[\s\S]*?friend\.remark[\s\S]*?friend\.friendUserID/, 'contact search must filter the real friend dataset')
assert.match(pages.conversations, /class="message-header"[\s\S]*?class="header-edit"[\s\S]*?class="header-title">聊天[\s\S]*?class="header-actions"/, 'conversations must use the compact chat header hierarchy')
assert.match(pages.conversations, /aria-label="添加联系人" @click="showActions"[\s\S]*?aria-label="写新消息" @click="showNewConversationComposer"/, 'conversation header actions must preserve the reference add-menu and compose-dialog responsibilities')
assert.match(pages.conversations, /:size="108"/, 'conversation avatars must preserve the reference list scale')
assert.match(pages.conversations, /class="delivery-status"/, 'outgoing conversations must expose a compact delivery cue')
assert.match(pages.conversations, /class="item-meta"[\s\S]*?class="badge"/, 'conversation unread state must stay right-aligned instead of covering the avatar')
assert.match(pages.conversations, /function isConversationMentioningMe[\s\S]*?SessionType\.Group[\s\S]*?unreadCount[\s\S]*?isAtSelf === true[\s\S]*?atUserList\.includes\(selfUserID\)/, 'unread group conversations must identify mentions from OpenIM metadata')
assert.match(pages.conversations, /class="mention-me-label">\[有人@我\][\s\S]*?\.item-msg-line\.mentions-me \.item-msg[\s\S]*?color:#1558ff/, 'group mentions must have a distinct brand-blue inbox label and preview')
assert.match(pages.conversations, /\.item-time\.unread[\s\S]*?font-weight:\s*500[\s\S]*?\.badge[\s\S]*?min-width:\s*20px/, 'unread conversations must use the reference time and badge hierarchy')
assert.match(pages.conversations, /avatar-wrapper[\s\S]*?border-radius:\s*50%/, 'conversation avatars must use the familiar circular mobile IM treatment')
assert.match(pages.contacts, /:size="88"/, 'contact avatars must render at the reference 44 CSS px scale')
assert.match(pages.contacts, /avatar-wrapper[\s\S]*?width:\s*44px\s*!important[\s\S]*?height:\s*44px\s*!important/, 'contact avatar runtime geometry must stay 44 CSS px across viewport widths')
assert.match(pages.contacts, /\.friend-item[\s\S]*?min-height:\s*64px[\s\S]*?padding:\s*10px[\s\S]*?border-radius:\s*16px/, 'contact rows must use the compact redesign reference geometry for long datasets')
assert.match(pages.contacts, /\.friend-name[\s\S]*?font-size:\s*15px[\s\S]*?\.friend-subtitle[\s\S]*?font-size:\s*12px/, 'contact rows must preserve the redesign reference text hierarchy')
assert.match(pages.contacts, /\.friend-item-hover[\s\S]*?transform:\s*scale\(\.99\)/, 'contact rows must preserve the reference press feedback')
assert.doesNotMatch(pages.contacts, /friend-account[^>]*>[\s\S]{0,120}(?:friend\.friendUserID|friend\.userID)/, 'contact rows must not expose internal IM identifiers as account badges')
assert.match(pages.discover, /class="discover-browser-search"[\s\S]*?reference-globe\.png[\s\S]*?class="browser-input"/, 'discover must use the integrated browser search header')
assert.doesNotMatch(pages.profile, /UID|我的钱包|goWallet/, 'profile must not expose internal identity or unavailable wallet entry')
for (const destination of ['邀请好友', '设置', '帮助与反馈']) {
  assert.ok(pages.profile.includes(destination), `profile must expose ${destination} directly`)
}
assert.doesNotMatch(pages.profile, /隐私管理|goPrivacy|pages\/profile\/privacy\/index/, 'privacy must be exposed only from settings, not duplicated on profile')
assert.match(pages.profile, /LINKX号[\s\S]*?registration_no/, 'profile must present the numeric public LINKX number')
assert.match(pages.profileEdit, /aria-label="复制 LINKX号"[\s\S]*?@click="copyRegistrationNo"/, 'profile editing must expose an explicit LINKX number copy action')
assert.match(pages.profileEdit, /function copyRegistrationNo\(\)[\s\S]*?selfInfo\.value\.registration_no[\s\S]*?uni\.setClipboardData[\s\S]*?LINKX号已复制/, 'profile editing must copy the public LINKX number through the cross-platform clipboard API')
assert.match(pages.profileEdit, /注册账号（手机号或邮箱）[\s\S]*?registrationAccount[\s\S]*?maskRegistrationAccount/, 'profile editing must show the private registration account through the shared masking policy')
assert.match(pages.profile, /\.user-card[\s\S]*?padding:\s*20px[\s\S]*?border-radius:\s*28px/, 'profile card must use the redesign reference geometry')
assert.match(pages.profile, /user-card :deep\(\.avatar-wrapper\)[\s\S]*?width:\s*64px\s*!important[\s\S]*?height:\s*64px\s*!important/, 'profile avatar runtime geometry must stay 64 CSS px across viewport widths')
assert.match(pages.profile, /\.menu-section[\s\S]*?border-radius:\s*24px/, 'profile groups must use the redesign reference card radius')
assert.match(pages.profile, /\.menu-icon[\s\S]*?width:\s*44px[\s\S]*?height:\s*44px[\s\S]*?border-radius:\s*16px/, 'profile menu icons must preserve the redesign reference scale')
assert.match(pages.profile, /\.menu-title[\s\S]*?font-size:\s*15px[\s\S]*?font-weight:\s*600[\s\S]*?\.menu-description[\s\S]*?font-size:\s*12px/, 'profile menu copy must preserve the redesign reference hierarchy')
assert.doesNotMatch(pages.profile, /在线客服|openCustomerService|getCustomerServiceUserIDs|customerOpening/, 'profile must not expose the retired customer-service entry')
assert.match(pages.contactStore, /filter\(\(item\) => !isCustomerServiceFriend\(item\)\)/, 'customer-service accounts must stay out of personal contacts')
assert.doesNotMatch(pages.conversationStore, /ensureCustomerServiceConversations|getOneConversation\(\{ sourceID: userID/, 'inbox loading must not auto-create service conversations')
assert.doesNotMatch(pages.conversationUtils, /isCustomerServiceConversation|customerRank|isCustomerService:\s*true/, 'service conversations must not receive special pin or rank behavior')

for (const source of [pages.contacts, pages.profile]) {
  assert.doesNotMatch(source, /<text\s+class="menu-icon">[^<]{1,3}<\/text>/, 'single-character menu icons are not allowed')
}

assert.match(pages.discover, /class="reference-app-hint"[\s\S]*?class="reference-app-section"[\s\S]*?class="reference-app-list"/, 'discover page must preserve the reference managed-application hierarchy')
assert.match(pages.discover, /最新资讯/, 'discover page must expose news content')
assert.match(pages.discover, /getDiscoverApps/, 'discover applications must be loaded from the backend')
assert.match(pages.discoverApi, /\/front\/api\/discover\/apps/, 'discover API must use the managed application directory endpoint')
assert.match(pages.discoverApi, /\/front\/api\/discover\/news/, 'discover API must expose the collected blockchain-news endpoint')
assert.match(pages.discover, /app\?\.target_url/, 'discover applications must use the backend target URL')
assert.match(pages.discover, /输入网址或搜索 DApp/, 'discover page must expose the reference browser search prompt')
assert.match(pages.discover, /pages\/discover\/browser\/index/, 'discover search must open the LINKX browser')
assert.match(pages.discover, /browser\/index\?url=/, 'managed applications must open inside the LINKX browser')
assert.match(pages.discover, /getDiscoverAds/, 'discover page must load backend-managed advertising')
assert.match(pages.discover, /getDiscoverNews/, 'discover page must load the daily blockchain-news feed')
assert.match(pages.discover, /class="news-list"[\s\S]*?v-for="ad in discoverAds"[\s\S]*?v-for="news in discoverNews"[\s\S]*?v-for="article in fallbackArticles"/, 'discover advertising, collected news, and fallback articles must share the reference news hierarchy')
assert.match(pages.discover, /fallbackArticles[\s\S]*?discoverNews\.value\.length\s*\?\s*\[\]\s*:\s*discoverArticles/, 'discover must retain built-in articles while the remote feed is unavailable')
assert.match(pages.discover, /linkx:\\\/\\\/article/, 'discover advertising must support internal article targets')
  assert.match(pages.discover, /\.reference-app-item\s*\{[^}]*min-height:\s*84px[\s\S]*?\.news-item\s*\{[^}]*min-height:\s*84px/, 'discover managed content must preserve the reference card geometry')

assert.match(pages.browser, /LINKX 浏览器/, 'browser page must expose its product identity')
assert.match(pages.browser, /class="address-input"/, 'browser page must expose an address field')
assert.match(pages.browser, /goBack/, 'browser page must support back navigation')
assert.match(pages.browser, /goForward/, 'browser page must support forward navigation')
assert.match(pages.browser, /reload/, 'browser page must support reload')
assert.match(pages.browser, /openExternal/, 'browser page must support external opening')
assert.match(pages.browser, /document\.body\.classList\.add\('linkx-browser-open'\)/, 'H5 browser must mark the document while its detached iframe is active')
assert.match(pages.browser, /body\.linkx-browser-open > iframe[\s\S]*?z-index:\s*10001/, 'the detached uni-app iframe must render above the full-screen browser surface')
assert.match(pages.browser, /\^https\?:\\\/\\\//, 'browser must preserve explicit HTTP and HTTPS targets')
assert.match(pages.browser, /https:\/\/www\.bing\.com\/search\?q=/, 'browser must route keywords to search')

console.log('Primary page presentation contract: PASS')
