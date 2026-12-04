<template>
  <section ref="workspace" class="desktop-messages" aria-label="消息工作区">
    <aside class="inbox" aria-label="会话列表">
      <header class="inbox-heading"><h1>消息 <span>{{ conversations.length }}</span></h1><button class="icon-button" aria-label="发起聊天" title="发起聊天" @click="navigate('/pages/contact/index/index')"><svg viewBox="0 0 24 24"><path d="M12 5v14M5 12h14" /></svg></button></header>
      <label class="inbox-search"><svg viewBox="0 0 24 24"><circle cx="10.5" cy="10.5" r="6.5" /><path d="m16 16 4 4" /></svg><input v-model="search" aria-label="搜索会话" placeholder="搜索会话" /><button v-if="search" aria-label="清除搜索" @click="search = ''">×</button></label>
      <div class="inbox-filters" aria-label="筛选会话"><button :class="{ selected: !onlyUnread }" :aria-pressed="!onlyUnread" @click="onlyUnread = false">全部</button><button :class="{ selected: onlyUnread }" :aria-pressed="onlyUnread" @click="onlyUnread = true">未读 <span v-if="unreadConversations">{{ unreadConversations }}</span></button><button :disabled="inboxBusy" :aria-pressed="selectingInbox" @click="selectingInbox = !selectingInbox; selectedConversations = []">{{ selectingInbox ? '完成' : '管理' }}</button></div>
      <div v-if="selectingInbox" class="inbox-batch"><span>已选 {{selectedConversations.length}}</span><button :disabled="inboxBusy || !selectedConversations.length" @click="batchConversations('read')">标记已读</button><button :disabled="inboxBusy || state.sending || !selectedConversations.length" @click="batchConversations('delete')">删除</button></div>
      <p v-if="inboxError" class="list-state" role="alert">{{inboxError}} <button class="text-button" @click="refreshInbox">重试</button></p>
      <button v-if="systemNotice && !selectingInbox && !search" type="button" class="system-notice" @click="openSystemNotice"><span class="system-notice-mark">通知</span><span class="system-notice-copy"><strong>系统通知</strong><span>{{ systemNotice.body || '暂无新通知' }}</span></span><span v-if="noticeBadge > 0" class="unread-badge">{{ noticeBadge > 99 ? '99+' : noticeBadge }}</span><span v-else class="pinned-label">置顶</span></button>
      <div class="conversation-scroll">
        <p v-if="userStore.isSyncing && !conversations.length" class="list-state" role="status">正在同步消息…</p>
        <div v-else-if="conversationStore.conversationLoadStatus === 'error' && !conversations.length" class="list-state"><p>暂时无法加载会话</p><button class="text-button" @click="refreshInbox">重新加载</button></div>
        <p v-else-if="!filteredConversations.length" class="list-state">{{ search ? '没有找到相关会话' : onlyUnread ? '没有未读消息' : '暂无会话，从通讯录开始聊天吧' }}</p>
        <button v-for="conversation in filteredConversations" :key="conversation.conversationID" class="conversation-item" :class="{ current: currentID === conversation.conversationID, 'batch-selected': selectedConversations.includes(conversation.conversationID) }" :aria-pressed="selectingInbox ? selectedConversations.includes(conversation.conversationID) : undefined" :aria-current="currentID === conversation.conversationID ? 'true' : undefined" @click="selectingInbox ? toggleConversation(conversation.conversationID) : selectConversation(conversation)">
          <span class="avatar" :class="{ 'group-avatar': Number(conversation.conversationType) === 3 }"><img v-if="avatarURL(conversation.faceURL)" :src="avatarURL(conversation.faceURL)" alt="" @error="hideBrokenImage" /><span v-else>{{ initials(conversation.showName) }}</span></span>
          <span class="conversation-copy"><span class="conversation-topline"><strong>{{ conversation.showName || '未命名会话' }}</strong><time>{{ timeLabel(conversation.latestMsgSendTime) }}</time></span><span class="conversation-bottomline"><span class="conversation-preview"><b v-if="state.drafts[conversation.conversationID]" class="draft-label">[草稿] </b>{{ state.drafts[conversation.conversationID] || conversationPreview(conversation) }}</span><span v-if="conversation.unreadCount" class="unread-badge" :aria-label="`${conversation.unreadCount} 条未读`">{{ Number(conversation.unreadCount) > 99 ? '99+' : conversation.unreadCount }}</span><span v-else-if="conversation.isPinned" class="pinned-label" title="已置顶">置顶</span></span></span>
        </button>
        <button v-if="inboxMore" class="text-button inbox-more" :disabled="inboxBusy" @click="loadMoreConversations">{{inboxBusy?'加载中…':'加载更多会话'}}</button>
      </div>
      <footer class="inbox-footer"><span>{{ userStore.isSyncing ? '消息同步中' : '与手机端使用同一账号和会话' }}</span><button class="text-button" :disabled="conversationStore.conversationLoadStatus === 'loading'" @click="refreshInbox">刷新</button></footer>
    </aside>

    <main v-if="state.conversation" class="thread" aria-label="当前聊天">
      <header class="thread-heading"><div class="thread-title"><h2>{{ state.conversation.showName || '未命名会话' }}</h2><p>{{ headerSubtitle }}</p></div><div class="thread-actions"><button v-if="canCall" class="icon-button" title="语音通话" aria-label="发起语音通话" :disabled="calling" @click="startCall('c101')"><svg viewBox="0 0 24 24"><path d="M7 3H4a1 1 0 0 0-1 1c0 9.4 7.6 17 17 17a1 1 0 0 0 1-1v-3l-5-2-2 2a14 14 0 0 1-7-7l2-2-2-5Z" /></svg></button><button v-if="canCall" class="icon-button" title="视频通话" aria-label="发起视频通话" :disabled="calling" @click="startCall('c100')"><svg viewBox="0 0 24 24"><rect x="3" y="5" width="12" height="14" rx="3" /><path d="m15 9 6-4v14l-6-4" /></svg></button><button class="icon-button" title="聊天记录" aria-label="查找聊天记录" :aria-expanded="showSearch" :disabled="!sdkReady" @click="showSearch = !showSearch"><svg viewBox="0 0 24 24"><circle cx="10.5" cy="10.5" r="6.5" /><path d="m16 16 4 4" /></svg></button><button class="icon-button" title="聊天设置" aria-label="打开聊天设置" @click="openSettings"><svg viewBox="0 0 24 24"><circle cx="5" cy="12" r="1" /><circle cx="12" cy="12" r="1" /><circle cx="19" cy="12" r="1" /></svg></button></div></header>
      <div v-if="groupAnnouncement" class="announcement"><span>群公告</span><p>{{ groupAnnouncement }}</p><button class="text-button" @click="showAnnouncement">查看</button></div>
      <div v-if="notice" class="feedback" role="status">{{ notice }}<button aria-label="关闭提示" @click="notice = ''">×</button></div>
      <div ref="messageViewport" class="message-viewport" @scroll="trackScroll">
        <div class="history-control"><button v-if="state.hasMore" class="text-button" :disabled="state.loadingEarlier" @click="loadEarlier">{{ state.loadingEarlier ? '正在加载…' : '查看更早消息' }}</button><span v-else-if="state.status === 'ready' && state.messages.length">{{ state.messages.length >= 600 ? '已展示最近 600 条消息' : '以上是当前可查看的消息' }}</span></div>
        <p v-if="state.status === 'loading' && !state.messages.length" class="thread-state" role="status">正在加载消息…</p>
        <div v-else-if="state.status === 'error'" class="thread-state"><p>{{ state.error }}</p><button class="text-button" @click="reloadHistory">重新加载</button></div>
        <div v-else-if="!state.messages.length" class="thread-state"><h3>还没有消息</h3><p>发一条消息开始聊天。</p></div>
        <template v-for="(message, index) in visibleMessages" :key="messageID(message)">
          <p v-if="showMessageTime(index)" class="message-time"><time>{{ messageTime(message.sendTime || message.createTime) }}</time></p>
          <p v-if="isNoticeMessage(message)" class="system-message">{{ preview(message) }}</p>
          <article v-else class="message-row" :data-message-id="messageID(message)" :class="{ self: isSelf(message), 'search-highlight': highlightedMessage === messageID(message) }">
            <button class="avatar message-avatar" :aria-label="`查看 ${message.senderNickname || '用户'} 的资料`" @click="openUser(message.sendID)"><img v-if="avatarURL(message.senderFaceUrl)" :src="avatarURL(message.senderFaceUrl)" alt="" @error="hideBrokenImage" /><span v-else>{{ initials(message.senderNickname || (isSelf(message) ? userStore.selfInfo.nickname : state.conversation.showName)) }}</span></button>
            <div class="message-column"><span v-if="isGroup && !isSelf(message)" class="sender-name">{{ message.senderNickname || '群成员' }}</span>
              <div class="message-bubble" :class="{ 'media-bubble': [102, 104].includes(message.contentType), 'packet-message-bubble': Boolean(ordinaryPacketCard(message)) }">
                <template v-if="message.contentType === 102"><a v-if="mediaURL(message)" :href="mediaURL(message)" target="_blank" rel="noopener noreferrer" aria-label="打开原图"><img class="message-image" :src="imagePreviewURL(message)" alt="图片消息" loading="lazy" @load="onMediaLayout" @error="markMediaFailed(message)" /></a><span v-else>图片暂时无法查看</span></template>
                <template v-else-if="message.contentType === 104"><video v-if="mediaURL(message)" :src="mediaURL(message)" :poster="avatarURL(message.videoElem?.snapshotUrl)" controls preload="none" playsinline @play="pauseOtherMedia($event)" @loadedmetadata="onMediaLayout" @error="markMediaFailed(message)" /><span v-else>视频暂时无法播放</span></template>
                <template v-else-if="message.contentType === 103"><div class="audio-caption">语音消息 · {{ Number(message.soundElem?.duration || 0) }} 秒</div><audio v-if="mediaURL(message)" :src="mediaURL(message)" controls preload="none" @play="pauseOtherMedia($event)" @error="markMediaFailed(message)" /><span v-else>语音暂时无法播放</span></template>
                <template v-else-if="message.contentType === 105"><a v-if="mediaURL(message)" class="file-card" :href="mediaURL(message)" target="_blank" rel="noopener noreferrer" :download="message.fileElem?.fileName"><svg viewBox="0 0 24 24"><path d="M14 3H5v18h14V8l-5-5Zm0 0v6h5M8 13h8M8 17h6" /></svg><span><strong>{{ message.fileElem?.fileName || '文件' }}</strong><small>{{ fileSize(message.fileElem?.fileSize) }} · 打开文件</small></span></a><span v-else>{{ message.fileElem?.fileName || '文件' }} · 文件暂时无法打开</span></template>
                <button v-else-if="isMeetingInviteMessage(message) && hasProjectFeature(userStore.selfInfo, 'meeting')" class="invite-card" @click="openMeeting(message)"><span class="invite-label">会议邀请</span><strong>{{ getCustomMessageData(message).title || 'Halo 会议' }}</strong><span>会议号 {{ getCustomMessageData(message).meeting_code }}</span><b>查看会议 →</b></button>
                <button v-else-if="isLiveInviteMessage(message) && hasProjectFeature(userStore.selfInfo, 'live')" class="invite-card" @click="navigate(`/pages/live/watch?stream_id=${encodeURIComponent(getCustomMessageData(message).stream_id)}`)"><span class="invite-label">直播邀请</span><strong>{{ getCustomMessageData(message).title || 'Halo 直播' }}</strong><b>进入观看 →</b></button>
                <template v-else-if="message.contentType === 114"><blockquote>{{ preview(parseIMContainer(message.quoteElem?.quoteMessage)) }}</blockquote><span class="message-text">{{ message.quoteElem?.text || '' }}</span></template>
                <OrdinaryPacketCard v-else-if="ordinaryPacketCard(message)" :card="ordinaryPacketCard(message)" @open="openOrdinaryPacket" />
                <DesktopRichMessage v-else-if="[107,108,109,115].includes(message.contentType) || isStickerCustomMessage(message) || callRecordPresentation(message)" :message="message" :can-redial="canCall && !calling && !readOnlyReason" @user="openUser" @call="startCall" />
                <span v-else class="message-text">{{ preview(message) }}</span>
              </div>
              <div v-if="isSelf(message)" class="message-delivery" :class="{ failed: Number(message.status) === 3 }"><span>{{ deliveryLabel(message) }}</span><button v-if="Number(message.status) === 3 && !readOnlyReason" class="text-button" :disabled="state.sending" @click="retryMessage(message)">重试</button></div>
              <p v-if="Number(message.status) === 3 && message.failureReason && message.failureReason !== '发送失败'" class="message-failure">{{ message.failureReason }}</p>
            </div>
            <div class="message-tools"><button v-if="!readOnlyReason" aria-label="引用消息" title="引用消息" @click="quoteMessage(message)">引用</button><button v-if="[101,106,114].includes(message.contentType)" aria-label="复制消息" title="复制消息" @click="copyMessage(message)">复制</button><button v-if="!forwardMessageReason(message, state.account)" aria-label="转发消息" title="转发消息" @click="openForward(message)">转发</button><button v-if="canRevoke(message)" :disabled="revoking === messageID(message)" aria-label="撤回消息" title="撤回消息" @click="revokeMessage(message)">撤回</button><button aria-label="更多消息操作" @click="actionID = messageID(message)">更多</button><button v-if="!forwardMessageReason(message,state.account)" :aria-pressed="selectedMessages.includes(messageID(message))" aria-label="选择消息" @click="toggleMessage(message)">{{selectedMessages.includes(messageID(message))?'已选':'多选'}}</button></div>
          </article>
        </template>
      </div>
      <button v-if="newMessages" class="new-message-jump" @click="scrollToLatest">{{ newMessages }} 条新消息 ↓</button>
      <div v-if="selectedMessages.length" class="message-selection"><span>已选 {{selectedMessages.length}} 条</span><button @click="openBatchForward('individual')">逐条转发</button><button @click="openBatchForward('merge')">合并转发</button><button @click="selectedMessages = []">取消选择</button></div>
      <div v-if="readOnlyReason" class="readonly-panel" role="status"><svg viewBox="0 0 24 24"><rect x="5" y="10" width="14" height="11" rx="2" /><path d="M8 10V7a4 4 0 0 1 8 0v3" /></svg><span>{{ readOnlyReason }}</span><button v-if="groupStatus === 'unavailable'" class="text-button" @click="refreshGroup">重试</button></div>
      <form v-else class="composer" @submit.prevent="submitMessage">
        <div v-if="canSendOrdinary" class="composer-extra-tools">
          <button v-if="canSendOrdinary" type="button" @click="sendOrdinary">发红包</button>
        </div>
        <div class="composer-tools"><button type="button" class="icon-button" :aria-expanded="showEmoji" aria-label="选择表情" title="表情" @click="showEmoji = !showEmoji"><svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="9" /><path d="M8 14a4 4 0 0 0 8 0M8 9h.01M16 9h.01" /></svg></button><button type="button" class="icon-button" :disabled="state.sending" aria-label="选择图片" title="发送图片" @click="imageInput?.click()"><svg viewBox="0 0 24 24"><rect x="3" y="3" width="18" height="18" rx="3" /><circle cx="8" cy="8" r="1" /><path d="m3 17 6-6 4 4 3-3 5 5" /></svg></button><button type="button" class="icon-button" :disabled="state.sending" aria-label="选择文件" title="发送文件" @click="fileInput?.click()"><svg viewBox="0 0 24 24"><path d="m8 12 6-6a3 3 0 0 1 4 4l-8 8a5 5 0 0 1-7-7l9-9M6 14l7-7" /></svg></button><button type="button" class="icon-button" :disabled="state.sending" aria-label="录制语音" title="录制语音" :aria-expanded="showVoice" @click="toggleVoice"><svg viewBox="0 0 24 24"><rect x="9" y="3" width="6" height="12" rx="3" /><path d="M5 10v2a7 7 0 0 0 14 0v-2M12 19v3M8 22h8" /></svg></button><button v-if="isGroup" type="button" class="icon-button pc-mention-trigger" :disabled="state.sending" aria-label="提醒群成员" title="提醒群成员" :aria-expanded="showMentions" @click="showVoice = false; showEmoji = false; showMentions = !showMentions">@</button><span class="composer-hint">Enter 发送 · Shift + Enter 换行</span><input ref="imageInput" class="hidden-input" type="file" accept="image/*" @change="selectFile($event, 'image')" /><input ref="fileInput" class="hidden-input" type="file" @change="selectFile($event, 'file')" /></div>
        <div class="composer-extra-tools"><button type="button" :disabled="state.sending || videoPreparing" @click="videoInput?.click()">选择视频</button><button type="button" :disabled="state.sending || videoPreparing" @click="showVoice=false;showCamera=!showCamera">拍摄</button><button type="button" :disabled="state.sending" @click="showStickers=!showStickers;showEmoji=false">贴纸</button><span v-if="videoPreparing" role="status">正在读取视频…</span><input ref="videoInput" class="hidden-input" type="file" accept="video/*" aria-label="选择视频文件" @change="selectVideo" /></div>
        <div v-if="showEmoji" class="emoji-panel" aria-label="表情"><button v-for="emoji in emojiList" :key="emoji" type="button" :aria-label="emoji" @click="insertEmoji(emoji)">{{ emoji }}</button></div>
        <div v-if="showStickers" class="sticker-panel" aria-label="贴纸"><button v-for="sticker in stickerList" :key="sticker.id" type="button" :disabled="state.sending" :aria-label="`发送${sticker.name}贴纸`" @click="sendSticker(sticker)"><span>{{sticker.emoji}}</span><small>{{sticker.name}}</small></button></div>
        <DesktopCameraCapture v-if="showCamera" :active="active" :disabled="state.sending || !!readOnlyReason" :context-key="composerContext" @prepared="stageCapture" @close="showCamera=false" />
        <DesktopVoiceRecorder v-if="showVoice" :active="active" :disabled="state.sending || !!readOnlyReason" :context-key="composerContext" @prepared="stageVoice" @close="showVoice = false" />
        <DesktopMentionPicker v-if="showMentions && isGroup" :group-i-d="state.conversation.groupID" :active="active" :context-key="composerContext" :selected="selectedMentions" @pick="pickMention" @remove="removeMention" @close="showMentions = false" />
        <div v-if="selectedMentions.length" class="pc-composer-mentions" aria-label="消息提醒对象"><span>提醒</span><button v-for="member in selectedMentions" :key="member.userID" type="button" :aria-label="`取消提醒 ${member.nickname}`" @click="removeMention(member.userID)">@{{ member.nickname }} ×</button></div>
        <div v-if="state.quote" class="composer-reference"><span>回复 {{ state.quote.senderNickname || '消息' }}：{{ preview(state.quote) }}</span><button type="button" aria-label="取消引用" @click="session.setQuote(null)">×</button></div>
        <div v-if="pendingFile" class="pending-file"><svg viewBox="0 0 24 24"><path d="M14 3H5v18h14V8l-5-5Zm0 0v6h5" /></svg><span><strong>{{ pendingFile.kind === 'sound' ? `语音消息 · ${pendingFile.duration} 秒` : pendingFile.file.name }}</strong><small>{{ fileSize(pendingFile.file.size) }} · {{ state.sending ? '正在发送…' : '等待发送' }}</small></span><button type="button" :disabled="state.sending" aria-label="移除所选文件" @click="removePendingFile">×</button></div>
        <textarea ref="composerInput" :value="state.draft" aria-label="消息内容" :placeholder="pendingFile ? '发送所选附件后可继续发送文字' : '发送消息…'" maxlength="10000" rows="3" @input="setComposerDraft($event.target.value)" @keydown="onComposerKey" @compositionstart="composing = true" @compositionend="composing = false" @paste="onPaste" />
<div class="composer-bottom"><p v-if="state.error && state.status !== 'error'" class="send-error" role="status">{{ state.error }}</p><span v-else class="composer-count">{{ state.draft.length > 8000 ? `${state.draft.length}/10000` : '' }}</span><button type="submit" class="send-button" :disabled="showVoice || showCamera || videoPreparing || state.sending || (!state.draft.trim() && !pendingFile)">{{ state.sending ? '发送中…' : '发送' }}<svg viewBox="0 0 24 24"><path d="m5 12 7-7 7 7M12 5v14" /></svg></button></div>
      </form>
      <DesktopMessageSearch v-if="showSearch" :key="searchTarget" :conversation="state.conversation" :target-i-d="searchTarget" :active="active" :context-key="composerContext" @close="closeSearch" @locate="locateMessage" @user="openUser" @call="startCall" @navigate="navigate" />
      <DesktopForwardDialog v-if="forwardSource" :message="forwardSource" :messages="forwardMessages" :forward-mode="forwardMode" :active="active" :context-key="composerContext" @close="forwardID = ''; forwardBatch=[]" @sent="forwarded" />
      <DesktopMessageActions v-if="actionMessage" :message="actionMessage" :conversation="state.conversation" :summary="preview(actionMessage)" :can-admin="Number(currentMember?.roleLevel) >= 60" :active="active" :context-key="composerContext" @close="actionID=''" @changed="messageActionCompleted" />
      <OrdinaryPacketDialog v-if="ordinaryDialog && active" :key="ordinaryDialog.packetId || 'send'" v-bind="ordinaryDialog"
        @close="ordinaryDialog=null" />
    </main>
    <main v-else class="empty-thread"><div class="empty-symbol"><svg viewBox="0 0 48 48"><path d="M39 28a6 6 0 0 1-6 6H19l-9 7V13a6 6 0 0 1 6-6h17a6 6 0 0 1 6 6v15Z" /><path d="M18 17h13M18 24h9" /></svg></div><h2>每一次连接，都从对话开始</h2><p>选择左侧会话，继续聊天。</p><button class="text-button" @click="navigate('/pages/contact/index/index')">从通讯录发起聊天 →</button></main>
    <div v-if="noticePanel" class="notice-layer" @click.self="noticePanel=false">
      <section class="notice-sheet" role="dialog" aria-modal="true" aria-label="系统通知">
        <header class="notice-sheet-head">
          <div><h2>{{ noticeReading ? (noticeReading.title || '系统通知') : '系统通知' }}</h2><p>{{ noticeReading ? noticeSource(noticeReading) : '平台和项目发出的通知都可以在这里阅读' }}</p></div>
          <div class="notice-sheet-actions">
            <button v-if="!noticeReading" type="button" class="text-button" @click="markAllNotices">全部已读</button>
            <button v-if="noticeReading" type="button" class="text-button" @click="noticeReading=null">返回列表</button>
            <button type="button" class="icon-button" aria-label="关闭" @click="noticePanel=false">×</button>
          </div>
        </header>
        <div v-if="noticeReading" class="notice-detail"><p>{{ noticeReading.body }}</p></div>
        <div v-else class="notice-list">
          <p v-if="!noticeItems.length" class="list-state">暂无通知</p>
          <button v-for="item in noticeItems" :key="item.id" type="button" class="notice-row" @click="openNoticeItem(item)">
            <strong>{{ item.title || '系统通知' }}</strong>
            <span>{{ item.body }}</span>
            <small>{{ noticeSource(item) }}<template v-if="item.unread"> · 未读</template></small>
          </button>
        </div>
      </section>
    </div>
  </section>
</template>

<script setup>
import { computed, nextTick, onBeforeUnmount, onMounted, ref, shallowRef, watch } from 'vue'
import OrdinaryPacketCard from '@/components/OrdinaryPacketCard.vue'
import OrdinaryPacketDialog from '@/components/OrdinaryPacketDialog.vue'
import { ordinaryPacketCard } from '@/api/ordinaryPackets.js'
import { useConversationStore } from '../../store/conversation.js'
import { useUserStore } from '../../store/user.js'
import { useCallStore } from '../../store/call.js'
import { useContactStore } from '../../store/contact.js'
import { IMSDK, IMEvents, getLoginUserIDSync, isIMSessionReady, getConversationHistoryClearBoundary, createTextMessage, createQuoteMessage, createImageMessage, createFileMessage, sendMessage, markConversationMessageAsRead, revokeMessage as sdkRevokeMessage } from '../../composables/useIMSDK.js'
import { extractIMArray, normalizeIMObject, parseIMContainer, unwrapIMData } from '../../utils/imResponse.js'
import { groupAccessMessage } from '../../utils/groupAccess.js'
import { hasProjectFeature } from '../../utils/projectFeatures.js'
import { describeIMError } from '../../utils/imError.js'
import { accessErrorMessage, localCallAccessDenied } from '../../utils/accessError.js'
import { formatConversationTime, formatMessageTime, parseMessageByType, isLiveInviteMessage, isMeetingInviteMessage, getCustomMessageData, isLegacyMinePacket, isStickerCustomMessage } from '../../utils/imCommon.js'
import { isOfficialCustomerService, getIMUserID, isLoggedIn } from '../../utils/storage.js'
import { createDesktopChatSession, messageID, safeMediaURL, shouldSendOnEnter } from '../services/desktopChat.js'
import { callRecordPresentation, desktopNotice, groupReadLabel, groupReadReceiptUpdate } from '../services/desktopMessagePresentation.js'
import * as desktopIM from '../../composables/useIMSDK.js'
import { registerHistoryClearSnapshot } from '../../utils/conversationHistoryClear.js'
import { getAuthSessionID } from '../../utils/storage.js'
import { getAuthoritativeGroupMembership } from '../../api/openim.js'
import { get, post } from '../../api/request.js'
import { createDesktopMentions, activeTextMentions, mergeMentionSelection, mentionErrorMessage } from '../services/desktopMentions.js'
import { forwardMessageReason } from '../services/desktopForward.js'
import DesktopVoiceRecorder from './DesktopVoiceRecorder.vue'
import DesktopMentionPicker from './DesktopMentionPicker.vue'
import DesktopForwardDialog from './DesktopForwardDialog.vue'
import DesktopMessageSearch from './DesktopMessageSearch.vue'
import DesktopCameraCapture from './DesktopCameraCapture.vue'
import DesktopMessageActions from './DesktopMessageActions.vue'
import DesktopRichMessage from './DesktopRichMessage.vue'
import { stickerList, createStickerPayload } from '../../config/stickers.js'
import { inspectDesktopVideo } from '../services/desktopCamera.js'
import { createDesktopDraftStorage, createDesktopInbox } from '../services/desktopInbox.js'

const props = defineProps({ active: { type: Boolean, default: true } })
const systemNotice = ref(null)
const noticePanel = ref(false)
const noticeReading = ref(null)
const noticeBadge = computed(() => Math.max(0, Number(systemNotice.value?.unread_count || 0) + Number(systemNotice.value?.active_count || 0)))
const noticeItems = computed(() => Array.isArray(systemNotice.value?.items) ? systemNotice.value.items : [])
async function loadSystemNotice() {
  try {
    const response = await get('/front/api/system/notices', {}, { silent: true })
    const data = response?.data
    systemNotice.value = data && typeof data === 'object' && !Array.isArray(data) && data.title ? data : null
  } catch { systemNotice.value = null }
}
function noticeSource(item) {
  return ({ platform: '平台', project: '项目', live: '直播' })[String(item?.source || '')] || '通知'
}
async function markNoticeRead(ids) {
  const list = (Array.isArray(ids) ? ids : [ids]).map(Number).filter(n => n > 0)
  if (!list.length) return
  try {
    const response = await post('/front/api/system/notices/read', { ids: list }, { silent: true })
    const data = response?.data
    if (data && typeof data === 'object' && data.title) systemNotice.value = data
    else await loadSystemNotice()
  } catch { await loadSystemNotice() }
}
function openSystemNotice() {
  if (!systemNotice.value) return
  noticePanel.value = true
  noticeReading.value = null
}
async function openNoticeItem(item) {
  if (!item) return
  if (String(item.kind || '') === 'announcement' && Number(item.id) > 0) await markNoticeRead([item.id])
  const phase = String(item.phase || '')
  const id = String(item.stream_id || '')
  if ((phase === 'live' || phase === 'ended') && /^[A-Za-z0-9_.:-]{1,160}$/.test(id)) {
    noticePanel.value = false
    emit('navigate', { url: `/pages/live/watch?stream_id=${encodeURIComponent(id)}` })
    return
  }
  if (phase === 'scheduled' || phase === 'cancelled' || phase === 'expired') {
    noticePanel.value = false
    emit('navigate', { url: '/pages/live/index' })
    return
  }
  noticeReading.value = item
}
function markAllNotices() {
  const ids = noticeItems.value.filter(item => String(item.kind) === 'announcement' && item.unread).map(item => item.id)
  return markNoticeRead(ids)
}
const emit = defineEmits(['navigate'])
const conversationStore = useConversationStore()
const userStore = useUserStore()
const callStore = useCallStore()
const contactStore = useContactStore()
const workspace = ref(null)
const messageViewport = ref(null)
const composerInput = ref(null)
const imageInput = ref(null)
const fileInput = ref(null)
const search = ref('')
const onlyUnread = ref(false)
const showEmoji = ref(false)
const showVoice = ref(false), showMentions = ref(false), showSearch = ref(false), forwardID = ref(''), highlightedMessage = ref('')
const showCamera=ref(false),showStickers=ref(false),videoInput=ref(null),videoPreparing=ref(false),actionID=ref(''),selectedMessages=ref([]),forwardBatch=shallowRef([]),forwardMode=ref('individual')
const selectingInbox=ref(false),selectedConversations=ref([]),inboxBusy=ref(false),inboxMore=ref(true),inboxError=ref('')
const searchTarget=ref('')
const draftStorage=createDesktopDraftStorage()
const mentionDrafts = shallowRef({})
const composing = ref(false)
const notice = ref('')
const calling = ref(false)
const revoking = ref('')
const newMessages = ref(0)
const pendingFiles = shallowRef({})
const failedMedia = ref(new Set())
const failedAvatars = ref(new Set())
const sdkReady = ref(false)
const connectionUsable = ref(true)
const state = shallowRef({ conversation: null, messages: [], drafts: {}, draft: '', status: 'idle' })
const emojiList = ['😀', '😊', '😂', '😍', '🤔', '😎', '🥳', '👍', '👏', '🙏', '❤️', '🎉', '🌹', '💪', '✅', '🤝']
const listeners = []
const ownedURLs = new Set()
const messageURLs = new Map()
// Only retained in this page's memory; never serialize original File objects.
const attachmentSources = new Map()
let nearBottom = true
let isDestroyed = false
let noticeTimer = null
let releaseHistorySnapshot = null
let readRequest = ''
let historyScroll = false
let progressTimer = null
const progressUpdates = new Map()
const activeAccount = () => isLoggedIn() ? String(getIMUserID() || getLoginUserIDSync() || '') : ''
let knownAccount = activeAccount()
let knownAuth=getAuthSessionID()
let viewIsActive = false
let interactionEpoch = 0
let videoInspection=null

const session = createDesktopChatSession({
  getUserID: activeAccount,
  getSessionID:getAuthSessionID,
  getHistoryClearBoundary: getConversationHistoryClearBoundary,
  getHistoryClearedIDs: desktopIM.getConversationHistoryClearedIDs,
  readDraft: (owner,id)=>draftStorage.read(owner,id),
  onDraftChanged: (owner,id,text)=>draftStorage.write(owner,id,text),
  getSDKUserID: getLoginUserIDSync,
  isSessionReady: () => isIMSessionReady() && connectionUsable.value,
  getHistory: (params) => IMSDK.getAdvancedHistoryMessageList(params),
  createText: createTextMessage, createQuote: createQuoteMessage, send: sendMessage,
  prepareRetry: restoreAttachmentForRetry,
  checkSendAccess,
  prepareErrorMessage: (error) => error?.desktopAttachmentMessage || mentionErrorMessage(error, ''),
  onReconciled: releaseConfirmedAttachment,
  onChange: (next) => { state.value = next },
  onPermissionError: async (conversation) => groupAccessMessage(await conversationStore.getCurrentMemberInGroup(conversation.groupID)),
  onSent: (conversation, message) => {
    releaseConfirmedAttachment(message)
    updateSentPreview(conversation, message)
  },
})
state.value = session.snapshot()
sdkReady.value = session.isSDKReady()
session.setActive(Boolean(props.active && !document.hidden))

const visibleMessages = computed(() => state.value.messages.filter(message => !isLegacyMinePacket(message)))
const currentID = computed(() => state.value.conversation?.conversationID || '')
const ordinaryDialog = ref(null)
const canSendOrdinary = computed(() => Boolean(sdkReady.value && !readOnlyReason.value
  && (state.value.conversation?.groupID || state.value.conversation?.userID)))
function openOrdinaryPacket(packetId) { ordinaryDialog.value = { packetId } }
function sendOrdinary() {
  const conversation = state.value.conversation
  ordinaryDialog.value = conversation.groupID ? { groupId: conversation.groupID } : { recipientId: conversation.userID }
}
watch(currentID, () => { ordinaryDialog.value = null })
const composerContext = computed(() => `${state.value.account}:${currentID.value}:${getAuthSessionID()}`)
const selectedMentions = computed(() => activeTextMentions(state.value.draft, mentionDrafts.value[currentID.value] || []))
const forwardSource = computed(() => state.value.messages.find(item => messageID(item) === forwardID.value) || null)
const forwardMessages=computed(()=>forwardBatch.value.map(source=>state.value.messages.find(item=>messageID(item)===messageID(source))).filter(Boolean))
const actionMessage=computed(()=>state.value.messages.find(item=>messageID(item)===actionID.value)||null)
const inbox=createDesktopInbox({sdk:desktopIM,getOwner:activeAccount,getSession:getAuthSessionID,current:()=>!isDestroyed&&props.active&&!document.hidden,
  onPage:rows=>{const existing=new Set(conversationStore.conversationList.map(item=>item.conversationID));conversationStore.addNewConversations(rows.filter(item=>!existing.has(item.conversationID)))},
  onCompleted:(kind,id)=>{if(kind==='read')conversationStore.markConversationReadLocally(id);else{conversationStore.removeConversation(id);conversationChanged({kind:'remove',conversationID:id})}}})
const mentions = createDesktopMentions({sdk:desktopIM, getOwner:activeAccount,
  getContext:()=>`${activeAccount()}:${getAuthSessionID()}:${currentID.value}:${interactionEpoch}`,
  current:()=>!isDestroyed && props.active && !document.hidden, getMembership:getAuthoritativeGroupMembership})
const isGroup = computed(() => Number(state.value.conversation?.conversationType) === 3)
const conversations = computed(() => conversationStore.conversationList || [])
const unreadConversations = computed(() => conversations.value.filter((item) => Number(item.unreadCount) > 0).length)
const filteredConversations = computed(() => {
  const query = search.value.trim().toLocaleLowerCase()
  return conversations.value.filter((item) => (!onlyUnread.value || Number(item.unreadCount) > 0)
    && (!query || `${item.showName || ''} ${item.userID || ''} ${item.groupID || ''} ${state.value.drafts[item.conversationID] || ''}`.toLocaleLowerCase().includes(query)))
})
const currentGroup = computed(() => conversationStore.currentGroup?.groupID === state.value.conversation?.groupID ? conversationStore.currentGroup : null)
const currentMember = computed(() => conversationStore.currentMemberInGroup?.groupID === state.value.conversation?.groupID ? conversationStore.currentMemberInGroup : null)
const groupStatus = computed(() => isGroup.value ? conversationStore.groupAccessState(state.value.conversation.groupID) : 'member')
const groupAnnouncement = computed(() => String(currentGroup.value?.notification || '').trim())
const readOnlyReason = computed(() => {
  if (!state.value.account) return '登录状态已失效，请重新登录'
  if (!sdkReady.value) return '消息服务正在连接，请稍后重试'
  if (![1, 3].includes(Number(state.value.conversation?.conversationType))) return '此会话仅用于接收通知'
  if (!isGroup.value) return ''
  return groupAccessMessage(groupStatus.value) || groupMuteReason()
})
const headerSubtitle = computed(() => isGroup.value ? (currentGroup.value?.memberCount ? `${currentGroup.value.memberCount} 位群成员` : '群聊') : isOfficialCustomerService(state.value.conversation?.userID) ? '官方客服' : '私聊')
const canCall = computed(() => Number(state.value.conversation?.conversationType) === 1 && hasProjectFeature(userStore.selfInfo, 'video_call') && !localCallAccessDenied(state.value.conversation?.userID, {
  friendList: contactStore.friendList,
  blackList: contactStore.blackList,
  official: isOfficialCustomerService(state.value.conversation?.userID),
}))
const pendingFile = computed(() => pendingFiles.value[currentID.value] || null)

function groupMuteReason() {
  if (Number(currentGroup.value?.status) === 3 && Number(currentMember.value?.roleLevel || 0) < 60) return '群聊已开启全员禁言'
  const end = Number(currentMember.value?.muteEndTime || 0)
  if (end > Date.now() / 1000) return '你已被禁言，暂时无法发送消息'
  return ''
}
async function checkSendAccess(conversation) {
  if (Number(conversation.conversationType) !== 3) return ''
  let status = conversationStore.groupAccessState(conversation.groupID)
  if (['unknown', 'checking', 'unavailable'].includes(status)) status = await conversationStore.getCurrentMemberInGroup(conversation.groupID)
  return groupAccessMessage(status) || (conversation.conversationID === currentID.value ? groupMuteReason() : '')
}
function navigate(url) { const conversation={...state.value.conversation};pauseMedia(); closeTransientTools(); emit('navigate', { url,params:{conversation} }) }
function initials(name) { return Array.from(String(name || '?').trim()).slice(0, 1).join('').toUpperCase() }
function avatarURL(url) { const safe = safeMediaURL(url); return failedAvatars.value.has(safe) ? '' : safe }
function hideBrokenImage(event) { failedAvatars.value = new Set([...failedAvatars.value, event.target.currentSrc || event.target.src]) }
function preview(value) {
  const message = normalizeIMObject(value)
  if (!message) return ''
  if (Number(message.contentType)>=1000 || Number(message.contentType)===111) return desktopNotice(message,state.value.account)
  const call=callRecordPresentation(message)
  if(call)return `${call.title} · ${call.result}`
  if (Number(message.contentType) === 101) {
    const content = parseIMContainer(message.textElem?.content)
    return typeof content === 'object' && content ? String(content.text || '') : String(content || '')
  }
  const text = parseMessageByType({ ...message, contentType: Number(message.contentType) })
  return typeof text === 'string' ? text : '消息'
}
function conversationPreview(conversation) { const draft=draftStorage.read(activeAccount(),conversation.conversationID);if(draft)return `[草稿] ${draft}`;return `${Number(conversation.unreadCount)>0&&[1,2,3].includes(Number(conversation.groupAtType))?'[有人@我] ':''}${preview(parseIMContainer(conversation.latestMsg)) || '暂无消息'}` }
function timeLabel(value) { return formatConversationTime(Number(value) || 0) }
function messageTime(value) { return formatMessageTime(Number(value) || 0) }
function isSelf(message) { return String(message.sendID) === state.value.account }
function isNoticeMessage(message) { return Number(message.contentType) >= 1000 || Number(message.contentType) === 111 }
function showMessageTime(index) { return index === 0 || Math.abs(Number(visibleMessages.value[index].sendTime || visibleMessages.value[index].createTime || 0) - Number(visibleMessages.value[index - 1].sendTime || visibleMessages.value[index - 1].createTime || 0)) > 5 * 60000 }
function mediaURL(message) {
  if (failedMedia.value.has(messageID(message))) return ''
  if (message.contentType === 102) return safeMediaURL(message.pictureElem?.sourcePicture?.url || message.pictureElem?.bigPicture?.url)
  if (message.contentType === 103) return safeMediaURL(message.soundElem?.sourceUrl)
  if (message.contentType === 104) return safeMediaURL(message.videoElem?.videoUrl)
  if (message.contentType === 105) return safeMediaURL(message.fileElem?.sourceUrl)
  return ''
}
function imagePreviewURL(message) { return safeMediaURL(message.pictureElem?.snapshotPicture?.url) || mediaURL(message) }
function markMediaFailed(message) { failedMedia.value = new Set([...failedMedia.value, messageID(message)]) }
function fileSize(value) { const bytes = Math.max(0, Number(value) || 0); return bytes >= 1024 * 1024 ? `${(bytes / 1024 / 1024).toFixed(1)} MB` : bytes >= 1024 ? `${Math.ceil(bytes / 1024)} KB` : `${bytes} B` }
function deliveryLabel(message) { return Number(message.status) === 1 ? (message.uploadProgress > 0 && message.uploadProgress < 100 ? `上传中 ${Math.round(message.uploadProgress)}%` : '发送中') : Number(message.status) === 3 ? '发送失败' : (message.groupID && groupReadLabel(message)) || (message.isRead ? '已读' : '已发送') }
function feedback(text) { notice.value = text; clearTimeout(noticeTimer); noticeTimer = setTimeout(() => { notice.value = '' }, 4000) }
async function refreshInbox() { void loadSystemNotice(); if (props.active && session.isSDKReady() && !userStore.isSyncing) await loadMoreConversations(true) }
async function loadMoreConversations(reset=false){if(inboxBusy.value)return;inboxBusy.value=true;inboxError.value='';const owner=activeAccount(),auth=getAuthSessionID();try{const result=await inbox.load(reset);if(result)inboxMore.value=result.hasMore}catch{if(owner===activeAccount()&&auth===getAuthSessionID())inboxError.value='会话加载未完成，请重试'}finally{inboxBusy.value=false}}
function toggleConversation(id){if(inboxBusy.value)return;selectedConversations.value=selectedConversations.value.includes(id)?selectedConversations.value.filter(value=>value!==id):[...selectedConversations.value,id].slice(0,100)}
async function batchConversations(kind){if(inboxBusy.value||!selectedConversations.value.length)return;const owner=activeAccount(),auth=getAuthSessionID();if(kind==='delete'){const result=await uni.showModal({title:'删除所选会话',content:`删除 ${selectedConversations.value.length} 个会话及其聊天记录？此操作无法撤销。`,confirmText:'删除',cancelText:'取消'});if(!result.confirm||owner!==activeAccount()||auth!==getAuthSessionID()||!props.active||document.hidden)return}inboxBusy.value=true;try{const result=await inbox.batch(selectedConversations.value,kind);if(owner===activeAccount()&&auth===getAuthSessionID()){selectedConversations.value=result.failed;feedback(result.failed.length?`已处理 ${result.completed.length} 项，未完成项已保留，请核对后重试`:kind==='delete'?'所选会话已删除':'已标记为已读')}}catch{feedback('批量操作未完成，请核对结果后重试')}finally{inboxBusy.value=false}}
async function refreshGroup() { const id = state.value.conversation?.groupID; if (props.active && session.isSDKReady() && id) await Promise.allSettled([conversationStore.getCurrentGroup(id), conversationStore.getCurrentMemberInGroup(id)]) }
async function selectConversation(conversation) {
  if (currentID.value === conversation.conversationID) return
  pauseMedia(); closeTransientTools(); showEmoji.value = false; notice.value = ''; newMessages.value = 0; nearBottom = true
  conversationStore.setCurrentConversation(conversation)
  const loading = session.select(conversation)
  syncVisibility()
  void refreshGroup()
  await loading
  if (currentID.value === conversation.conversationID) { await scrollToLatest(); void markRead() }
}
async function loadEarlier() {
  const element = messageViewport.value
  const previousHeight = element?.scrollHeight || 0
  const previousTop = element?.scrollTop || 0
  const selected = currentID.value
  historyScroll = true
  try { await session.load(true); await nextTick(); if (element && selected === currentID.value) element.scrollTop = previousTop + element.scrollHeight - previousHeight }
  finally { historyScroll = false }
}
async function reloadHistory() { await session.load(false); if (nearBottom) await scrollToLatest() }
async function scrollToLatest() { await nextTick(); if (!props.active || document.hidden || isDestroyed) return; if (messageViewport.value) messageViewport.value.scrollTop = messageViewport.value.scrollHeight; nearBottom = true; newMessages.value = 0 }
function trackScroll() { const element = messageViewport.value; if (element) nearBottom = element.scrollHeight - element.scrollTop - element.clientHeight < 80; if (nearBottom) newMessages.value = 0 }
function onMediaLayout() { if (nearBottom && !historyScroll && props.active) void scrollToLatest() }
async function markRead() {
  const id = currentID.value; const account = state.value.account
  const view = interactionEpoch
  if (!id || !props.active || document.hidden || !session.isSDKReady(account) || readRequest === id || !state.value.messages.length) return
  readRequest = id
  try {
    const response = await markConversationMessageAsRead(id)
    if (Number(response?.errCode || 0)) return
    if (!isDestroyed && activeAccount() === account && session.isSDKReady(account) && props.active && !document.hidden && interactionEpoch === view && currentID.value === id) conversationStore.markConversationReadLocally(id)
  } catch { /* A read receipt failure must never turn a delivered message into a send failure. */ }
  finally { if (readRequest === id) readRequest = '' }
}
function syncAccountState() {
  session.syncAccount()
  const next = activeAccount()
  if (knownAccount === next && knownAuth===getAuthSessionID()) return
  knownAuth=getAuthSessionID()
  knownAccount = next; pendingFiles.value = {}; mentionDrafts.value = {}; selectedConversations.value=[];selectingInbox.value=false;inboxMore.value=true;closeTransientTools(); failedMedia.value = new Set(); failedAvatars.value = new Set(); pauseMedia()
  ownedURLs.forEach((url) => URL.revokeObjectURL(url)); ownedURLs.clear(); messageURLs.clear(); attachmentSources.clear(); progressUpdates.clear()
}
function syncVisibility() {
  if(document.hidden||!props.active)draftStorage.flush()
  syncAccountState()
  const visible = Boolean(props.active && !document.hidden)
  const wasReady = sdkReady.value
  if (visible !== viewIsActive) { interactionEpoch += 1; viewIsActive = visible }
  session.setActive(visible)
  sdkReady.value = session.isSDKReady()
  conversationStore.setChatViewActive(Boolean(visible && sdkReady.value && currentID.value))
  if (!visible) { pauseMedia(); closeTransientTools() }
  else {
    if (sdkReady.value && currentID.value && (!wasReady || state.value.status === 'idle')) { void session.load(false); void refreshGroup() }
    if (nearBottom) void scrollToLatest()
    void markRead()
  }
}
function pauseMedia() { workspace.value?.querySelectorAll('audio,video').forEach((element) => element.pause()) }
function pauseOtherMedia(event) { workspace.value?.querySelectorAll('audio,video').forEach((element) => { if (element !== event.target) element.pause() }) }
function closeTransientTools() { videoInspection?.abort();videoInspection=null;showCamera.value=false;showStickers.value=false;actionID.value='';selectedMessages.value=[];forwardBatch.value=[];showVoice.value = false; showMentions.value = false; showSearch.value = false;searchTarget.value='';forwardID.value = ''; highlightedMessage.value = '' }
function toggleVoice() { pauseMedia(); showCamera.value=false;showEmoji.value = false; showMentions.value = false; showVoice.value = !showVoice.value }
function toggleMessage(message){const id=messageID(message);if(selectedMessages.value.includes(id))selectedMessages.value=selectedMessages.value.filter(value=>value!==id);else if(selectedMessages.value.length<100)selectedMessages.value=[...selectedMessages.value,id];else feedback('一次最多选择 100 条消息')}
function openBatchForward(mode){const messages=state.value.messages.filter(item=>selectedMessages.value.includes(messageID(item)));if(!messages.length||messages.some(item=>forwardMessageReason(item,activeAccount())))return feedback('部分所选消息已不可转发，请重新选择');forwardMode.value=mode;forwardBatch.value=messages;forwardID.value=messageID(messages[0]);showVoice.value=false;showCamera.value=false}
function messageActionCompleted(result){if(result.deleted){session.removeMessage(currentID.value,result.deleted);releaseMessageURLs(result.deleted)}if(result.revoked)session.patchMessages(item=>messageID(item)===result.revoked,result.changes)}
async function sendSticker(sticker){if(!props.active||document.hidden||readOnlyReason.value||state.value.sending)return;showStickers.value=false;const payload=createStickerPayload(sticker);await session.sendPrepared(()=>desktopIM.createCustomMessage(JSON.stringify(payload),payload.protocol,`[表情] ${payload.name}`))}
async function selectVideo(event){const file=event.target.files?.[0];event.target.value='';if(file)await stageVideo(file)}
async function stageCapture(value){if(value.kind==='video')await stageVideo(value.file);else stageFile(value.file,'image')}
async function stageVideo(file){
  if(videoPreparing.value||state.value.sending||readOnlyReason.value||!props.active||document.hidden)return
  const context=composerContext.value,view=interactionEpoch,controller=new AbortController();videoInspection=controller;videoPreparing.value=true
  try{const metadata=await inspectDesktopVideo(file,{signal:controller.signal});if(context!==composerContext.value||view!==interactionEpoch||!props.active||document.hidden||readOnlyReason.value)return;pendingFiles.value={...pendingFiles.value,[currentID.value]:{file,kind:'video',metadata}}}
  catch{if(!controller.signal.aborted&&context===composerContext.value&&props.active&&!document.hidden)feedback('视频读取失败，请选择 90 MB 以内可播放的 MP4 视频')}
  finally{if(videoInspection===controller)videoInspection=null;videoPreparing.value=false}
}
function stageVoice(result) {
  if (!props.active || document.hidden || readOnlyReason.value || state.value.sending) return
  if (!result?.file || result.file.type !== 'audio/wav' || result.file.size <= 44 || result.file.size > 2 * 1024 * 1024 || !Number.isInteger(result.duration) || result.duration < 1 || result.duration > 60) return feedback('语音内容无效，请重新录制')
  pendingFiles.value = { ...pendingFiles.value, [currentID.value]: {file:result.file,kind:'sound',duration:result.duration} }
  showVoice.value = false
}
function pickMention(member) {
  if (!props.active || document.hidden || readOnlyReason.value || !isGroup.value) return
  try {
    const previous = selectedMentions.value, next = mergeMentionSelection(previous, member)
    let text = state.value.draft
    for (const item of previous) if (!next.some(value => value.userID === item.userID)) text = stripMention(text, item)
    if (!activeTextMentions(text, [member]).length) text += `${text && !/\s$/.test(text) ? ' ' : ''}@${member.nickname} `
    if (text.length > 10000) return feedback('消息太长，请缩短后再添加提醒')
    mentionDrafts.value = {...mentionDrafts.value,[currentID.value]:next}; session.setDraft(text); showMentions.value = false; composerInput.value?.focus()
  } catch (error) { feedback(mentionErrorMessage(error, '暂时无法添加提醒')) }
}
function setComposerDraft(text) {
  session.setDraft(text)
  // Deleting a selected @ token also forgets its notification identity; typing
  // the same plain text later must not silently notify an old selected member.
  if (mentionDrafts.value[currentID.value]) mentionDrafts.value = {...mentionDrafts.value, [currentID.value]: activeTextMentions(state.value.draft, mentionDrafts.value[currentID.value])}
}
function stripMention(text, member) { const name = member.nickname.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'); return text.replace(new RegExp(`(^|[\\s(（［\\[【,，。！？!?;；:：])@${name}(?=$|[\\s)）］\\]】,，。！？!?;；:：])`, 'gu'), '$1') }
function removeMention(id) { const member = selectedMentions.value.find(value=>value.userID===id); if(member)session.setDraft(stripMention(state.value.draft, member)); mentionDrafts.value={...mentionDrafts.value,[currentID.value]:(mentionDrafts.value[currentID.value]||[]).filter(value=>value.userID!==id)} }
function openForward(message) { if(!props.active || document.hidden || !session.isSDKReady() || forwardMessageReason(message,activeAccount()))return; pauseMedia();showCamera.value=false;showVoice.value=false;showMentions.value=false;forwardBatch.value=[];forwardMode.value='individual';forwardID.value=messageID(message) }
function forwarded(result) {
  // The dialog already checks auth-generation ownership. Never navigate or
  // overwrite a newer conversation preview when a confirmed forward arrives.
  for (const item of result.confirmed || []) {
    if (String(item.message?.sendID || '') !== activeAccount() || Number(item.message?.status) !== 2 || !item.conversation?.conversationID) continue
    session.receive([item.message])
    updateSentPreview(item.conversation, session.getMessage(item.conversation.conversationID, messageID(item.message)) || item.message)
  }
}
function updateSentPreview(conversation, message) {
  const previous = conversationStore.conversationList.find(value => value.conversationID === conversation.conversationID)
  const sentAt = Number(message.sendTime || message.createTime || 0)
  if (Number(previous?.latestMsgSendTime || 0) > sentAt) return
  const priorMessage = normalizeIMObject(parseIMContainer(previous?.latestMsg))
  const previewMessage = { ...message }
  if (messageID(priorMessage) === messageID(message)) {
    if (Number(priorMessage?.contentType) === 111) previewMessage.contentType = 111
    if (priorMessage?.isRead) previewMessage.isRead = true
  }
  conversationStore.updateConversations([{ ...previous, ...conversation, latestMsg: JSON.stringify(previewMessage), latestMsgSendTime: sentAt }])
}
function closeSearch() { showSearch.value=false;searchTarget.value='';highlightedMessage.value='';workspace.value?.querySelector('[aria-label="查找聊天记录"]')?.focus() }
function locateMessage(id) { highlightedMessage.value=id;const element=[...(messageViewport.value?.querySelectorAll('[data-message-id]')||[])].find(item=>item.dataset.messageId===id);if(element){element.scrollIntoView({block:'center',behavior:'instant'});nearBottom=false} }
function quoteMessage(message) { session.setQuote(message); composerInput.value?.focus() }
function insertEmoji(emoji) { setComposerDraft(state.value.draft + emoji); composerInput.value?.focus() }
function onComposerKey(event) { if (shouldSendOnEnter(event, composing.value)) { event.preventDefault(); void submitMessage() } }
function selectFile(event, kind) { const file = event.target.files?.[0]; event.target.value = ''; if (file) stageFile(file, kind) }
function stageFile(file, kind) {
  if (!props.active || document.hidden || readOnlyReason.value || state.value.sending) return
  if (kind === 'image' && !file.type.startsWith('image/')) return feedback('请选择图片文件')
  if (kind === 'image' && file.size > 20 * 1024 * 1024) return feedback('单张图片不能超过 20 MB')
  if (file.size > 90 * 1024 * 1024) return feedback('单个文件不能超过 90 MB')
  if (file.size <= 0) return feedback('文件内容为空，请重新选择')
  pendingFiles.value = { ...pendingFiles.value, [currentID.value]: { file, kind } }
  showEmoji.value = false; showVoice.value = false
}
function onPaste(event) { const file = [...(event.clipboardData?.items || [])].find((item) => item.kind === 'file' && item.type.startsWith('image/'))?.getAsFile(); if (file) { event.preventDefault(); stageFile(file, 'image') } }
function removePendingFile() { const next = { ...pendingFiles.value }; delete next[currentID.value]; pendingFiles.value = next }
function releaseOwnedURL(url) { if (ownedURLs.delete(url)) URL.revokeObjectURL(url) }
function releaseMessageURLs(id) { for (const url of messageURLs.get(id) || []) releaseOwnedURL(url); messageURLs.delete(id); attachmentSources.delete(id) }
function attachmentUnavailable() { return Object.assign(new Error('原始附件已失效，请重新选择文件'), { desktopAttachmentMessage: '原始附件已失效，请重新选择文件' }) }
async function restoreAttachmentForRetry(message) {
  const type = Number(message.contentType)
  if (![102,103,104,105].includes(type)) return message
  const saved = attachmentSources.get(messageID(message))
  if (!saved || saved.owner !== activeAccount() || saved.auth !== getAuthSessionID() || saved.conversationID !== currentID.value || !saved.attachment.file?.size) throw attachmentUnavailable()
  const file = saved.attachment.file
  let response
  // The SDK consumes its private File cache after each upload (even failure).
  // Refill exactly the old UUIDs; discard the factory's temporary message ID.
  if (type === 105) {
    if (!message.fileElem?.uuid) throw attachmentUnavailable()
    response = await IMSDK.createFileMessageByFile({ ...message.fileElem, filePath:saved.url, sourceUrl:'', file })
  } else if (type === 103) {
    if (!message.soundElem?.uuid) throw attachmentUnavailable()
    response = await IMSDK.createSoundMessageByFile({ ...message.soundElem, soundPath:saved.url, sourceUrl:'', file })
  } else if (type === 104) {
    if (!message.videoElem?.videoUUID || !message.videoElem?.snapshotUUID || !saved.attachment.metadata?.snapshotFile?.size) throw attachmentUnavailable()
    response = await IMSDK.createVideoMessageByFile({ ...message.videoElem, videoPath:saved.url, snapshotPath:saved.snapshotURL, videoUrl:'',snapshotUrl:'', videoFile:file,snapshotFile:saved.attachment.metadata.snapshotFile })
  } else {
    const picture=message.pictureElem
    if (!picture?.sourcePicture?.uuid) throw attachmentUnavailable()
    response = await IMSDK.createImageMessageByFile({ ...picture, sourcePath:saved.url,sourcePicture:{...picture.sourcePicture,url:saved.url},bigPicture:{...picture.bigPicture,url:saved.url},snapshotPicture:{...picture.snapshotPicture,url:saved.url},file })
  }
  const envelope=parseIMContainer(response)
  if (Number(envelope?.errCode || 0)) throw envelope
  if (!messageID(normalizeIMObject(unwrapIMData(response)))) throw attachmentUnavailable()
  return message
}
function releaseConfirmedAttachment(message) {
  const id = messageID(message)
  if (Number(message.status) === 2 || Number(message.contentType) === 111) attachmentSources.delete(id)
  if (!messageURLs.has(id)) return
  if (Number(message.contentType) === 111) { releaseMessageURLs(id); return }
  if (Number(message.status) !== 2) return
  const remote = (value) => /^https?:\/\//i.test(safeMediaURL(value))
  if (Number(message.contentType) === 105 && remote(message.fileElem?.sourceUrl)) releaseMessageURLs(id)
  if (Number(message.contentType) === 103 && remote(message.soundElem?.sourceUrl)) releaseMessageURLs(id)
  if (Number(message.contentType) === 104 && remote(message.videoElem?.videoUrl) && remote(message.videoElem?.snapshotUrl)) releaseMessageURLs(id)
  if (Number(message.contentType) === 102) {
    const source = message.pictureElem?.sourcePicture?.url || message.pictureElem?.bigPicture?.url
    const preview = message.pictureElem?.snapshotPicture?.url || source
    if (remote(source) && remote(preview)) releaseMessageURLs(id)
  }
}
async function submitMessage() {
  if (!props.active || document.hidden || readOnlyReason.value || state.value.sending || showVoice.value || showCamera.value || videoPreparing.value) return
  const selected = currentID.value
  const account = activeAccount()
  const auth = getAuthSessionID()
  const view = interactionEpoch
  const attachment = pendingFile.value
  let success = false
  showEmoji.value = false
  if (attachment) {
    let preparedID = ''
    success = await session.sendPrepared(async () => {
      const url = URL.createObjectURL(attachment.file); ownedURLs.add(url)
      let snapshotURL=''
      try {
        const message = attachment.kind === 'image' ? await createImageMessage(url, { file: attachment.file, name: attachment.file.name, type: attachment.file.type })
          : attachment.kind === 'sound' ? await IMSDK.createSoundMessageByFile({uuid:globalThis.crypto.randomUUID(),soundPath:url,sourceUrl:'',dataSize:attachment.file.size,duration:attachment.duration,soundType:'audio/wav',file:attachment.file})
          : attachment.kind === 'video' ? await (async()=>{const meta=attachment.metadata;snapshotURL=URL.createObjectURL(meta.snapshotFile);ownedURLs.add(snapshotURL);return IMSDK.createVideoMessageByFile({videoPath:url,duration:meta.duration,videoType:attachment.file.name.split('.').pop()?.toLowerCase()||'mp4',snapshotPath:snapshotURL,videoUUID:globalThis.crypto.randomUUID(),videoUrl:'',videoSize:attachment.file.size,snapshotUUID:globalThis.crypto.randomUUID(),snapshotSize:meta.snapshotFile.size,snapshotUrl:'',snapshotWidth:meta.width,snapshotHeight:meta.height,snapShotType:'jpg',videoFile:attachment.file,snapshotFile:meta.snapshotFile})})()
          : await createFileMessage(attachment.file, url)
        preparedID = messageID(normalizeIMObject(unwrapIMData(message)))
        if (preparedID && account === activeAccount() && auth === getAuthSessionID() && ownedURLs.has(url)) {
          messageURLs.set(preparedID, new Set([url,...(snapshotURL?[snapshotURL]:[])]))
          attachmentSources.set(preparedID,{attachment,url,snapshotURL,owner:account,auth,conversationID:selected})
        }
        else {releaseOwnedURL(url);if(snapshotURL)releaseOwnedURL(snapshotURL)}
        return message
      } catch (error) { releaseOwnedURL(url);if(snapshotURL)releaseOwnedURL(snapshotURL);throw error }
    })
    // After SDK submission a retry must reuse the original bubble and ID.
    // Keep the selected file only when preparation/access checks failed early.
    const hasBubble = preparedID && session.containsMessage(selected, preparedID)
    if (success || hasBubble) { const next = { ...pendingFiles.value }; if (next[selected] === attachment) delete next[selected]; pendingFiles.value = next }
    else if (preparedID) releaseMessageURLs(preparedID)
  } else if (isGroup.value && selectedMentions.value.length) {
    const text = state.value.draft, quote = state.value.quote, recipients = selectedMentions.value, original = mentionDrafts.value[selected], groupID = state.value.conversation.groupID
    let preparedID = ''
    success = await session.sendPrepared(async()=>{const message=await mentions.createMessage({groupID,text,mentions:recipients,quote});preparedID=messageID(message);return message}, {text})
    if ((success || session.containsMessage(selected,preparedID)) && mentionDrafts.value[selected] === original) { const next={...mentionDrafts.value};delete next[selected];mentionDrafts.value=next }
  } else success = await session.sendText()
  if (selected === currentID.value && account === activeAccount() && props.active && !document.hidden && view === interactionEpoch) { await scrollToLatest(); if (success) composerInput.value?.focus() }
}
async function retryMessage(message) {
  const view = interactionEpoch; const selected = currentID.value; const account = activeAccount()
  if (!props.active || document.hidden || !session.isSDKReady(account)) return
  if ([102,103,104,105].includes(Number(message.contentType)) && !attachmentSources.has(messageID(message))) return feedback('原始附件已失效，请重新选择文件')
  if (view !== interactionEpoch || selected !== currentID.value || account !== activeAccount() || !props.active || document.hidden) return
  await session.retryMessage(messageID(message))
}
async function copyMessage(message) { try { await navigator.clipboard.writeText(preview(message)); feedback('已复制消息') } catch { feedback('复制失败，请选中文字后按 Ctrl+C 复制') } }
function canRevoke(message) { return isSelf(message) && Number(message.status) === 2 && Number(message.sendTime) > Date.now() - 120000 }
async function revokeMessage(message) {
  const conversationID = currentID.value; const account = state.value.account; const id = messageID(message)
  const auth = getAuthSessionID()
  const view = interactionEpoch
  if (revoking.value || !props.active || document.hidden || !session.isSDKReady(account)) return
  const result = await uni.showModal({ title: '撤回消息', content: '确定撤回这条消息吗？', confirmText: '撤回', cancelText: '取消' })
  if (!result.confirm || account !== activeAccount() || auth !== getAuthSessionID() || currentID.value !== conversationID || !props.active || document.hidden || view !== interactionEpoch || !session.isSDKReady(account)) return
  revoking.value = id
  try { const response = await sdkRevokeMessage({ conversationID, clientMsgID: message.clientMsgID }); if (Number(response?.errCode || 0)) throw response; if (account === activeAccount() && auth === getAuthSessionID()) session.patchMessages((item) => messageID(item) === id, { contentType: 111 }) } catch (error) { if (account === activeAccount() && auth === getAuthSessionID() && props.active && !document.hidden) feedback(describeIMError(error, '消息暂时无法撤回，请稍后重试').userMessage) } finally { if(revoking.value===id)revoking.value = '' }
}
function openSettings() { navigate(isGroup.value ? '/pages/conversation/groupSettings/index' : '/pages/conversation/singleSettings/index') }
function openUser(userID) { if (userID) navigate(`/pages/common/userCard/index?user_id=${encodeURIComponent(userID)}${isGroup.value ? `&source=group&group_id=${encodeURIComponent(state.value.conversation.groupID)}` : ''}`) }
function openMeeting(message) { const data = getCustomMessageData(message); navigate(`/pages/meeting/entry?meeting_code=${encodeURIComponent(data.meeting_code)}`) }
function showAnnouncement() { uni.showModal({ title: '群公告', content: groupAnnouncement.value, showCancel: false, confirmText: '知道了' }) }
async function startCall(type) {
  if (calling.value || !canCall.value || !props.active || document.hidden || !session.isSDKReady()) return
  showVoice.value = false; showMentions.value = false; pauseMedia()
  calling.value = true
  const conversation = { ...state.value.conversation }
  try { await callStore.startOutgoing({ userID: conversation.userID, nickname: conversation.showName, faceURL: conversation.faceURL || '', returnConversation: conversation }, type) } catch (error) { feedback(accessErrorMessage(error) || error?.message || describeIMError(error, '暂时无法发起通话，请稍后重试').userMessage) } finally { calling.value = false }
}
function listen(name, callback) { if (!name) return; IMSDK.on(name, callback); listeners.push([name, callback]) }
function clearOwnedDrafts(event){if(event?.owner!==activeAccount())return;draftStorage.clear(event.owner);session.clearDrafts();mentionDrafts.value={};pendingFiles.value={};closeTransientTools()}

watch(() => [state.value.messages.length, messageID(state.value.messages.at(-1))], ([length, last], [previous = 0, previousLast = ''] = []) => {
  if (historyScroll || (!last || last === previousLast) || length < previous) return
  if (nearBottom && props.active && !document.hidden) void scrollToLatest()
  else newMessages.value += Math.max(1, length - previous)
})
watch(() => conversationStore.currentConversation?.conversationID, (id) => { if (props.active && id && id !== currentID.value) void selectConversation(conversationStore.currentConversation) })
watch(() => conversations.value.find(item => item.conversationID === currentID.value)?.latestMsg, () => {
  const conversation = conversations.value.find(item => item.conversationID === currentID.value)
  if (conversation && session.reconcileConversation(conversation)) void markRead()
})
watch(() => userStore.selfInfo.userID, syncVisibility, { flush: 'sync' })
watch([() => props.active, () => userStore.isSyncing], ([active, syncing]) => { syncVisibility(); if (active && !syncing && !conversations.value.length) void refreshInbox(); if (active && conversationStore.currentConversation && currentID.value !== conversationStore.currentConversation.conversationID) void selectConversation(conversationStore.currentConversation) }, { flush: 'sync' })
watch(readOnlyReason, (reason) => { if (reason) { showEmoji.value = false; showVoice.value = false; showMentions.value = false } })

onMounted(() => {
  void loadSystemNotice()
  uni.$on?.('linkx:system-notice', loadSystemNotice)
  releaseHistorySnapshot = registerHistoryClearSnapshot(context => context.owner === activeAccount() && context.session === getAuthSessionID() && session.isSDKReady() ? session.confirmedMessageIDs(context.conversationID) : [])
  uni.$on?.('linkx:desktop-clear-drafts',clearOwnedDrafts)
  for (const event of [IMEvents.OnConnectSuccess, IMEvents.OnSyncServerFinish]) listen(event, () => { connectionUsable.value = true; syncVisibility() })
  for (const event of [IMEvents.OnConnectFailed, IMEvents.OnUserTokenExpired, IMEvents.OnUserTokenInvalid, IMEvents.OnKickedOffline]) listen(event, () => { connectionUsable.value = false; syncVisibility() })
  listen(IMEvents.OnRecvNewMessages, (result) => { session.receive(extractIMArray(result, ['messageList', 'messages']) || []); void markRead() })
  listen(IMEvents.OnNewRecvMessageRevoked, (result) => { const data = unwrapIMData(result) || {}; session.patchMessages((message) => message.clientMsgID === data.clientMsgID, { contentType: 111 }) })
  listen(IMEvents.OnRecvC2CReadReceipt, (result) => { const data = unwrapIMData(result) || []; const ids = new Set((Array.isArray(data) ? data : [data]).flatMap((item) => item.msgIDList || [])); session.patchMessages((message) => ids.has(message.clientMsgID) || ids.has(message.serverMsgID), { isRead: true }) })
  listen(IMEvents.OnRecvGroupReadReceipt, (result) => { const data = unwrapIMData(result) || {}; const rows = Array.isArray(data.groupMessageReadInfo) ? data.groupMessageReadInfo : []; for (const row of rows) session.patchMessages((message) => message.sendID === activeAccount() && !!groupReadReceiptUpdate(message, row), (message) => groupReadReceiptUpdate(message, row)) })
  listen(IMEvents.OnProgress, (result) => {
    const data = unwrapIMData(result) || {}; const progress = Number(data.progress); const id = data.clientMsgID || data.clientMsgId
    if (!id || !Number.isFinite(progress)) return
    progressUpdates.set(id, Math.max(0, Math.min(100, progress)))
    if (!progressTimer) progressTimer = setTimeout(() => { progressTimer = null; session.patchMessages((message) => progressUpdates.has(message.clientMsgID), (message) => ({ uploadProgress: progressUpdates.get(message.clientMsgID) })); progressUpdates.clear() }, 100)
  })
  document.addEventListener('visibilitychange', syncVisibility)
  if (conversationStore.currentConversation) void selectConversation(conversationStore.currentConversation)
  if (!userStore.isSyncing) void refreshInbox()
  syncVisibility()
})
onBeforeUnmount(() => {
  releaseHistorySnapshot?.()
  uni.$off?.('linkx:desktop-clear-drafts',clearOwnedDrafts)
  inbox.dispose()
  draftStorage.flush();videoInspection?.abort()
  isDestroyed = true; pauseMedia(); clearTimeout(noticeTimer); clearTimeout(progressTimer); progressUpdates.clear(); session.destroy(); mentions.dispose()
  listeners.forEach(([name, callback]) => IMSDK.off(name, callback))
  document.removeEventListener('visibilitychange', syncVisibility)
  conversationStore.setChatViewActive(false)
  ownedURLs.forEach((url) => URL.revokeObjectURL(url)); ownedURLs.clear(); messageURLs.clear(); attachmentSources.clear()
  pendingFiles.value = {}
})

async function openConversation(conversation,options={}){await selectConversation(conversation);if(options.messageID&&currentID.value===conversation.conversationID&&props.active&&!document.hidden){searchTarget.value=String(options.messageID);showSearch.value=true;locateMessage(String(options.messageID))}}
function conversationChanged(event){
  const id=event.conversationID
  if(event.kind==='remove'||event.kind==='clear'){
    const wasCurrent=currentID.value===id
    const removed=event.kind==='remove'?session.forgetConversation(id):session.clearConversation(id,event.minSeq,event.clearedMessageIDs)
    removed.forEach(releaseMessageURLs)
    if(wasCurrent){interactionEpoch++;pauseMedia();closeTransientTools()}
    if(event.kind==='remove'){const files={...pendingFiles.value},mentions={...mentionDrafts.value};delete files[id];delete mentions[id];pendingFiles.value=files;mentionDrafts.value=mentions;draftStorage.remove(activeAccount(),id)}
  }else if(event.kind==='left'||event.kind==='dismissed'||event.kind==='group')void refreshGroup()
  else if(event.kind==='conversation'&&id===currentID.value)void session.select({...state.value.conversation,...event.patch})
}
defineExpose({ openConversation, conversationChanged })
</script>

<style scoped>
.desktop-messages{display:grid;grid-template-columns:310px minmax(0,1fr);height:100%;min-height:0;background:#fff;color:var(--pc-ink,#14213a);font-family:var(--linkx-font-sans)}
.desktop-messages *{box-sizing:border-box}.desktop-messages button,.desktop-messages input,.desktop-messages textarea{font:inherit}.desktop-messages button{cursor:pointer;border:0;background:none;color:inherit;line-height:1.4}.desktop-messages button::after{border:none}.desktop-messages button:disabled{opacity:.45;cursor:not-allowed}.desktop-messages button:focus-visible,.desktop-messages a:focus-visible{outline:2px solid var(--pc-blue,#0090FC);outline-offset:3px}.desktop-messages svg{width:20px;height:20px;fill:none;stroke:currentColor;stroke-width:1.7;stroke-linecap:round;stroke-linejoin:round;flex-shrink:0}
.inbox{min-width:0;min-height:0;display:flex;flex-direction:column;border-right:1px solid var(--pc-line,#e5eaf1);background:#fff}.inbox-heading{padding:27px 20px 16px;display:flex;align-items:center;justify-content:space-between}.inbox-heading h1{font-size:22px;letter-spacing:-.5px;margin:0;font-weight:600}.inbox-heading h1 span{font:500 12px var(--linkx-font-sans);color:var(--pc-muted,#65758b);margin-left:8px}.icon-button{display:inline-flex;align-items:center;justify-content:center;width:36px;height:36px;border-radius:9px;flex-shrink:0}.icon-button:hover{background:#f0f4fb}.inbox-search{height:39px;background:#f4f6fa;border:1px solid transparent;border-radius:9px;display:flex;gap:8px;align-items:center;margin:0 20px;color:var(--pc-muted,#65758b);padding:0 11px}.inbox-search:focus-within{border-color:#a8c3ff;background:#fff}.inbox-search svg{width:17px;height:17px}.inbox-search input{min-width:0;width:100%;border:0;background:none;outline:0;font-size:13px;color:var(--pc-ink,#14213a)}.inbox-search button{padding:0 2px;font-size:20px}.inbox-filters{display:flex;gap:8px;padding:15px 20px 12px}.inbox-filters button{font-size:12px;padding:5px 11px;border-radius:7px;color:var(--pc-muted,#65758b)}.inbox-filters button.selected{color:var(--pc-blue,#0090FC);background:#edf3ff;font-weight:600}.inbox-filters span{font-size:10px;margin-left:3px}.system-notice{display:flex;align-items:center;gap:10px;width:calc(100% - 20px);margin:0 10px 8px;padding:12px;text-align:left;border-radius:10px;background:#f7f9fc}.system-notice-mark{display:inline-flex;align-items:center;justify-content:center;width:36px;height:36px;flex:none;border-radius:11px;background:#dbeafe;color:#1d4ed8;font-size:12px;font-weight:600}.system-notice-copy{min-width:0;flex:1;display:flex;flex-direction:column;gap:3px}.system-notice-copy strong{font-size:14px}.system-notice-copy span{overflow:hidden;text-overflow:ellipsis;white-space:nowrap;color:#65758b;font-size:12px}.conversation-scroll{flex:1;min-height:0;overflow-y:auto;padding:0 10px 12px;scrollbar-width:thin;scrollbar-color:#dbe1eb transparent}.conversation-item{width:100%;text-align:left;padding:14px 10px;display:flex;gap:11px;border-radius:10px;margin:2px 0}.conversation-item:hover{background:#f6f8fc}.conversation-item.current{background:#edf3ff}.avatar{position:relative;display:inline-flex;align-items:center;justify-content:center;flex-shrink:0;width:43px;height:43px;overflow:hidden;border-radius:13px;background:#e9effb;color:#526d9a;font-weight:600;font-size:18px}.avatar img{width:100%;height:100%;object-fit:cover}.group-avatar{background:#e8f4f0;color:#438274}.conversation-copy{flex:1;min-width:0;display:block;padding-top:1px}.conversation-topline,.conversation-bottomline{display:flex;justify-content:space-between;align-items:center;gap:7px}.conversation-topline strong{overflow:hidden;text-overflow:ellipsis;white-space:nowrap;font-size:14px;font-weight:600}.conversation-topline time{font-size:10px;white-space:nowrap;color:#8390a5}.conversation-bottomline{margin-top:7px;min-height:18px}.conversation-preview{overflow:hidden;text-overflow:ellipsis;white-space:nowrap;font-size:12px;color:var(--pc-muted,#65758b)}.draft-label{color:#d77a3f;font-weight:400}.unread-badge{background:var(--pc-blue,#0090FC);color:white;font-size:10px;font-weight:600;min-width:18px;height:18px;line-height:18px;text-align:center;border-radius:10px;padding:0 5px;flex-shrink:0}.pinned-label{color:#8a97aa;font-size:10px;white-space:nowrap}.inbox-footer{border-top:1px solid var(--pc-line,#e5eaf1);min-height:48px;padding:10px 18px;display:flex;align-items:center;justify-content:space-between;gap:8px;font-size:10px;color:#8b97a7}.text-button{font-size:12px!important;color:var(--pc-blue,#0090FC)!important;padding:4px 2px;white-space:nowrap}.text-button:hover{text-decoration:underline}.list-state{color:var(--pc-muted,#65758b);font-size:13px;text-align:center;padding:38px 18px;line-height:1.8}
.thread{display:flex;flex-direction:column;position:relative;min-width:0;min-height:0;background:#f8fafc}.thread-heading{display:flex;align-items:center;justify-content:space-between;gap:16px;min-height:83px;padding:18px 28px;background:#fff;border-bottom:1px solid var(--pc-line,#e5eaf1)}.thread-title{min-width:0}.thread-title h2{font-size:17px;margin:0;font-weight:600;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}.thread-title p{font-size:11px;margin:5px 0 0;color:var(--pc-muted,#65758b)}.thread-actions{display:flex;gap:6px}.thread-actions .icon-button{color:#566984}.announcement{display:flex;align-items:center;gap:12px;padding:9px 28px;border-bottom:1px solid #e9eef5;background:#f3f7ff;font-size:12px}.announcement>span{white-space:nowrap;color:var(--pc-blue,#0090FC)}.announcement p{margin:0;flex:1;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;color:#566984}.feedback{padding:10px 28px;display:flex;justify-content:space-between;align-items:center;gap:8px;background:#edf4ff;color:#315b94;font-size:13px}.feedback button{font-size:20px}.message-viewport{flex:1;min-height:0;overflow-y:auto;padding:8px 28px 24px;scrollbar-width:thin;scrollbar-color:#dbe1eb transparent;overflow-anchor:none}.history-control{text-align:center;padding:10px 0;color:#9aa5b5;font-size:11px;min-height:36px}.message-time{text-align:center;font-size:11px;color:#8d9aad;margin:22px 0}.thread-state{text-align:center;color:var(--pc-muted,#65758b);font-size:13px;line-height:1.8;padding:54px 20px}.thread-state h3{font-size:16px;font-weight:500;color:#465b78}.message-row{display:flex;align-items:flex-start;gap:10px;margin-bottom:20px}.message-avatar{width:34px;height:34px;border-radius:11px;font-size:13px;padding:0!important}.message-column{max-width:min(76%,660px);min-width:0}.sender-name{display:block;font-size:11px;color:var(--pc-muted,#65758b);margin:0 2px 6px}.message-bubble{background:#fff;border:1px solid #e6ebf2;border-radius:3px 13px 13px;padding:10px 14px;font-size:14px;line-height:1.65;overflow-wrap:anywhere}.message-text{white-space:pre-wrap}.message-row.self{flex-direction:row-reverse}.self .message-bubble{background:#e9f0ff;border-color:#e3ebfc;border-radius:13px 3px 13px 13px}.message-delivery{font-size:10px;color:#94a0b1;margin-top:5px;display:flex;align-items:center;justify-content:flex-end;gap:10px}.message-delivery .text-button{font-size:10px!important;padding:0}.message-delivery.failed,.message-failure{color:#c45e4c}.message-failure{font-size:11px;margin:4px 0 0;max-width:320px;line-height:1.6}.message-tools{display:flex;gap:3px;align-self:center;opacity:0;transition:opacity .12s}.message-row:hover .message-tools,.message-row:focus-within .message-tools{opacity:1}.message-tools button{font-size:10px;padding:4px;color:#60738e;border-radius:4px}.message-tools button:hover{background:#e9eef6;color:var(--pc-blue,#0090FC)}.system-message{font-size:11px;text-align:center;color:#8d9aad;line-height:1.7;max-width:80%;margin:18px auto}.media-bubble{padding:4px;overflow:hidden;background:#fff!important;line-height:0;min-width:80px}.message-image{display:block;max-width:320px;max-height:300px;object-fit:contain;border-radius:9px}.message-bubble video{display:block;width:320px;max-width:100%;max-height:300px;background:#071426;border-radius:8px}.message-bubble audio{display:block;width:270px;max-width:100%;height:38px}.audio-caption{font-size:11px;margin-bottom:6px;color:#597291}.file-card{display:flex;align-items:center;gap:12px;text-decoration:none;color:inherit;min-width:190px;max-width:320px;padding:4px 0}.file-card svg{width:32px;height:32px;color:var(--pc-blue,#0090FC)}.file-card>span{min-width:0}.file-card strong{display:block;font-weight:500;font-size:13px;overflow-wrap:anywhere}.file-card small{display:block;font-size:11px;color:var(--pc-muted,#65758b);margin-top:4px}.invite-card{text-align:left;display:flex;flex-direction:column;gap:6px;min-width:220px;max-width:320px;padding:3px 0}.invite-label{font-size:10px;letter-spacing:1px;color:#6d83a6}.invite-card strong{font-size:15px;font-weight:600}.invite-card span:not(.invite-label){font-size:12px;color:#5e7393}.invite-card b{font-size:12px;margin-top:4px;color:var(--pc-blue,#0090FC);font-weight:500}.message-bubble blockquote{margin:0 0 8px;padding:5px 10px;border-left:2px solid #9aafd0;font-size:11px;color:#71829a;white-space:pre-wrap;max-height:65px;overflow:hidden}.new-message-jump{position:absolute;bottom:205px;right:30px;padding:9px 14px!important;background:#fff!important;box-shadow:0 3px 16px #14213a12;border:1px solid #e2e9f4!important;border-radius:20px;font-size:12px;color:var(--pc-blue,#0090FC)!important}
.composer{position:relative;background:#fff;border-top:1px solid var(--pc-line,#e5eaf1);padding:10px 24px 16px;flex-shrink:0}.composer-tools{display:flex;align-items:center;gap:3px}.composer-tools .icon-button{width:32px;height:32px;color:#63758d}.composer-hint{margin-left:auto;font-size:10px;color:#9ba7b7}.hidden-input{display:none}.composer textarea{display:block;width:100%;border:0;resize:none;outline:none;min-height:67px;max-height:150px;padding:10px 3px 4px;font-size:14px;color:var(--pc-ink,#14213a);background:#fff;line-height:1.65;box-shadow:none}.composer textarea::placeholder{color:#a0acbc}.composer-bottom{display:flex;justify-content:space-between;align-items:center;gap:16px;min-height:35px}.composer-count{font-size:10px;color:#8b99ad}.send-button{background:var(--pc-blue,#0090FC)!important;color:#fff!important;padding:9px 18px!important;border-radius:8px;display:flex;align-items:center;gap:14px;font-size:12px!important;flex-shrink:0;margin-left:auto}.send-button svg{width:15px;height:15px}.send-button:disabled{background:#e9edf4!important;color:#9ca9bd!important;opacity:1!important}.send-error{font-size:11px;color:#c45e4c;margin:0;line-height:1.5}.readonly-panel{display:flex;align-items:center;justify-content:center;gap:10px;background:#fff;border-top:1px solid var(--pc-line,#e5eaf1);padding:28px;color:#7b889b;font-size:13px;min-height:100px}.readonly-panel svg{width:17px;height:17px}.emoji-panel{position:absolute;bottom:calc(100% + 8px);left:20px;display:grid;grid-template-columns:repeat(8,34px);gap:4px;padding:12px;background:white;border:1px solid var(--pc-line,#e5eaf1);border-radius:12px;box-shadow:0 7px 28px #18355712;z-index:2}.emoji-panel button{font-size:22px;height:34px;padding:0;border-radius:6px}.emoji-panel button:hover{background:#eff4fc}.composer-reference{display:flex;justify-content:space-between;gap:10px;background:#f2f5fa;border-radius:5px;padding:7px 10px;margin-top:7px;color:#6a7b94;font-size:11px}.composer-reference>span{overflow:hidden;text-overflow:ellipsis;white-space:nowrap}.composer-reference button{padding:0;font-size:15px}.pending-file{display:flex;align-items:center;gap:9px;max-width:380px;background:#f4f7fb;border:1px solid #e7edf5;border-radius:8px;padding:9px 12px;margin-top:8px}.pending-file>span{flex:1;min-width:0}.pending-file strong{display:block;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;font-size:12px;font-weight:500}.pending-file small{display:block;font-size:10px;color:#8491a4;margin-top:3px}.pending-file button{font-size:18px}.pending-file svg{color:var(--pc-blue,#0090FC)}
.empty-thread{display:flex;flex-direction:column;align-items:center;justify-content:center;background:#f8fafc;padding:30px;text-align:center}.empty-symbol{width:80px;height:80px;display:grid;place-items:center;border:1px solid #e2eaf8;border-radius:24px;background:#edf3ff;color:#6d92cf}.empty-symbol svg{width:40px;height:40px;stroke-width:1.4}.empty-thread h2{font-size:19px;font-weight:500;margin:26px 0 10px;letter-spacing:.3px}.empty-thread p{font-size:13px;color:#8a98ac;margin:0 0 20px}
/* Preserve message-specific styling over the native button reset. */
.pc-composer-mentions{display:flex;align-items:center;flex-wrap:wrap;gap:6px;padding:6px 0;font-size:11px;color:#6b7c94}.desktop-messages .pc-composer-mentions button{background:#edf3ff;color:#0090FC;border-radius:6px;padding:4px 8px;font-size:11px}.desktop-messages .pc-mention-trigger{font-size:21px}.message-row.search-highlight .message-bubble{outline:2px solid #8caef5;outline-offset:3px}.composer:has(.pc-voice-recorder){max-height:65%;overflow-y:auto}
.desktop-messages .message-avatar{background:#e9effb;color:#526d9a}
.desktop-messages .invite-card{align-items:flex-start;justify-content:flex-start;text-align:left}
.composer-extra-tools{display:flex;align-items:center;gap:10px;padding:4px 0;color:#718199;font-size:11px}.composer-extra-tools button{color:#607594;padding:4px 6px;border-radius:5px}.composer-extra-tools button:hover{background:#f0f5fe}.sticker-panel{position:absolute;bottom:100%;left:16px;z-index:8;display:grid;grid-template-columns:repeat(6,50px);gap:4px;padding:12px;background:#fff;border:1px solid #e4eaf3;border-radius:12px;box-shadow:0 6px 24px #14213a12}.sticker-panel button{display:flex;flex-direction:column;align-items:center;padding:5px}.sticker-panel span{font-size:28px}.sticker-panel small{font-size:10px;color:#71839b}.inbox-batch,.message-selection{display:flex;gap:8px;align-items:center;padding:9px 16px;font-size:11px;background:#f1f6ff;border-bottom:1px solid #e5eaf1}.inbox-batch button,.message-selection button{color:#0090FC;padding:5px}.inbox-more{display:block;width:100%;padding:16px!important}.conversation-item.batch-selected{outline:2px solid #8caff8;outline-offset:-2px}.composer:has(.pc-camera){max-height:72%;overflow-y:auto}
@media(max-width:1100px){.desktop-messages{grid-template-columns:270px minmax(0,1fr)}.thread-heading{padding-left:20px;padding-right:20px}.message-viewport{padding-left:20px;padding-right:20px}.message-tools{flex-direction:column}.message-column{max-width:75%}.composer-hint{display:none}.message-image{max-width:240px}.message-bubble audio{width:220px}}
@media(prefers-reduced-motion:reduce){.message-tools{transition:none}}
</style>
<style scoped>
.composer-hint,.composer-count,.pending-file small{font-size:12px;color:#65758b}
.composer textarea::placeholder,.empty-thread p,.readonly-panel{color:#65758b}
.conversation-topline time{font-size:11px;color:#65758b}
.message-bubble.packet-message-bubble{padding:0;border:0;background:transparent}
.notice-layer{position:absolute;inset:0;z-index:30;display:flex;align-items:stretch;justify-content:flex-start;background:rgba(15,23,42,.28)}
.notice-sheet{width:min(420px,100%);background:#fff;border-right:1px solid #e5eaf1;display:flex;flex-direction:column}
.notice-sheet-head{padding:20px;display:flex;align-items:flex-start;justify-content:space-between;gap:12px}
.notice-sheet-head h2{margin:0;font-size:18px}
.notice-sheet-head p{margin:6px 0 0;color:#65758b;font-size:12px}
.notice-sheet-actions{display:flex;align-items:center;gap:8px}
.notice-list,.notice-detail{padding:0 12px 20px;overflow:auto}
.notice-row{width:100%;display:flex;flex-direction:column;align-items:flex-start;gap:4px;padding:12px;border:0;border-radius:12px;background:transparent;text-align:left}
.notice-row:hover{background:#f4f6fa}
.notice-row strong{font-size:14px}
.notice-row span{color:#475569;font-size:13px;line-height:1.45}
.notice-row small{color:#94a3b8;font-size:11px}
.notice-detail p{margin:0;padding:8px 8px 0;font-size:15px;line-height:1.6;white-space:pre-wrap}
</style>
