<template>
  <view class="chat-page chatroom-uikit-h5">
    <!-- 导航栏 -->
    <NavBar :title="chatTitle" :showBack="true" variant="compact">
      <!-- #ifdef H5 -->
      <template #title>
        <view
          class="reference-chat-identity"
          :class="{ 'has-compact-actions': isGroup || isCurrentOfficialService }"
          role="button"
          aria-label="打开聊天详情"
          @click="goSettings"
        >
          <MyAvatar
            class="reference-chat-avatar"
            :src="currentConversation?.faceURL || ''"
            :name="chatTitle"
            :user-id="currentConversation?.userID || currentConversation?.groupID || ''"
            :size="64"
          />
          <view class="reference-chat-copy">
            <view class="reference-chat-title-row">
              <text class="reference-chat-title text-ellipsis">{{ chatTitle }}</text>
              <OfficialBadge v-if="isCurrentOfficialService" compact icon-only />
            </view>
            <view class="reference-chat-status">
              <text v-if="showPresencePulse" class="reference-chat-status-dot" aria-hidden="true" />
              <text class="reference-chat-status-text text-ellipsis">{{ chatPresenceText }}</text>
            </view>
          </view>
        </view>
      </template>
      <!-- #endif -->
      <!-- #ifndef H5 -->
      <template v-if="isCurrentOfficialService" #title>
        <view class="official-chat-title">
          <text class="official-chat-name">{{ chatTitle }}</text>
          <OfficialBadge compact icon-only />
        </view>
      </template>
      <!-- #endif -->
      <template #right>
        <view class="chat-header-actions">
          <view v-if="canStartCall" class="chat-tool-button" role="button" aria-label="发起语音通话" @click="startCall('c101')">
            <image class="header-tool-icon" src="/static/icons/reference-phone.png" mode="aspectFit" aria-hidden="true" />
          </view>
          <view v-if="canStartCall" class="chat-tool-button" role="button" aria-label="发起视频通话" @click="startCall('c100')">
            <image class="header-tool-icon" src="/static/icons/reference-video.png" mode="aspectFit" aria-hidden="true" />
          </view>
          <view class="chat-tool-button" role="button" aria-label="打开聊天设置" @click="goSettings">
            <image class="header-tool-icon" src="/static/icons/reference-more-vertical.png" mode="aspectFit" aria-hidden="true" />
          </view>
        </view>
      </template>
    </NavBar>

    <view v-if="groupAnnouncement" class="group-announcement-banner" role="button" aria-label="查看群公告" @click="showGroupAnnouncement">
      <view class="group-announcement-label"><image src="/static/icons/file-text.png" mode="aspectFit" aria-hidden="true" /><text>群公告</text></view>
      <text class="group-announcement-copy text-ellipsis">{{ groupAnnouncement }}</text>
      <image class="group-announcement-chevron" src="/static/icons/reference-chevron-right.png" mode="aspectFit" aria-hidden="true" />
    </view>

    <!-- 消息列表 -->
    <scroll-view
      class="message-list"
      scroll-y
      :scroll-into-view="scrollToId"
      :scroll-with-animation="scrollWithAnimation"
      @scroll="handleMessageScroll"
      @scrolltoupper="handleScrollTop"
      @scrolltolower="handleReachedBottom"
      @touchstart="handleMessageListTouchStart"
      @touchmove="handleMessageListTouchMove"
    >
      <view class="message-container">
        <view v-if="!currentConversation" class="conversation-context-error">
          <text class="state-title">会话已失效</text>
          <text class="state-description">请返回消息列表后重新进入聊天</text>
          <button class="state-retry" @click="goConversationList">返回消息列表</button>
        </view>
        <view v-else-if="historyLoadStatus === 'error'" class="history-load-error">
          <text class="state-title">消息记录加载失败</text>
          <text class="state-description">{{ historyLoadError }}</text>
          <button class="state-retry" @click="retryHistory">重新加载</button>
        </view>
        <view v-else-if="historyLoadStatus === 'ready' && !loading && renderMessageList.length === 0" class="chat-empty-state">
          <text class="state-description">暂无消息，开始聊天吧</text>
        </view>
        <view v-if="currentConversation && loading" class="loading-more">
          <text class="loading-text">加载中...</text>
        </view>
        <view v-if="!hasMoreMessage && renderMessageList.length > 0" class="no-more">
          <text class="no-more-text">没有更多消息了</text>
        </view>

        <!-- #ifdef APP-PLUS -->
        <view
          v-for="(msg, index) in renderMessageList"
          :key="msg.clientMsgID || msg.serverMsgID || index"
          :id="'msg-' + (msg.clientMsgID || msg.serverMsgID || index)"
          class="app-message-row"
          :class="{ 'is-self': isSelf(msg), 'is-latest': index === renderMessageList.length - 1 }"
        >
          <text v-if="showTime(index)" class="app-message-time">{{ formatMsgTime(msg.sendTime) }}</text>
          <view
            class="app-message-line"
            :class="{ 'is-self': isSelf(msg), 'is-notice': isNotificationMsg(msg) }"
          >
            <MyAvatar
              v-if="!isSelf(msg) && !isNotificationMsg(msg)"
              class="app-message-avatar"
              :src="appMessageAvatar(msg)"
              :name="appMessageSender(msg)"
              :user-id="msg.sendID"
              :size="72"
              @click="goUserCard(msg.sendID)"
            />
            <view
              class="app-message-content"
              :class="{ 'is-self': isSelf(msg), 'is-notice': isNotificationMsg(msg) }"
            >
              <text v-if="!isSelf(msg) && !isNotificationMsg(msg)" class="app-message-sender">{{ appMessageSender(msg) }}</text>
              <view
                class="app-message-bubble"
                :class="{
                  'is-self': isSelf(msg),
                  'is-notice': isNotificationMsg(msg),
                  'is-call-record': isCallRecordMessage(msg),
                  'is-resource': isResourceMessage(msg),
                  'is-visual-resource': isVisualResourceMessage(msg),
                  'is-voice-resource': Number(msg.contentType) === MessageType.Sound,
                  'is-ordinary-packet': Boolean(ordinaryPacketCard(msg)),
                }"
                @click="handleAppMessageClick(msg)"
                @touchstart="beginMessageGesture(msg, $event)"
                @touchmove="moveMessageGesture(msg, $event)"
                @touchend="endMessageGesture(msg)"
                @touchcancel="cancelMessageGesture(msg)"
                @longpress="onLongPress(msg)"
              >
                <view v-if="isCallRecordMessage(msg)" class="msg-call-record" role="button" :aria-label="`再次发起${callRecordTitle(msg)}`" @click.stop="redialCall(msg)">
                  <view class="call-record-icon" aria-hidden="true">
                    <image :src="callRecordData(msg).callType === 'c100' ? '/static/icons/video.png' : '/static/icons/phone.png'" mode="aspectFit" />
                  </view>
                  <view class="call-record-copy">
                    <text class="call-record-title">{{ callRecordTitle(msg) }}</text>
                    <text class="call-record-result">{{ callRecordResult(msg) }}</text>
                  </view>
                </view>
                <view
                  v-else-if="msg.contentType === MessageType.Picture && !isImageUnavailable(msg)"
                  class="resource-message-shell visual-resource-shell"
                >
                  <image
                    class="msg-image app-msg-image"
                    :src="imageDisplayURL(msg)"
                    mode="widthFix"
                    lazy-load
                    @click.stop="previewImage(msg)"
                    @error="markImageUnavailable(msg)"
                  />
                  <AttachmentUploadProgress
                    v-if="attachmentProgressVisible(msg)"
                    :progress="attachmentProgressFor(msg)"
                  />
                </view>
                <view v-else-if="msg.contentType === MessageType.Picture" class="msg-image-unavailable">
                  <image class="msg-image-unavailable-icon" src="/static/icons/image.png" mode="aspectFit" aria-hidden="true" />
                  <text>图片已失效</text>
                </view>
                <view v-else-if="msg.contentType === MessageType.Sound" class="resource-message-shell">
                  <view
                    class="msg-voice"
                    :class="{
                      'is-loading': isVoicePlayback(msg, 'loading'),
                      'is-playing': isVoicePlayback(msg, 'playing'),
                      'is-paused': isVoicePlayback(msg, 'paused'),
                      'has-error': isVoicePlayback(msg, 'error'),
                    }"
                    role="button"
                    :aria-label="voicePlaybackLabel(msg)"
                    @click.stop="playVoice(msg)"
                  >
                    <view class="voice-playback-icon" aria-hidden="true">
                      <view v-if="isVoicePlayback(msg, 'loading')" class="voice-loading-ring"></view>
                      <image v-else-if="isVoicePlayback(msg, 'playing')" class="voice-control-icon voice-pause-glyph" src="/static/icons/pause.png" mode="aspectFit" />
                      <image v-else class="voice-control-icon voice-play-glyph" src="/static/icons/play.png" mode="aspectFit" />
                    </view>
                    <view class="voice-playback-body">
                      <view class="voice-waveform" aria-hidden="true">
                        <view v-for="bar in 12" :key="bar" class="voice-wave-bar" :style="voiceWaveBarStyle(msg, bar)"></view>
                      </view>
                      <view class="voice-playback-progress" aria-hidden="true">
                        <view class="voice-playback-progress-fill" :style="{ width: `${voiceProgressFor(msg)}%` }"></view>
                      </view>
                      <text v-if="isVoicePlayback(msg, 'error')" class="voice-playback-error">播放失败，点击重试</text>
                      <text v-else class="voice-playback-state">{{ voicePlaybackStatusText(msg) }}</text>
                    </view>
                    <text class="voice-duration">{{ voiceDurationText(msg) }}</text>
                    <button
                      v-if="isVoicePlaybackActive(msg)"
                      class="voice-stop-button"
                      aria-label="停止播放语音"
                      @click.stop="stopVoicePlayback(msg)"
                    >
                      <image src="/static/icons/x.png" mode="aspectFit" aria-hidden="true" />
                    </button>
                  </view>
                  <AttachmentUploadProgress
                    v-if="attachmentProgressVisible(msg)"
                    :progress="attachmentProgressFor(msg)"
                  />
                </view>
                <view v-else-if="msg.contentType === MessageType.Video" class="resource-message-shell visual-resource-shell">
                  <VideoMessagePreview
                    :poster="videoPosterURL(msg)"
                    :duration="videoDurationText(msg)"
                    @play="openVideo(msg)"
                  />
                  <AttachmentUploadProgress
                    v-if="attachmentProgressVisible(msg)"
                    :progress="attachmentProgressFor(msg)"
                  />
                </view>
                <view v-else-if="msg.contentType === MessageType.File" class="resource-message-shell">
                  <view class="msg-file" @click.stop="openFile(msg)">
                    <view class="file-icon" aria-hidden="true"><image class="file-semantic-icon" src="/static/icons/file-text.png" mode="aspectFit" /></view>
                    <view class="file-info">
                      <text class="file-name">{{ msg.fileElem?.fileName || '文件' }}</text>
                      <text class="file-size">{{ formatFileSize(msg.fileElem?.fileSize || 0) }}</text>
                    </view>
                    <text class="file-open">打开</text>
                  </view>
                  <AttachmentUploadProgress
                    v-if="attachmentProgressVisible(msg)"
                    :progress="attachmentProgressFor(msg)"
                  />
                </view>
                <view v-else-if="msg.contentType === MessageType.AtText" class="msg-at-text" :class="{ 'mentions-me': isMessageMentioningMe(msg) }">
                  <view v-if="msg.atTextElem?.quoteMessage" class="quoted-card">
                    <text class="quoted-author">{{ getQuoteAuthor(msg.atTextElem.quoteMessage) }}</text>
                    <text class="quoted-preview">{{ getMessagePreview(msg.atTextElem.quoteMessage) }}</text>
                  </view>
                  <text class="app-message-text">{{ msg.atTextElem?.text }}</text>
                </view>
                <view v-else-if="msg.contentType === MessageType.Quote" class="msg-quote">
                  <view class="quoted-card">
                    <text class="quoted-author">{{ getQuoteAuthor(msg.quoteElem?.quoteMessage) }}</text>
                    <text class="quoted-preview">{{ getMessagePreview(msg.quoteElem?.quoteMessage) }}</text>
                  </view>
                  <text class="app-message-text">{{ msg.quoteElem?.text }}</text>
                </view>
                <view v-else-if="msg.contentType === MessageType.Face" class="msg-face">
                  <text class="msg-face-emoji">{{ msg.faceElem?.data || '😊' }}</text>
                </view>
                <view v-else-if="isStickerMessage(msg)" class="msg-face" :aria-label="stickerData(msg).name || '大表情'">
                  <text class="msg-face-emoji">{{ stickerData(msg).emoji || '🙂' }}</text>
                  <text class="msg-face-name">{{ stickerData(msg).name || '表情' }}</text>
                </view>
                <OrdinaryPacketCard v-else-if="ordinaryPacketCard(msg)" :card="ordinaryPacketCard(msg)" @open="openOrdinaryPacket" />
                <text v-else class="app-message-text">{{ appMessageText(msg) }}</text>
              </view>
              <text v-if="isSelf(msg) && Number(msg.status) === 3 && groupReadOnlyText" class="failed-read-only">{{ groupReadOnlyText }}</text>
              <view
                v-else-if="isSelf(msg) && !isNotificationMsg(msg) && Number(msg.status) === 3"
                class="app-send-fail"
                @click.stop="resendMessage(msg)"
              >
                <image class="fail-icon" src="/static/icons/alert-circle.png" mode="aspectFit" />
                <text>{{ messageFailureText(msg) }}</text>
              </view>
              <text
                v-else-if="!isNotificationMsg(msg) && shouldShowMessageStatus(msg)"
                class="app-message-status"
                :class="{ read: isMessageRead(msg), actionable: hasGroupReadStats(msg) }"
                @click.stop="showGroupReadStats(msg)"
              >{{ messageStatusText(msg) }}</text>
            </view>
            <MyAvatar
              v-if="isSelf(msg) && !isNotificationMsg(msg)"
              class="app-message-avatar"
              :src="appMessageAvatar(msg)"
              :name="appMessageSender(msg)"
              :user-id="msg.sendID"
              :size="72"
            />
          </view>
        </view>
        <!-- #endif -->

        <!-- #ifndef APP-PLUS -->
        <view
          v-for="(msg, index) in renderMessageList"
          :key="msg.clientMsgID || msg.serverMsgID || index"
          :id="'msg-' + (msg.clientMsgID || msg.serverMsgID || index)"
        >
        <!-- 时间分隔 -->
        <view v-if="showTime(index)" class="time-divider">
          <text class="time-text">{{ formatMsgTime(msg.sendTime) }}</text>
        </view>

        <!-- 参考工程将系统通知作为对方消息展示 -->
        <view v-if="isNotificationMsg(msg)" class="message-item notification-message">
          <MyAvatar
            class="h5-outer-avatar"
            :src="currentConversation?.faceURL || ''"
            :name="chatTitle"
            :user-id="currentConversation?.userID || currentConversation?.groupID || ''"
            :size="72"
            @click="currentConversation?.userID && goUserCard(currentConversation.userID)"
          />
          <view class="message-body">
            <view class="bubble">
              <text class="msg-text">[{{ getNotificationText(msg) }}]</text>
              <view class="chatroom-message-footer">
                <text class="chatroom-message-time">{{ formatMsgTime(msg.sendTime).slice(-5) }}</text>
              </view>
            </view>
          </view>
        </view>

        <!-- 普通消息 -->
        <view v-else class="message-item" :class="{ 'is-self': msg.sendID === getLoginUserIDSync(), 'is-latest': index === renderMessageList.length - 1 }">
          <!-- 左边头像（对方消息） -->
          <MyAvatar
            v-if="msg.sendID !== getLoginUserIDSync()"
            class="h5-outer-avatar"
            :src="msg.senderFaceUrl"
            :name="msg.senderNickname"
            :user-id="msg.sendID"
            :size="72"
            @click="goUserCard(msg.sendID)"
          />
          <view class="message-body">
            <view
              class="bubble"
              :class="{
                'bubble-self': msg.sendID === getLoginUserIDSync(),
                'bubble-self-voice': msg.sendID === getLoginUserIDSync() && Number(msg.contentType) === MessageType.Sound,
                'bubble-video-resource': Number(msg.contentType) === MessageType.Video,
                'bubble-face': msg.contentType === MessageType.Face,
                'bubble-emoji-only': isEmojiOnlyMessage(msg),
                'bubble-packet': Boolean(ordinaryPacketCard(msg)),
              }"
              @touchstart="beginMessageGesture(msg, $event)"
              @touchmove="moveMessageGesture(msg, $event)"
              @touchend="endMessageGesture(msg)"
              @touchcancel="cancelMessageGesture(msg)"
              @longpress="onLongPress(msg)"
            >
              <view v-if="msg.sendID !== getLoginUserIDSync() && isGroup" class="sender-identity">
                <text class="sender-name">{{ isOfficialCustomerService(msg.sendID) ? 'LINKX 官方客服' : msg.senderNickname }}</text>
                <OfficialBadge v-if="isOfficialCustomerService(msg.sendID)" compact />
              </view>
              <!-- 文本消息 -->
              <text v-if="msg.contentType === MessageType.Text" class="msg-text">
                {{ msg.textElem?.content?.text || msg.textElem?.content }}
              </text>
              <!-- @消息 -->
              <view v-else-if="msg.contentType === MessageType.AtText" class="msg-at-text" :class="{ 'mentions-me': isMessageMentioningMe(msg) }">
                <view v-if="msg.atTextElem?.quoteMessage" class="quoted-card">
                  <text class="quoted-author">{{ getQuoteAuthor(msg.atTextElem.quoteMessage) }}</text>
                  <text class="quoted-preview">{{ getMessagePreview(msg.atTextElem.quoteMessage) }}</text>
                </view>
                <text class="msg-text">{{ msg.atTextElem?.text }}</text>
              </view>
              <!-- 图片消息 -->
              <view
                v-else-if="msg.contentType === MessageType.Picture && !isImageUnavailable(msg)"
                class="resource-message-shell visual-resource-shell"
              >
                <image
                  class="msg-image"
                  :src="imageDisplayURL(msg)"
                  mode="widthFix"
                  lazy-load
                  @click="previewImage(msg)"
                  @error="markImageUnavailable(msg)"
                />
                <AttachmentUploadProgress
                  v-if="attachmentProgressVisible(msg)"
                  :progress="attachmentProgressFor(msg)"
                />
              </view>
              <view v-else-if="msg.contentType === MessageType.Picture" class="msg-image-unavailable" aria-label="图片已失效">
                <image class="msg-image-unavailable-icon" src="/static/icons/image.png" mode="aspectFit" aria-hidden="true" />
                <text>图片已失效</text>
              </view>
              <!-- 语音消息 -->
              <view v-else-if="msg.contentType === MessageType.Sound" class="resource-message-shell">
                <view
                  class="msg-voice"
                  :class="{
                    'is-loading': isVoicePlayback(msg, 'loading'),
                    'is-playing': isVoicePlayback(msg, 'playing'),
                    'is-paused': isVoicePlayback(msg, 'paused'),
                    'has-error': isVoicePlayback(msg, 'error'),
                  }"
                  role="button"
                  :aria-label="voicePlaybackLabel(msg)"
                  @click.stop="playVoice(msg)"
                >
                  <view class="voice-playback-icon" aria-hidden="true">
                    <view v-if="isVoicePlayback(msg, 'loading')" class="voice-loading-ring"></view>
                    <image v-else-if="isVoicePlayback(msg, 'playing')" class="voice-control-icon voice-pause-glyph" src="/static/icons/pause.png" mode="aspectFit" />
                    <image v-else class="voice-control-icon voice-play-glyph" src="/static/icons/play.png" mode="aspectFit" />
                  </view>
                  <view class="voice-playback-body">
                    <view class="voice-waveform" aria-hidden="true">
                      <view v-for="bar in 12" :key="bar" class="voice-wave-bar" :style="voiceWaveBarStyle(msg, bar)"></view>
                    </view>
                    <view class="voice-playback-progress" aria-hidden="true">
                      <view class="voice-playback-progress-fill" :style="{ width: `${voiceProgressFor(msg)}%` }"></view>
                    </view>
                    <text v-if="isVoicePlayback(msg, 'error')" class="voice-playback-error">播放失败，点击重试</text>
                    <text v-else class="voice-playback-state">{{ voicePlaybackStatusText(msg) }}</text>
                  </view>
                  <text class="voice-duration">{{ voiceDurationText(msg) }}</text>
                  <button
                    v-if="isVoicePlaybackActive(msg)"
                    class="voice-stop-button"
                    aria-label="停止播放语音"
                    @click.stop="stopVoicePlayback(msg)"
                  >
                    <image src="/static/icons/x.png" mode="aspectFit" aria-hidden="true" />
                  </button>
                </view>
                <AttachmentUploadProgress
                  v-if="attachmentProgressVisible(msg)"
                  :progress="attachmentProgressFor(msg)"
                />
              </view>
              <!-- 视频消息 -->
              <view v-else-if="msg.contentType === MessageType.Video" class="resource-message-shell visual-resource-shell">
                <VideoMessagePreview
                  :poster="videoPosterURL(msg)"
                  :duration="videoDurationText(msg)"
                  @play="openVideo(msg)"
                />
                <AttachmentUploadProgress
                  v-if="attachmentProgressVisible(msg)"
                  :progress="attachmentProgressFor(msg)"
                />
              </view>
              <!-- 文件消息 -->
              <view v-else-if="msg.contentType === MessageType.File" class="resource-message-shell">
                <view class="msg-file" @click.stop="openFile(msg)">
                  <view class="file-icon" aria-hidden="true"><image class="file-semantic-icon" src="/static/icons/file-text.png" mode="aspectFit" /></view>
                  <view class="file-info">
                    <text class="file-name">{{ msg.fileElem?.fileName || '文件' }}</text>
                    <text class="file-size">{{ formatFileSize(msg.fileElem?.fileSize || 0) }}</text>
                  </view>
                  <text class="file-open">打开</text>
                </view>
                <AttachmentUploadProgress
                  v-if="attachmentProgressVisible(msg)"
                  :progress="attachmentProgressFor(msg)"
                />
              </view>
              <!-- 引用回复 -->
              <view v-else-if="msg.contentType === MessageType.Quote" class="msg-quote">
                <view class="quoted-card">
                  <text class="quoted-author">{{ getQuoteAuthor(msg.quoteElem?.quoteMessage) }}</text>
                  <text class="quoted-preview">{{ getMessagePreview(msg.quoteElem?.quoteMessage) }}</text>
                </view>
                <text class="msg-text">{{ msg.quoteElem?.text }}</text>
              </view>
              <!-- 独立大表情消息 -->
              <view v-else-if="msg.contentType === MessageType.Face" class="msg-face">
                <text class="msg-face-emoji">{{ msg.faceElem?.data || '😊' }}</text>
              </view>
              <view v-else-if="isStickerMessage(msg)" class="msg-face" :aria-label="stickerData(msg).name || '大表情'">
                <text class="msg-face-emoji">{{ stickerData(msg).emoji || '🙂' }}</text>
                <text class="msg-face-name">{{ stickerData(msg).name || '表情' }}</text>
              </view>
              <!-- 通话记录 -->
              <view v-else-if="isCallRecordMessage(msg)" class="msg-call-record" role="button" :aria-label="`再次发起${callRecordTitle(msg)}`" @click.stop="redialCall(msg)">
                <view class="call-record-icon" aria-hidden="true">
                  <image :src="callRecordData(msg).callType === 'c100' ? '/static/icons/video.png' : '/static/icons/phone.png'" mode="aspectFit" />
                </view>
                <view class="call-record-copy">
                  <text class="call-record-title">{{ callRecordTitle(msg) }}</text>
                  <text class="call-record-result">{{ callRecordResult(msg) }}</text>
                </view>
              </view>
              <!-- 其他自定义消息 -->
              <OrdinaryPacketCard v-else-if="ordinaryPacketCard(msg)" :card="ordinaryPacketCard(msg)" @open="openOrdinaryPacket" />
              <view v-else-if="msg.contentType === MessageType.Custom">
                <text class="msg-text">{{ parseMessageByType(msg) }}</text>
              </view>
              <!-- 撤回消息 -->
              <text v-else-if="msg.contentType === MessageType.Revoke" class="msg-revoke">
                {{ getRevokeText(msg) }}
              </text>
              <!-- 其他 -->
              <text v-else class="msg-text">[暂不支持的消息类型]</text>
              <view class="chatroom-message-footer">
                <text class="chatroom-message-time">{{ formatMsgTime(msg.sendTime).slice(-5) }}</text>
              </view>
            </view>
            <!-- 发送状态 -->
            <text v-if="isSelf(msg) && Number(msg.status) === 3 && groupReadOnlyText" class="failed-read-only">{{ groupReadOnlyText }}</text>
            <view v-else-if="isSelf(msg) && msg.status === 3" class="send-fail" @click="resendMessage(msg)">
              <image class="fail-icon" src="/static/icons/alert-circle.png" mode="aspectFit" />
              <text class="fail-text">{{ messageFailureText(msg) }}</text>
            </view>
            <text
              v-else-if="shouldShowMessageStatus(msg)"
              class="send-state"
              :class="{ read: isMessageRead(msg), actionable: hasGroupReadStats(msg) }"
              @click.stop="showGroupReadStats(msg)"
            >{{ messageStatusText(msg) }}</text>
          </view>

        </view>
        </view>
        <!-- #endif -->

      <view id="msg-bottom" style="height: 20rpx;"></view>
      </view>
    </scroll-view>

    <!-- 底部输入区 -->
    <view v-if="currentConversation" class="chat-footer safe-area-bottom">
      <view v-if="groupReadOnlyText" class="group-read-only" aria-live="polite">
        <text>{{ groupReadOnlyText }}</text>
        <button v-if="groupAccessStatus === 'unavailable'" class="group-status-retry" @click="loadCurrentGroupContext">重试</button>
      </view>
      <!-- 全员禁言提示 -->
      <view v-else-if="isGroupMuted" class="mute-bar">
        <text class="mute-text">当前群组已开启全员禁言</text>
      </view>

      <template v-else>
      <view
        v-if="voiceRecordState !== 'idle'"
        class="recording-panel"
        :class="[`state-${voiceRecordState}`, { 'is-cancel-pending': voiceCancelPending }]"
        aria-live="polite"
      >
        <view class="recording-panel-main">
          <view class="recording-pulse" aria-hidden="true"></view>
          <view class="recording-feedback">
            <text class="recording-time">{{ formatVoiceClock(recordingSeconds) }}</text>
            <text class="recording-instruction">{{ voiceRecordingInstruction }}</text>
          </view>
          <view v-if="voiceRecordState === 'recording'" class="recording-wave" aria-hidden="true">
            <view v-for="bar in 16" :key="bar" class="recording-wave-bar"></view>
          </view>
        </view>
        <button
          v-if="voiceRecordState === 'recording' || voiceRecordState === 'requesting'"
          class="recording-cancel"
          @click.stop="cancelVoiceGesture"
        >取消</button>
        <button v-else-if="voiceRecordState === 'error'" class="recording-cancel" @click.stop="resetVoiceRecorder">关闭</button>
      </view>
      <view v-if="quotedMessage" class="quote-input-bar">
        <view class="quote-input-content">
          <text class="quote-input-title">回复 {{ getQuoteAuthor(quotedMessage) }}</text>
          <text class="quote-input-preview">{{ getMessagePreview(quotedMessage) }}</text>
        </view>
        <view class="quote-close" role="button" aria-label="取消回复" @click="cancelQuote">✕</view>
      </view>
      <view class="input-bar">
        <view
          v-if="!isCurrentOfficialService"
          class="composer-voice-button"
          role="button"
          :aria-label="voiceMode ? '切换到文字输入' : '切换到语音输入'"
          @click="toggleVoiceMode"
        >
          <image class="composer-semantic-icon" :src="voiceMode ? '/static/icons/keyboard.png' : '/static/icons/mic.png'" mode="aspectFit" aria-hidden="true" />
        </view>
        <template v-if="!voiceMode">
          <view class="composer-field">
            <textarea
              v-model="inputText"
              class="chat-input chat-input-area"
              :style="{ height: composerHeight + 'px' }"
              :auto-height="true"
              :disable-default-padding="true"
              :maxlength="-1"
              :adjust-position="true"
              :focus="composerFocused"
              :show-confirm-bar="false"
              :cursor-spacing="12"
              placeholder="输入消息..."
              @linechange="handleComposerLineChange"
              @keydown="handleComposerKeydown"
              @focus="handleComposerFocus"
              @blur="composerFocused = false"
              @input="handleComposerInput"
            />
          </view>
          <view class="emoji-btn" role="button" :aria-label="showEmoji ? '切换到键盘' : '打开表情面板'" @click="toggleEmoji"><image class="composer-semantic-icon" :src="showEmoji ? '/static/icons/keyboard.png' : '/static/icons/smile.png'" mode="aspectFit" aria-hidden="true" /></view>
          <view v-if="isGroup" class="mention-shortcut" role="button" aria-label="提醒群成员" @click="openMentionPicker">@</view>
        </template>
        <template v-else>
          <view
            class="hold-to-talk"
            :class="{
              'is-recording': voiceRecordState === 'recording',
              'is-requesting': voiceRecordState === 'requesting',
              'is-cancel-pending': voiceCancelPending,
            }"
            role="button"
            tabindex="0"
            :aria-label="holdToTalkLabel"
            @touchstart.stop.prevent="beginVoiceGesture"
            @touchmove.stop.prevent="moveVoiceGesture"
            @touchend.stop.prevent="finishVoiceGesture"
            @touchcancel.stop.prevent="cancelVoiceGesture"
            @mousedown.stop.prevent="beginVoiceGesture"
            @mousemove.stop.prevent="moveVoiceGesture"
            @mouseup.stop.prevent="finishVoiceGesture"
            @mouseleave="handleVoicePointerLeave"
            @keydown.space.prevent="beginVoiceGesture"
            @keyup.space.prevent="finishVoiceGesture"
          >
            <text>{{ holdToTalkLabel }}</text>
          </view>
        </template>
        <button v-if="inputText.trim() && !voiceMode" class="composer-send" @click="sendText">发送</button>
        <view v-else class="plus-btn" role="button" aria-label="打开附件面板" @click="toggleActionBar"><image class="composer-semantic-icon" src="/static/icons/plus-circle.png" mode="aspectFit" aria-hidden="true" /></view>
      </view>

      <!-- 操作栏 -->
      <view v-if="showActionBar" class="action-bar">
        <view class="action-item" @click="chooseImage">
          <view class="action-icon" aria-hidden="true"><image class="action-semantic-icon" src="/static/icons/image.png" mode="aspectFit" /></view>
          <text class="action-label">图片</text>
        </view>
        <view class="action-item" @click="takePhoto">
          <view class="action-icon" aria-hidden="true"><image class="action-semantic-icon" src="/static/icons/camera.png" mode="aspectFit" /></view>
          <text class="action-label">拍照</text>
        </view>
        <view class="action-item" @click="chooseVideo">
          <view class="action-icon" aria-hidden="true"><image class="action-semantic-icon" src="/static/icons/video.png" mode="aspectFit" /></view>
          <text class="action-label">视频</text>
        </view>
        <view class="action-item" @click="chooseFile">
          <view class="action-icon" aria-hidden="true"><image class="action-semantic-icon" src="/static/icons/file-text.png" mode="aspectFit" /></view>
          <text class="action-label">文件</text>
        </view>
        <view v-if="isGroup" class="action-item" @click="openMentionPicker">
          <view class="action-icon" aria-hidden="true"><text class="action-at">@</text></view>
          <text class="action-label">提醒成员</text>
        </view>
        <view v-if="isGroup" class="action-item" @click="openGroupInvite">
          <view class="action-icon" aria-hidden="true"><image class="action-semantic-icon" src="/static/icons/reference-user-plus-blue.png" mode="aspectFit" /></view>
          <text class="action-label">邀请</text>
        </view>
        <view v-if="currentConversation && (isGroup || currentConversation.userID)" class="action-item" @click="sendOrdinary">
          <view class="action-icon" aria-hidden="true"><text>包</text></view><text class="action-label">发红包</text>
        </view>

      </view>

      <!-- 表情面板 -->
      <view v-if="showEmoji" class="emoji-panel">
        <view class="emoji-tabs">
          <text
            class="emoji-tab"
            :class="{ active: emojiPanelMode === 'emoji' }"
            @click="emojiPanelMode = 'emoji'"
          >Emoji</text>
          <text
            class="emoji-tab"
            :class="{ active: emojiPanelMode === 'sticker' }"
            @click="emojiPanelMode = 'sticker'"
          >大表情</text>
        </view>
        <scroll-view scroll-y class="emoji-scroll">
          <view v-if="emojiPanelMode === 'emoji'" class="emoji-grid">
            <text
              v-for="emoji in emojiList"
              :key="emoji"
              class="emoji-item"
              @click="insertEmoji(emoji)"
            >{{ emoji }}</text>
          </view>
          <view v-else class="sticker-grid">
            <view
              v-for="sticker in stickerList"
              :key="sticker.index"
              class="sticker-item"
              @click="sendSticker(sticker)"
            >
              <text class="sticker-emoji">{{ sticker.emoji }}</text>
              <text class="sticker-name">{{ sticker.name }}</text>
            </view>
          </view>
        </scroll-view>
      </view>
      </template>
    </view>

    <view v-if="showMentionPicker" class="mention-overlay" @click.self="closeMentionPicker">
      <view class="mention-panel">
        <view class="mention-header">
          <text class="mention-title">选择要提醒的人</text>
          <view class="mention-close" role="button" aria-label="关闭成员选择" @click="closeMentionPicker">✕</view>
        </view>
        <input v-model="mentionKeyword" class="mention-search" placeholder="搜索群成员" />
        <scroll-view scroll-y class="mention-list">
          <view class="mention-member mention-all" @click="selectMentionAll">
            <view class="mention-all-avatar">@</view>
            <view class="mention-member-info">
              <text class="mention-member-name">所有人</text>
              <text class="mention-member-id">提醒群内全部成员</text>
            </view>
          </view>
          <view v-if="mentionLoading" class="mention-empty">正在加载...</view>
          <view v-else-if="filteredMentionMembers.length === 0" class="mention-empty">没有找到群成员</view>
          <view
            v-for="member in filteredMentionMembers"
            :key="member.userID"
            class="mention-member"
            @click="selectMentionMember(member)"
          >
            <MyAvatar :src="member.faceURL" :name="member.nickname" :size="72" />
            <view class="mention-member-info">
              <text class="mention-member-name">{{ member.nickname || member.userID }}</text>
              <text class="mention-member-id">{{ member.userID }}</text>
            </view>
          </view>
        </scroll-view>
      </view>
    </view>
    <OrdinaryPacketDialog v-if="ordinaryDialog" :key="ordinaryDialog.packetId || 'send'" v-bind="ordinaryDialog"
      @close="ordinaryDialog=null" />
  </view>
</template>

<script setup>
import { ref, computed, nextTick, onMounted, onUnmounted, watch } from 'vue'
import OrdinaryPacketCard from '@/components/OrdinaryPacketCard.vue'
import OrdinaryPacketDialog from '@/components/OrdinaryPacketDialog.vue'
import { ordinaryPacketCard } from '@/api/ordinaryPackets.js'
import { onLoad, onShow, onHide, onUnload } from '@dcloudio/uni-app'
import { storeToRefs } from 'pinia'
import {
  markConversationMessageAsRead,
  createTextMessage,
  createTextAtMessage,
  getAtAllTag,
  createImageMessage,
  createSoundMessage,
  createVideoMessage,
  createFileMessage,
  createQuoteMessage,
  createForwardMessage,
  createCustomMessage,
  sendMessage as sdkSendMessage,
  revokeMessage,
  deleteMessage,
  getGroupMemberList,
  getOneConversation,
  getLoginUserIDSync,
  isIMSessionReady,
  recoverIMConnection,
} from '@/composables/useIMSDK.js'
import { useConversationStore } from '../../../store/conversation.js'
import { useMessageStore } from '../../../store/message.js'
import { useUserStore } from '../../../store/user.js'
import { useCallStore } from '../../../store/call.js'
import { useContactStore } from '../../../store/contact.js'
import NavBar from '../../../components/NavBar/index.vue'
import MyAvatar from '../../../components/MyAvatar/index.vue'
import OfficialBadge from '../../../components/OfficialBadge/index.vue'
import AttachmentUploadProgress from '../../../components/AttachmentUploadProgress.vue'
import VideoMessagePreview from '../../../components/VideoMessagePreview.vue'
import { isOfficialCustomerService } from '../../../utils/storage.js'
import { accessErrorMessage, localCallAccessDenied } from '../../../utils/accessError.js'
import { MessageType, SessionType } from '../../../config/constants.js'
import { stickerList, createStickerPayload, getStickerByID } from '../../../config/stickers.js'
import { getGroupMessageReadStatus } from '../../../api/openim.js'
import {
  formatMessageTime,
  shouldShowTime,
  parseMessageByType,
  revokeNoticeText,
  getCustomMessageData,
  isCallRecordCustomMessage,
  isStickerCustomMessage,
  isMeetingInviteMessage,
  isLiveInviteMessage,
  isLegacyMinePacket,
} from '../../../utils/imCommon.js'
import { getAuthSessionID, getIMUserID } from '../../../utils/storage.js'
import { getUserInfo, submitReport } from '../../../api/user.js'
import { addFavorite } from '../../../api/favorite.js'
import config from '../../../config/index.js'
import {
  cacheLocalAttachment,
  cacheRemoteAttachment,
  isRemoteAttachmentURL,
} from '../../../utils/attachmentCache.js'
import { unwrapIMData } from '../../../utils/imResponse.js'
import { describeIMError, logIMError } from '../../../utils/imError.js'
import { groupAccessMessage, isIMPermissionError } from '../../../utils/groupAccess.js'
// #ifdef APP-PLUS
import { createNativeVideoSnapshot, pickNativeFile } from '../../../utils/nativeFilePicker.js'
// #endif

const conversationStore = useConversationStore()
const messageStore = useMessageStore()
const userStore = useUserStore()
const callStore = useCallStore()
const contactStore = useContactStore()
const { currentConversation } = storeToRefs(conversationStore)
const ordinaryDialog = ref(null)
function openOrdinaryPacket(packetId) { ordinaryDialog.value = { packetId } }
function sendOrdinary() {
  showActionBar.value = false
  ordinaryDialog.value = isGroup.value ? { groupId: currentConversation.value.groupID }
    : { recipientId: currentConversation.value.userID }
}
watch(() => currentConversation.value?.conversationID, () => { ordinaryDialog.value = null })
const { historyMessageList, hasMoreMessage, historyLoadStatus, historyLoadError } = storeToRefs(messageStore)
const MESSAGE_RENDER_WINDOW = 160
const renderWindowStart = ref(0)
const sendFailureText = ref('')
let historyRecoveryAttempted = false
let videoPreviewOpening = false
let videoPreviewActive = false
let videoPreviewGeneration = 0
let videoPreviewDisposed = false
let videoPreviewVisible = true
let videoPreviewLoading = 0
const validMessageList = computed(() => (
  historyMessageList.value.filter((message) => message && typeof message === 'object' && !Array.isArray(message)
    && !isMeetingInviteMessage(message) && !isLiveInviteMessage(message) && !isLegacyMinePacket(message))
))
const renderMessageList = computed(() => (
  validMessageList.value.slice(renderWindowStart.value, renderWindowStart.value + MESSAGE_RENDER_WINDOW)
))

const COMPOSER_MIN_HEIGHT = 22
const COMPOSER_MAX_HEIGHT = 88
const inputText = ref('')
const composerHeight = ref(COMPOSER_MIN_HEIGHT)
const showActionBar = ref(false)
const showEmoji = ref(false)
const emojiPanelMode = ref('emoji')
const loading = ref(false)
const scrollToId = ref('')
const scrollWithAnimation = ref(false)
const isNearBottom = ref(true)
const initialPositioned = ref(false)
const pastingImage = ref(false)
const unavailableImageIDs = ref(new Set())
const cachedAttachmentPaths = ref({})

// A scroll gesture can still emit a platform longpress event when the
// finger starts on a message bubble. Track the movement ourselves so only a
// stationary press can open the message action sheet.
const MESSAGE_LONGPRESS_MOVE_THRESHOLD = 12
const messageGesture = {
  key: '',
  startX: 0,
  startY: 0,
  moved: false,
  active: false,
}
function resetMessageGesture() {
  messageGesture.key = ''
  messageGesture.startX = 0
  messageGesture.startY = 0
  messageGesture.moved = false
  messageGesture.active = false
}
const attachmentRetrySources = new Map()
let fileOpenInProgress = false
const myUserID = ref('')
const quotedMessage = ref(null)
const voiceMode = ref(false)
const voiceRecordState = ref('idle') // idle | requesting | recording | sending | error
const voiceCancelPending = ref(false)
const voiceRecordError = ref('')
const recordingSeconds = ref(0)
const voicePlayback = ref({
  messageID: '',
  state: 'idle',
  progress: 0,
  currentTime: 0,
  duration: 0,
  error: '',
})
const showMentionPicker = ref(false)
const mentionLoading = ref(false)
const mentionKeyword = ref('')
const mentionMembers = ref([])
const mentionedUsers = ref([])
const headerPresence = ref(null)
const composerFocused = ref(false)
const keyboardHeight = ref(0)
const listTouchStartY = ref(0)

let mediaRecorder = null
let mediaStream = null
let recordingChunks = []
let recordingStartedAt = 0
const IMAGE_MAX_BYTES = 20 * 1024 * 1024
const ATTACHMENT_MAX_BYTES = 90 * 1024 * 1024
// #ifndef H5
let nativeRecorderManager = null
let nativeRecorderReady = false
// #endif
let recordingTimer = null
let messageScrollTimer = null
let pendingMessageScroll = null
let discardRecording = false
let recordingGestureActive = false
let recordingRequestId = 0
let nativePermissionPending = false
let nativeStopAfterPermission = false
let voiceGestureStartY = 0
let lastVoiceTouchAt = 0
let voiceAudioContext = null
let voicePlaybackRequestID = 0
const VOICE_CANCEL_DISTANCE = 72

const emojiList = [
  '😀','😁','😂','🤣','😃','😄','😅','😆','😉','😊',
  '😋','😎','😍','😘','🥰','😗','😙','😚','🙂','🤗',
  '🤩','🤔','🤨','😐','😑','😶','🙄','😏','😣','😥',
  '😮','🤐','😯','😪','😫','🥱','😴','😌','😛','😜',
  '😝','🤤','😒','😓','😔','😕','🙃','🤑','😲','🥳',
  '👍','👎','👊','✊','🤛','🤜','👏','🙌','👐','🤝',
  '❤️','🧡','💛','💚','💙','💜','🖤','💔','💯','💢',
]

const chatTitle = computed(() => {
  if (isCurrentOfficialService.value) return 'LINKX 官方客服'
  return currentConversation.value?.showName || '聊天'
})

const isCurrentOfficialService = computed(() => {
  const conversation = currentConversation.value
  return conversation?.conversationType === SessionType.Single && isOfficialCustomerService(conversation.userID)
})

const canStartCall = computed(() => {
  const conversation = currentConversation.value
  if (!conversation?.userID || conversation.conversationType !== SessionType.Single) return false
  return !localCallAccessDenied(conversation.userID, {
    friendList: contactStore.friendList,
    blackList: contactStore.blackList,
    official: isOfficialCustomerService(conversation.userID),
  })
})

const isGroup = computed(() => {
  return currentConversation.value?.conversationType === SessionType.Group
})

const groupAccessStatus = computed(() => isGroup.value
  ? conversationStore.groupAccessState(currentConversation.value?.groupID)
  : 'member')
const groupReadOnlyText = computed(() => groupAccessMessage(groupAccessStatus.value))

watch(groupReadOnlyText, (message) => {
  if (!message) return
  showEmoji.value = false
  showActionBar.value = false
  showMentionPicker.value = false
  composerFocused.value = false
  uni.hideKeyboard?.()
  resetVoiceRecorder()
})

async function ensureGroupSendAllowed(conversation = currentConversation.value) {
  if (Number(conversation?.conversationType) !== SessionType.Group) return true
  const userID = getLoginUserIDSync()
  const conversationID = currentConversation.value?.conversationID
  const groupID = conversation?.groupID
  let status = conversationStore.groupAccessState(groupID)
  if (['unknown', 'checking', 'unavailable'].includes(status)) {
    status = await conversationStore.getCurrentMemberInGroup(groupID)
  }
  if (userID !== getLoginUserIDSync() || conversationID !== currentConversation.value?.conversationID) return false
  const message = groupAccessMessage(status)
  if (!message) return true
  sendFailureText.value = message
  uni.showToast({ title: message, icon: 'none', duration: 2500 })
  return false
}

function messageFailureText(message) {
  if (isGroup.value && groupReadOnlyText.value) return groupReadOnlyText.value
  if (isIMPermissionError({ message: message?.failureReason })) return '暂时无法发送此消息，请检查聊天权限'
  return message?.failureReason || '发送失败，点击重发'
}

const groupAnnouncement = computed(() => (
  isGroup.value ? String(conversationStore.currentGroup?.notification || '').trim() : ''
))

function showGroupAnnouncement() {
  if (!groupAnnouncement.value) return
  uni.showModal({
    title: '群公告',
    content: groupAnnouncement.value,
    showCancel: false,
    confirmText: '知道了',
  })
}

const showPresencePulse = computed(() => (
  !isGroup.value
  && !isCurrentOfficialService.value
  && headerPresence.value?.visible
  && headerPresence.value?.is_online
))

const chatPresenceText = computed(() => {
  if (isCurrentOfficialService.value) return '官方服务'
  if (isGroup.value) {
    const memberCount = Number(conversationStore.currentGroup?.memberCount || 0)
    return memberCount > 0 ? `${memberCount} 人群聊` : '群聊'
  }
  if (!headerPresence.value?.visible) return '端到端加密'
  return headerPresence.value.is_online ? '在线 · 端到端加密' : '离线 · 端到端加密'
})

const isGroupManager = computed(() => {
  if (!isGroup.value) return false
  const member = conversationStore.currentMemberInGroup
  const currentGroupID = currentConversation.value?.groupID
  if (!member || !currentGroupID || member.groupID !== currentGroupID) return false
  return Number(member.roleLevel || 0) >= 60
})

const filteredMentionMembers = computed(() => {
  const keyword = mentionKeyword.value.trim().toLowerCase()
  if (!keyword) return mentionMembers.value
  return mentionMembers.value.filter((member) => {
    const name = String(member.nickname || '').toLowerCase()
    const userID = String(member.userID || '').toLowerCase()
    return name.includes(keyword) || userID.includes(keyword)
  })
})

async function startCall(type) {
  const conversation = currentConversation.value
  if (!conversation?.userID || conversation.conversationType !== SessionType.Single) return
  if (isCurrentOfficialService.value) {
    uni.showToast({ title: '官方客服仅支持文字与图片咨询', icon: 'none' })
    return
  }
  try {
    await callStore.startOutgoing({
      userID: conversation.userID,
      nickname: conversation.showName || conversation.userID,
      faceURL: conversation.faceURL || '',
      returnConversation: conversation,
    }, type)
  } catch (error) {
    const message = accessErrorMessage(error) || error?.message
    if (message) uni.showToast({ title: message, icon: 'none' })
  }
}

const isGroupMuted = computed(() => {
  if (!isGroup.value) return false
  // status 3 = 全员禁言
  if (conversationStore.currentGroup?.status !== 3) return false
  // 管理员和群主不受禁言限制
  const role = conversationStore.currentMemberInGroup?.roleLevel || 0
  return role < 60
})

onLoad(async () => {
  try {
    myUserID.value = getIMUserID()
    await Promise.allSettled([loadCurrentGroupContext(), loadHeaderPresence(), loadHistory()])
  } catch {
    loading.value = false
    messageStore.setHistoryLoadError('聊天页面初始化失败，请返回后重试')
  }
})

async function loadHeaderPresence() {
  const conversation = currentConversation.value
  headerPresence.value = null
  if (!conversation?.userID || conversation.conversationType !== SessionType.Single) return
  try {
    const response = await getUserInfo(conversation.userID)
    headerPresence.value = response?.data?.presence || null
  } catch {
  }
}

onMounted(() => {
  if (typeof document !== 'undefined') {
    document.addEventListener('paste', handleClipboardPaste)
  }
  uni.$on('linkx:locate-message', handleLocateMessage)
  uni.onKeyboardHeightChange?.(handleKeyboardHeightChange)
})

onUnmounted(() => {
  if (typeof document !== 'undefined') {
    document.removeEventListener('paste', handleClipboardPaste)
  }
  uni.$off('linkx:locate-message', handleLocateMessage)
  uni.offKeyboardHeightChange?.(handleKeyboardHeightChange)
  cleanupVoicePlayback()
  cachedAttachmentPaths.value = {}
  resetMessageGesture()
  if (messageScrollTimer) clearTimeout(messageScrollTimer)
  messageScrollTimer = null
  pendingMessageScroll = null
})

async function loadCurrentGroupContext() {
  const groupID = currentConversation.value?.groupID
  if (!groupID || currentConversation.value?.conversationType !== SessionType.Group) return
  await Promise.allSettled([
    conversationStore.getCurrentGroup(groupID),
    conversationStore.getCurrentMemberInGroup(groupID),
  ])
}

onShow(() => {
  videoPreviewVisible = true
  resetVideoPreviewNavigation()
  conversationStore.setChatViewActive(true)
  void loadCurrentGroupContext()
})

onHide(() => {
  videoPreviewVisible = false
  // An opened preview intentionally hides this chat. Other navigation must
  // invalidate an unfinished cache/download so it cannot open a late route.
  if (!videoPreviewActive) resetVideoPreviewNavigation()
  conversationStore.setChatViewActive(false)
})

onUnload(() => {
  videoPreviewVisible = false
  resetVideoPreviewNavigation(true)
  conversationStore.setChatViewActive(false)
  resetVoiceRecorder()
  cleanupVoicePlayback()
  cachedAttachmentPaths.value = {}
  resetMessageGesture()
  // 标记已读
  if (currentConversation.value) {
    try {
      markConversationMessageAsRead(currentConversation.value.conversationID)
    } catch (e) {}
  }
  // Keep the conversation snapshot while a call page is being popped. The
  // call store may need it to restore the chat after a transient IM reconnect.
  messageStore.resetMessageState()
})

async function loadHistory(retryCount = 0) {
  if (!currentConversation.value) return
  loading.value = true
  const data = await messageStore.getHistoryMessageList({
    conversationID: currentConversation.value.conversationID,
    count: 20,
  })
  renderWindowStart.value = Math.max(0, validMessageList.value.length - MESSAGE_RENDER_WINDOW)

  if (historyLoadStatus.value === 'error') {
    loading.value = false
    if (!historyRecoveryAttempted) {
      historyRecoveryAttempted = true
      try {
        await recoverIMConnection({ resetSession: true })
        await loadHistory()
        return
      } catch (error) {
        logIMError('history-recovery', error, {
          conversationID: currentConversation.value?.conversationID || '',
        })
      }
    }
    initialPositioned.value = true
    return
  }

  const msgList = data?.messageList || []
  await warmHistoricalVideoCache(msgList)
  loading.value = false
  if (msgList.length === 0 && historyMessageList.value.length === 0 && retryCount < 3) {
    setTimeout(() => {
      loadHistory(retryCount + 1)
    }, 1000)
    return
  }

  const conversation = currentConversation.value
  const hasMessageEvidence = Boolean(
    conversation?.latestMsg
    || conversation?.latestMsgSendTime
    || Number(conversation?.unreadCount || 0) > 0,
  )
  if (msgList.length === 0 && historyMessageList.value.length === 0 && hasMessageEvidence) {
    if (!historyRecoveryAttempted) {
      historyRecoveryAttempted = true
      try {
        await recoverIMConnection({ resetSession: true })
        await loadHistory()
        return
      } catch (error) {
        const diagnostic = logIMError('history-empty-recovery', error, {
          conversationID: conversation?.conversationID || '',
        })
        messageStore.setHistoryLoadError(`消息同步未完成：${diagnostic.userMessage}`)
        initialPositioned.value = true
        return
      }
    }
    const diagnostic = describeIMError(
      new Error(isIMSessionReady() ? '消息历史返回空结果' : 'IM session not ready'),
      '会话消息暂时不可用',
    )
    logIMError('history-empty', new Error(diagnostic.raw || diagnostic.userMessage), {
      conversationID: conversation?.conversationID || '',
      hasMessageEvidence,
    })
    messageStore.setHistoryLoadError(`消息同步未完成：${diagnostic.userMessage}`)
    initialPositioned.value = true
    return
  }

  scrollToBottom(false)
  setTimeout(() => {
    initialPositioned.value = true
  }, 520)
  // Message bubbles (notably images/voice cards) may settle their height
  // after the first render. Re-apply the initial bottom anchor once layout
  // has stabilised, before user scrolling is enabled by initialPositioned.
  setTimeout(() => {
    if (!initialPositioned.value && historyLoadStatus.value === 'ready' && !loading.value) {
      scrollToBottom(false)
    }
  }, 420)
  await markCurrentConversationRead()
}

async function retryHistory() {
  if (!currentConversation.value || historyLoadStatus.value === 'loading') return
  historyRecoveryAttempted = false
  initialPositioned.value = false
  await loadHistory()
}

function goConversationList() {
  uni.switchTab({
    url: '/pages/conversation/list/index',
    success: () => {
      // #ifdef APP-PLUS
      setTimeout(() => {
        try {
          if (typeof uni.showTabBar === 'function') uni.showTabBar({ animation: false })
        } catch {}
      }, 80)
      // #endif
    },
  })
}

async function markCurrentConversationRead() {
  const conversationID = currentConversation.value?.conversationID
  if (!conversationID) return
  try {
    await markConversationMessageAsRead(conversationID)
    conversationStore.markConversationReadLocally(conversationID)
  } catch (error) {
    const message = error?.errMsg || error?.message || ''
    if (!message.includes('hasReadSeq equal max')) {
    }
  }
}

async function loadMore() {
  if (!hasMoreMessage.value || loading.value) return
  const firstMsg = renderMessageList.value[0]
  if (!firstMsg) return
  const anchor = firstMsg
  loading.value = true
  const data = await messageStore.getHistoryMessageList({
    conversationID: currentConversation.value.conversationID,
    startClientMsgID: firstMsg.clientMsgID,
    count: 20,
  })
  await warmHistoricalVideoCache(data?.messageList || [])
  loading.value = false
  renderWindowStart.value = 0
  keepMessageAnchor(anchor)
}

function keepMessageAnchor(message) {
  const identity = message?.clientMsgID || message?.serverMsgID
  if (!identity) return
  nextTick(() => {
    scrollWithAnimation.value = false
    scrollToId.value = ''
    setTimeout(() => {
      scrollToId.value = `msg-${identity}`
      setTimeout(() => { scrollWithAnimation.value = true }, 120)
    }, 0)
  })
}

function handleMessageScroll(event) {
  if (messageGesture.active) messageGesture.moved = true
  pendingMessageScroll = {
    detail: event?.detail || {},
    viewportHeight: Number(event?.target?.clientHeight || event?.currentTarget?.clientHeight || 0),
  }
  if (messageScrollTimer) return
  messageScrollTimer = setTimeout(() => {
    messageScrollTimer = null
    const snapshot = pendingMessageScroll
    pendingMessageScroll = null
    if (snapshot) updateMessageScrollState(snapshot.detail, snapshot.viewportHeight)
  }, 16)
}

function updateMessageScrollState(detail, viewportHeight) {
  const scrollTop = Number(detail.scrollTop || 0)
  const scrollHeight = Number(detail.scrollHeight || 0)
  if (scrollHeight > 0 && viewportHeight > 0) {
    isNearBottom.value = scrollHeight - scrollTop - viewportHeight < 160
  }
}

function shiftRenderWindow(direction) {
  const current = renderWindowStart.value
  const anchor = direction < 0
    ? renderMessageList.value[0]
    : renderMessageList.value[renderMessageList.value.length - 1]
  const next = direction < 0
    ? Math.max(0, current - Math.floor(MESSAGE_RENDER_WINDOW / 2))
    : Math.min(Math.max(0, validMessageList.value.length - MESSAGE_RENDER_WINDOW), current + Math.floor(MESSAGE_RENDER_WINDOW / 2))
  if (next === current) return false
  renderWindowStart.value = next
  keepMessageAnchor(anchor)
  return true
}

function messageGestureKey(msg) {
  return String(msg?.clientMsgID || msg?.serverMsgID || '')
}

function firstTouch(event) {
  return event?.touches?.[0] || event?.changedTouches?.[0] || event?.detail?.touches?.[0] || null
}

function touchCoordinate(touch, axis) {
  const value = touch?.[axis]
  return Number.isFinite(Number(value)) ? Number(value) : 0
}

function beginMessageGesture(msg, event) {
  const touch = firstTouch(event)
  if (!touch) return
  messageGesture.key = messageGestureKey(msg)
  messageGesture.startX = touchCoordinate(touch, 'clientX') || touchCoordinate(touch, 'pageX')
  messageGesture.startY = touchCoordinate(touch, 'clientY') || touchCoordinate(touch, 'pageY')
  messageGesture.moved = false
  messageGesture.active = true
}

function moveMessageGesture(msg, event) {
  if (!messageGesture.active || messageGesture.key !== messageGestureKey(msg)) return
  const touch = firstTouch(event)
  if (!touch) return
  const x = touchCoordinate(touch, 'clientX') || touchCoordinate(touch, 'pageX')
  const y = touchCoordinate(touch, 'clientY') || touchCoordinate(touch, 'pageY')
  const distance = Math.hypot(x - messageGesture.startX, y - messageGesture.startY)
  if (distance > MESSAGE_LONGPRESS_MOVE_THRESHOLD) messageGesture.moved = true
}

function endMessageGesture(msg) {
  if (messageGesture.key === messageGestureKey(msg)) messageGesture.active = false
}

function cancelMessageGesture(msg) {
  if (messageGesture.key === messageGestureKey(msg)) {
    messageGesture.moved = true
    messageGesture.active = false
  }
}

function handleScrollTop() {
  isNearBottom.value = false
  if (shiftRenderWindow(-1)) return
  if (initialPositioned.value) loadMore()
}

function handleReachedBottom() {
  if (shiftRenderWindow(1)) return
  isNearBottom.value = true
}

function scrollToBottom(animated = true) {
  scrollWithAnimation.value = animated
  nextTick(() => {
    scrollToId.value = ''
    setTimeout(() => {
      scrollToId.value = 'msg-bottom'
      isNearBottom.value = true
      if (!animated) {
        setTimeout(() => {
          scrollWithAnimation.value = true
        }, 180)
      }
    }, animated ? 50 : 0)
  })
}

watch(
  () => historyMessageList.value.length,
  (currentLength, previousLength) => {
    warmVisibleAttachmentCache(renderMessageList.value)
    if (!initialPositioned.value || currentLength <= previousLength || loading.value) return
    if (isNearBottom.value) {
      renderWindowStart.value = Math.max(0, validMessageList.value.length - MESSAGE_RENDER_WINDOW)
      scrollToBottom(true)
    }
  },
  { immediate: true },
)

watch(isCurrentOfficialService, (official) => {
  if (!official) return
  if (voiceRecordState.value === 'recording' || voiceRecordState.value === 'requesting') {
    cancelVoiceGesture()
  }
  voiceMode.value = false
})

function isSelf(msg) {
  const result = msg.sendID === getLoginUserIDSync()
  return result
}

function showTime(index) {
  if (index === 0) return true
  return shouldShowTime(renderMessageList.value[index - 1], renderMessageList.value[index])
}

function formatMsgTime(ts) {
  return formatMessageTime(ts)
}

function isNotificationMsg(msg) {
  return msg.contentType > 1000
}

function getNotificationText(msg) {
  try {
    const detail = JSON.parse(msg.notificationElem?.detail || '{}')
    if (detail.defaultTips) return detail.defaultTips
    const revoke = revokeNoticeText(detail, msg.contentType, getLoginUserIDSync())
    if (revoke) return revoke

    // 根据 contentType 生成中文提示
    const opUser = detail.opUser?.nickname || detail.opUser?.userID || ''
    switch (msg.contentType) {
      case 1501:
        return `${opUser} 创建了群聊`
      case 1502:
        return `${opUser} 修改了群信息`
      case 1504:
        return `${detail.quitUser?.nickname || ''} 退出了群聊`
      case 1507: {
        const newOwner = detail.newGroupOwner?.nickname || detail.newGroupOwner?.userID || ''
        return `${opUser} 将群主转让给了 ${newOwner}`
      }
      case 1508: {
        const kicked = (detail.kickedUserList || []).map(u => u.nickname || u.userID).join('、')
        return `${opUser} 将 ${kicked} 移出了群聊`
      }
      case 1509: {
        const invited = (detail.invitedUserList || []).map(u => u.nickname || u.userID).join('、')
        return `${opUser} 邀请了 ${invited} 加入群聊`
      }
      case 1510: {
        const enter = detail.entrantUser?.nickname || ''
        return `${enter} 加入了群聊`
      }
      case 1511:
        return `${opUser} 解散了群聊`
      case 1512: {
        const muted = detail.mutedUser?.nickname || ''
        return `${opUser} 禁言了 ${muted}`
      }
      case 1513: {
        const unmuted = detail.mutedUser?.nickname || ''
        return `${opUser} 取消禁言了 ${unmuted}`
      }
      case 1514:
        return `${opUser} 开启了全员禁言`
      case 1515:
        return `${opUser} 关闭了全员禁言`
      case 1519:
        return `${opUser} 修改了群公告`
      default:
        return '系统通知'
    }
  } catch {
    return '系统通知'
  }
}

function callRecordData(msg) {
  return getCustomMessageData(msg)
}

function isCallRecordMessage(msg) {
  return isCallRecordCustomMessage(msg)
}

function callRecordTitle(msg) {
  return callRecordData(msg).callType === 'c100' ? '视频通话' : '语音通话'
}

async function redialCall(msg) {
  if (!isCallRecordMessage(msg)) return
  const type = callRecordData(msg).callType === 'c100' ? 'c100' : 'c101'
  await startCall(type)
}

function callRecordResult(msg) {
  const data = callRecordData(msg)
  const duration = Math.max(0, Number(data.duration) || 0)
  if (duration > 0) {
    const minutes = Math.floor(duration / 60)
    const seconds = String(duration % 60).padStart(2, '0')
    return `通话时长 ${minutes}:${seconds}`
  }
  const self = msg.sendID === getLoginUserIDSync()
  const labels = {
    reject: self ? '已拒绝' : '对方已拒绝',
    cancel: self ? '已取消' : '对方已取消',
    busy: self ? '已忙线拒接' : '对方忙线中',
    no_reply: self ? '无人接听' : '未接来电',
    connection_lost: '网络中断',
    hangup: '通话已结束',
  }
  return labels[data.result] || '通话已结束'
}

// === 发送消息 ===

async function sendText() {
  const text = inputText.value.trim()
  if (!text) return
  if (!await ensureGroupSendAllowed()) return
  const activeMentions = isGroup.value
    ? mentionedUsers.value.filter((user) => text.includes(`@${user.groupNickname}`))
    : []
  const quote = quotedMessage.value
  inputText.value = ''
  resetComposerHeight()
  showEmoji.value = false

  try {
    const message = activeMentions.length > 0
      ? await createTextAtMessage({
          text,
          atUserIDList: activeMentions.map((user) => user.atUserID),
          atUsersInfo: activeMentions
            .filter((user) => !user.isAll)
            .map(({ atUserID, groupNickname }) => ({ atUserID, groupNickname })),
          ...(quote ? { message: quote } : {}),
        })
      : quote
        ? await createQuoteMessage(text, quote)
        : await createTextMessage(text)
    quotedMessage.value = null
    mentionedUsers.value = []
    const sent = await sendMessage(message)
    if (!sent && sendFailureText.value) {
      uni.showToast({ title: sendFailureText.value, icon: 'none', duration: 3200 })
    }
  } catch (e) {
    const diagnostic = logIMError('create-message', e)
    sendFailureText.value = diagnostic.userMessage
    uni.showToast({ title: diagnostic.userMessage, icon: 'none', duration: 3200 })
  }
}

async function sendMessage(message, appendToList = true) {
  let msg = typeof message === 'string' ? JSON.parse(message) : message
  sendFailureText.value = ''
  const sendConversation = currentConversation.value ? { ...currentConversation.value } : null
  const sendUserID = getLoginUserIDSync()
  if (!await ensureGroupSendAllowed(sendConversation)) {
    if (!appendToList) messageStore.updateOneMessage(msg.clientMsgID, { status: 3, failureReason: sendFailureText.value })
    return false
  }
  if (sendUserID !== getLoginUserIDSync() || sendConversation?.conversationID !== currentConversation.value?.conversationID) return false

  if (isCurrentOfficialService.value && msg?.contentType === MessageType.Sound) {
    uni.showToast({ title: '官方客服不接收语音消息', icon: 'none' })
    return false
  }

  if (appendToList) {
    messageStore.pushNewMessage(isResourceMessage(msg)
      ? {
          ...msg,
          status: 1,
          uploadProgress: 0,
          localMediaPath: resourceLocalPath(msg),
        }
      : msg)
  }
  scrollToBottom(true)

  try {
    if (!isIMSessionReady()) {
      await recoverIMConnection({ resetSession: true })
      if (!isIMSessionReady()) {
        const error = new Error('IM session not ready')
        error.code = 'IM_SESSION_NOT_READY'
        throw error
      }
    }
    const conv = await resolveSendConversation(sendConversation)
    if (sendUserID !== getLoginUserIDSync() || sendConversation?.conversationID !== currentConversation.value?.conversationID) {
      throw new Error('聊天已切换，请返回后重试')
    }
    if (!await ensureGroupSendAllowed(conv)) {
      if (sendUserID === getLoginUserIDSync() && sendConversation?.conversationID === currentConversation.value?.conversationID) {
        messageStore.updateOneMessage(msg.clientMsgID, { status: 3, failureReason: sendFailureText.value })
      }
      return false
    }
    if (sendUserID !== getLoginUserIDSync() || sendConversation?.conversationID !== currentConversation.value?.conversationID) return false

    const params = {
      recvID: Number(conv.conversationType) === SessionType.Single ? conv.userID : '',
      groupID: Number(conv.conversationType) === SessionType.Group ? conv.groupID : '',
      message: msg,
      offlinePushInfo: {
        title: '新消息',
        desc: '',
        iOSPushSound: 'linkx-message.wav',
        ex: JSON.stringify({
          conversationID: conv.conversationID,
          conversationType: conv.conversationType,
          userID: conv.userID || '',
          groupID: conv.groupID || '',
        }),
      }
    }

    const sent = await sendAttachmentWithWarmupRetry(params, msg)
    const res = sent.result
    msg = sent.message
    const sentMsg = typeof res === 'string' ? JSON.parse(res) : res
    const attachmentSource = attachmentRetrySources.get(msg.clientMsgID)
    messageStore.updateOneMessage(msg.clientMsgID, { ...sentMsg, status: 2, uploadProgress: 100 })
    persistSentAttachment(msg, sentMsg, attachmentSource)
    releaseAttachmentSource(msg.clientMsgID)

    // 发送成功后，确保会话在列表中
    const hasConv = conversationStore.conversationList.some(c => c.conversationID === conv.conversationID)
    if (!hasConv) {
      // 重新拉取会话列表，确保新会话被添加
      await conversationStore.getConversationList(0, true)
    }
    return true
  } catch (error) {
    msg = error?.attachmentMessage || msg
    if (sendUserID !== getLoginUserIDSync() || sendConversation?.conversationID !== currentConversation.value?.conversationID) return false
    const diagnostic = logIMError('send', error, {
      conversationID: currentConversation.value?.conversationID || '',
      conversationType: currentConversation.value?.conversationType || '',
      clientMsgID: msg?.clientMsgID || '',
    })
    if (diagnostic.category === 'network') {
      // Do not resend automatically: a timed-out send may already have been
      // accepted by the server. Recover in the background and let the user
      // retry the exact failed bubble explicitly.
      void recoverIMConnection({ resetSession: true }).catch((recoveryError) => {
        logIMError('send-recovery', recoveryError, {
          conversationID: currentConversation.value?.conversationID || '',
        })
      })
    }
    let userMessage = diagnostic.userMessage
    if (Number(sendConversation?.conversationType) === SessionType.Group && isIMPermissionError(error)
      && sendUserID === getLoginUserIDSync() && sendConversation?.conversationID === currentConversation.value?.conversationID) {
      const status = await conversationStore.getCurrentMemberInGroup(sendConversation.groupID)
      userMessage = groupAccessMessage(status) || '暂时无法发送此消息，请检查群聊权限'
    }
    if (sendUserID !== getLoginUserIDSync() || sendConversation?.conversationID !== currentConversation.value?.conversationID) return false
    sendFailureText.value = userMessage
    messageStore.updateOneMessage(msg.clientMsgID, {
      status: 3,
      failureReason: userMessage,
      failureDetail: diagnostic.detail,
    })
    return false
  }
}

async function resolveSendConversation(conversation) {
  const snapshot = conversation ? { ...conversation } : null
  if (!snapshot) throw new Error('会话已失效，请返回消息列表后重新进入')

  const single = Number(snapshot.conversationType) === SessionType.Single
  const sourceID = single ? snapshot.userID : snapshot.groupID
  if (!sourceID) throw new Error(single ? '私聊接收人无效' : '群聊接收群组无效')

  try {
    const response = await getOneConversation({
      sourceID,
      sessionType: snapshot.conversationType,
    })
    const refreshed = unwrapIMData(response)
    if (refreshed && typeof refreshed === 'object' && !Array.isArray(refreshed)) {
      const refreshedType = Number(refreshed.conversationType ?? refreshed.sessionType ?? snapshot.conversationType)
      return {
        ...snapshot,
        ...refreshed,
        conversationType: Number.isFinite(refreshedType) ? refreshedType : snapshot.conversationType,
        userID: refreshed.userID || snapshot.userID || '',
        groupID: refreshed.groupID || snapshot.groupID || '',
      }
    }
  } catch {
    // A new private conversation may not be queryable until its first message
    // exists. The optional preflight must not block a valid outgoing target.
  }
  return snapshot
}

function isRetryableAttachmentSendError(error) {
  if (isIMPermissionError(error)) return false
  const code = String(error?.errCode ?? error?.code ?? '').toLowerCase()
  const message = String(error?.errMsg || error?.message || '').toLowerCase()
  const detail = `${code} ${message}`
  if (/token|unauth|forbidden|permission|kicked|blacklist|not.?friend|not.?member/.test(detail)) return false
  // A timeout can mean the server accepted the message while the response was
  // lost. Retrying it with a new clientMsgID could create a duplicate.
  if (/timeout|timed out|network|socket|connection/.test(detail)) return false
  return true
}

async function sendAttachmentWithWarmupRetry(params, message) {
  try {
    return { result: await sdkSendMessage(params), message }
  } catch (error) {
    logFirstAttachmentFailure(error)
    const source = attachmentRetrySources.get(message?.clientMsgID)
    if (!isResourceMessage(message) || !source || !isRetryableAttachmentSendError(error)) throw error
    if (params.groupID && conversationStore.groupAccessState(params.groupID) !== 'member') throw error

    const previousClientMsgID = message.clientMsgID
    const rebuilt = await rebuildAttachmentMessage(source)
    attachmentRetrySources.delete(previousClientMsgID)
    rememberAttachmentSource(rebuilt, source)
    messageStore.updateOneMessage(previousClientMsgID, {
      ...rebuilt,
      status: 1,
      uploadProgress: 0,
      localMediaPath: resourceLocalPath(rebuilt),
    })
    const retry = { ...params, message: rebuilt }
    try {
      if (params.groupID && conversationStore.groupAccessState(params.groupID) !== 'member') throw error
      return { result: await sdkSendMessage(retry), message: rebuilt }
    } catch (retryError) {
      const failure = retryError instanceof Error ? retryError : new Error(String(retryError || '附件发送失败'))
      failure.attachmentMessage = rebuilt
      throw failure
    }
  }
}

function logFirstAttachmentFailure(error) {
  const { category, code } = describeIMError(error)
  // SDK errors may contain signed URLs, tokens or file metadata. The first
  // attempt can be hidden by a successful warm-up retry, so retain only an
  // allowlisted classification and numeric code, never the original object.
  logIMError('attachment-first-send', {
    errCode: /^-?\d{1,10}$/.test(code) ? code : '',
    message: category,
  })
}

async function chooseImage() {
  showActionBar.value = false
  uni.chooseImage({
    count: 1,
    sizeType: ['compressed'],
    sourceType: ['album'],
    success: async (res) => {
      const selected = res.tempFiles?.[0]
      const path = res.tempFilePaths?.[0] || selected?.path || ''
      try {
        if (!path) throw new Error('未取得图片文件路径')
        if (Number(selected?.size || 0) > IMAGE_MAX_BYTES) {
          uni.showToast({ title: '单张图片不能超过20MB', icon: 'none' })
          return
        }
        const metadata = {
          file: browserFileFrom(selected),
          name: selected?.name,
          type: selected?.type,
        }
        const message = await createImageMessage(path, metadata)
        rememberAttachmentSource(message, { kind: 'image', path, metadata })
        await sendMessage(message)
      } catch (e) {
        uni.showToast({ title: '发送失败', icon: 'none' })
      }
    },
  })
}

async function takePhoto() {
  showActionBar.value = false
  uni.chooseImage({
    count: 1,
    sizeType: ['compressed'],
    sourceType: ['camera'],
    success: async (res) => {
      const selected = res.tempFiles?.[0]
      const path = res.tempFilePaths?.[0] || selected?.path || ''
      try {
        if (!path) throw new Error('未取得拍照文件路径')
        if (Number(selected?.size || 0) > IMAGE_MAX_BYTES) {
          uni.showToast({ title: '单张图片不能超过20MB', icon: 'none' })
          return
        }
        const metadata = {
          file: browserFileFrom(selected),
          name: selected?.name,
          type: selected?.type,
        }
        const message = await createImageMessage(path, metadata)
        rememberAttachmentSource(message, { kind: 'image', path, metadata })
        await sendMessage(message)
      } catch {
        uni.showToast({ title: '发送失败', icon: 'none' })
      }
    },
    fail: (error) => {
      if (!/cancel/i.test(error?.errMsg || '')) {
        uni.showToast({ title: '无法调用相机', icon: 'none' })
      }
    },
  })
}

async function handleClipboardPaste(event) {
  if (!event?.target?.closest?.('.chat-input')) return

  const clipboardItems = Array.from(event.clipboardData?.items || [])
  const imageFiles = clipboardItems
    .filter((item) => item.kind === 'file' && item.type.startsWith('image/'))
    .map((item) => item.getAsFile())
    .filter(Boolean)

  if (imageFiles.length === 0 || pastingImage.value) return
  event.preventDefault()
  pastingImage.value = true
  showActionBar.value = false
  showEmoji.value = false
  uni.showLoading({ title: '正在发送图片...', mask: true })

  try {
    for (const file of imageFiles.slice(0, 9)) {
      if (file.size > IMAGE_MAX_BYTES) {
        uni.showToast({ title: '单张图片不能超过20MB', icon: 'none' })
        continue
      }
      const objectUrl = URL.createObjectURL(file)
      try {
        const metadata = { file, name: file.name, type: file.type }
        const message = await createImageMessage(objectUrl, metadata)
        rememberAttachmentSource(message, { kind: 'image', path: objectUrl, metadata, revokePath: objectUrl })
        await sendMessage(message)
      } catch (error) {
        URL.revokeObjectURL(objectUrl)
        throw error
      }
    }
  } catch (error) {
    uni.showToast({ title: '粘贴图片发送失败', icon: 'none' })
  } finally {
    uni.hideLoading()
    pastingImage.value = false
  }
}

function isMessageRead(msg) {
  if (msg.sessionType === SessionType.Single) return Boolean(msg.isRead)
  return Number(msg.attachedInfoElem?.groupHasReadInfo?.hasReadCount || 0) > 0
}

function messageStatusText(msg) {
  if (Number(msg.status) === 1) return '发送中'
  if (Number(msg.status) === 3) return '发送失败'
  if (msg.sessionType === SessionType.Single) return msg.isRead ? '已读' : '未读'

  const readInfo = msg.attachedInfoElem?.groupHasReadInfo
  if (readInfo) {
    const hasReadCount = Number(readInfo.hasReadCount || 0)
    const unreadCount = Number(readInfo.unreadCount || 0)
    if (hasReadCount || unreadCount) return `已读 ${hasReadCount} · 未读 ${unreadCount}`
  }
  return '已发送'
}

function isEmojiOnlyMessage(msg) {
  // #ifdef APP-PLUS
  return false
  // #endif
  // #ifndef APP-PLUS
  if (msg.contentType !== MessageType.Text) return false
  const content = String(msg.textElem?.content?.text || msg.textElem?.content || '').replace(/\s/g, '')
  if (!content || content.length > 48) return false
  return /^(?:\p{Extended_Pictographic}|\p{Emoji_Presentation}|\uFE0F|\u200D)+$/u.test(content)
  // #endif
}

function appMessageSender(msg) {
  if (msg?.senderNickname) return String(msg.senderNickname)
  if (isSelf(msg)) {
    return String(userStore.selfInfo?.nickname || msg?.sendID || '我')
  }
  if (!isGroup.value) {
    return String(currentConversation.value?.showName || msg?.sendID || '联系人')
  }
  return String(msg?.sendID || '联系人')
}

function appMessageAvatar(msg) {
  if (msg?.senderFaceUrl) return String(msg.senderFaceUrl)
  if (isSelf(msg)) {
    return String(userStore.selfInfo?.faceURL || userStore.selfInfo?.avatar || '')
  }
  if (!isGroup.value) return String(currentConversation.value?.faceURL || '')
  return ''
}

function appMessageText(msg) {
  try {
    if (isNotificationMsg(msg)) return getNotificationText(msg)
    const contentType = Number(msg?.contentType || 0)
    if (contentType === MessageType.Text) {
      const content = msg?.textElem?.content
      return String(content && typeof content === 'object' ? content.text || '' : content || '')
    }
    if (contentType === MessageType.AtText) return String(msg?.atTextElem?.text || '')
    if (contentType === MessageType.Quote) return String(msg?.quoteElem?.text || '[引用消息]')
    if (contentType === MessageType.Face) return String(msg?.faceElem?.data || '[表情]')
    const preview = parseMessageByType(msg)
    return typeof preview === 'string' ? preview : '[消息]'
  } catch {
    return '[消息暂时无法显示]'
  }
}

function handleAppMessageClick(msg) {
  const contentType = Number(msg?.contentType || 0)
  if (contentType === MessageType.Sound) playVoice(msg)
  else if (contentType === MessageType.Picture) previewImage(msg)
  else if (contentType === MessageType.File) openFile(msg)
}

function shouldShowMessageStatus(msg) {
  if (!isSelf(msg)) return false
  if (Number(msg.status) === 1) return true
  if (msg.sessionType === SessionType.Single) return true
  return hasGroupReadStats(msg)
}

function hasGroupReadStats(msg) {
  return isGroup.value
    && isSelf(msg)
    && msg.contentType !== MessageType.Revoke
    && Boolean(msg.attachedInfoElem?.groupHasReadInfo)
}

async function showGroupReadStats(msg) {
  if (!hasGroupReadStats(msg)) return
  let readInfo = msg.attachedInfoElem.groupHasReadInfo
  uni.showLoading({ title: '正在获取阅读情况', mask: true })
  try {
    const status = await getGroupMessageReadStatus({
      conversationID: currentConversation.value?.conversationID,
      groupID: msg.groupID || currentConversation.value?.groupID,
      seq: Number(msg.seq || 0),
    })
    messageStore.updateGroupReadInfo([status])
    readInfo = status
  } catch (error) {
    uni.showToast({ title: error?.message || '获取阅读情况失败', icon: 'none' })
    return
  } finally {
    uni.hideLoading()
  }
  const hasReadCount = Number(readInfo.hasReadCount || 0)
  const unreadCount = Number(readInfo.unreadCount || 0)
  uni.showModal({
    title: '消息阅读情况',
    content: `已读 ${hasReadCount} 人\n未读 ${unreadCount} 人`,
    showCancel: false,
    confirmText: '知道了',
  })
}

function getRevokeText(msg) {
  const revokerUserID = msg.revokerUserID || msg.revokerID || ''
  const revokerNickname = msg.revokerNickname || ''
  const sourceNickname = msg.sourceMessageSenderNickname || msg.senderNickname || ''
  const adminRevoke = Boolean(msg.isAdminRevoke || (revokerUserID && msg.sendID && revokerUserID !== msg.sendID))

  if (adminRevoke) {
    const operator = revokerUserID === getLoginUserIDSync()
      ? '你'
      : (revokerNickname || '群管理员')
    return sourceNickname
      ? `${operator}撤回了 ${sourceNickname} 的一条消息`
      : `${operator}撤回了一条群消息`
  }
  if (isSelf(msg) || revokerUserID === getLoginUserIDSync()) return '你撤回了一条消息'
  return `${revokerNickname || sourceNickname || '对方'}撤回了一条消息`
}

async function chooseVideo() {
  showActionBar.value = false
  uni.chooseVideo({
    sourceType: ['album', 'camera'],
    compressed: true,
    maxDuration: 60,
    success: async (res) => {
      if (Number(res.size || 0) > ATTACHMENT_MAX_BYTES) {
        uni.showToast({ title: '视频不能超过90MB', icon: 'none' })
        return
      }
      uni.showLoading({ title: '正在处理视频' })
      let message = null
      try {
        const metadata = {
          file: browserFileFrom(res.tempFile),
          name: res.name || res.tempFile?.name,
          type: res.tempFile?.type,
          duration: res.duration,
          width: res.width,
          height: res.height,
          snapshotPath: res.thumbTempFilePath || '',
        }
        message = await createVideoMessage(res.tempFilePath, metadata)
        rememberAttachmentSource(message, { kind: 'video', path: res.tempFilePath, metadata })
      } catch {
        uni.showToast({ title: '视频发送失败', icon: 'none' })
      } finally {
        uni.hideLoading()
      }
      if (message) await sendMessage(message)
    },
  })
}

function chooseFile() {
  showActionBar.value = false
  // #ifdef APP-PLUS
  chooseNativeFile()
  return
  // #endif
  // #ifdef H5
  chooseH5File()
  // #endif
}

// #ifdef APP-PLUS
async function chooseNativeFile() {
  try {
    const selected = await pickNativeFile()
    if (Number(selected?.size || 0) > ATTACHMENT_MAX_BYTES) {
      uni.showToast({ title: '文件不能超过90MB', icon: 'none' })
      return
    }
    const message = await createFileMessage(selected, selected.path)
    rememberAttachmentSource(message, { kind: 'file', file: selected, path: selected.path })
    await sendMessage(message)
  } catch (error) {
    if (error?.cancelled || /cancel|取消/i.test(error?.message || '')) return
    uni.showToast({ title: error?.message || '文件发送失败', icon: 'none' })
  }
}
// #endif

// #ifdef H5
function chooseH5File() {
  uni.chooseFile({
    count: 1,
    success: async (res) => {
      const selected = res.tempFiles?.[0]
      const path = selected?.path || res.tempFilePaths?.[0] || ''
      try {
        if (!path) throw new Error('未取得文件路径')
        const selectedSize = Number(selected?.size || 0)
        if (selectedSize > ATTACHMENT_MAX_BYTES) {
          uni.showToast({ title: '文件不能超过90MB', icon: 'none' })
          return
        }
        let file = selected?.file || selected
        if (!(file instanceof File)) {
          const response = await fetch(path)
          const blob = await response.blob()
          file = new File([blob], selected?.name || '文件', { type: selected?.type || blob.type })
        }
        if (file.size > ATTACHMENT_MAX_BYTES) {
          uni.showToast({ title: '文件不能超过90MB', icon: 'none' })
          return
        }
        const message = await createFileMessage(file, path)
        rememberAttachmentSource(message, { kind: 'file', file, path })
        await sendMessage(message)
      } catch {
        uni.showToast({ title: '文件发送失败', icon: 'none' })
      }
    },
    fail: (error) => {
      if (!/cancel/i.test(error?.errMsg || '')) uni.showToast({ title: '无法选择文件', icon: 'none' })
    },
  })
}
// #endif

function toggleVoiceMode() {
  if (isCurrentOfficialService.value) {
    voiceMode.value = false
    uni.showToast({ title: '官方客服不接收语音消息', icon: 'none' })
    return
  }
  if (voiceRecordState.value === 'recording' || voiceRecordState.value === 'requesting') cancelVoiceGesture()
  const nextVoiceMode = !voiceMode.value
  if (nextVoiceMode) hideComposerKeyboard()
  voiceMode.value = nextVoiceMode
  showActionBar.value = false
  showEmoji.value = false
  if (!nextVoiceMode) nextTick(() => { composerFocused.value = true })
}

function getVoiceGestureY(event) {
  return Number(event?.touches?.[0]?.clientY ?? event?.changedTouches?.[0]?.clientY ?? event?.clientY ?? 0)
}

async function beginVoiceGesture(event) {
  if (isCurrentOfficialService.value) {
    voiceMode.value = false
    uni.showToast({ title: '官方客服不接收语音消息', icon: 'none' })
    return
  }
  if (event?.type?.startsWith('mouse') && Date.now() - lastVoiceTouchAt < 700) return
  if (event?.type?.startsWith('touch')) lastVoiceTouchAt = Date.now()
  if (voiceRecordState.value === 'requesting' || voiceRecordState.value === 'recording' || voiceRecordState.value === 'sending') return

  showActionBar.value = false
  showEmoji.value = false
  voiceRecordError.value = ''
  voiceCancelPending.value = false
  recordingGestureActive = true
  voiceGestureStartY = getVoiceGestureY(event)

  // #ifndef H5
  beginNativeVoiceRecording()
  return
  // #endif

  // #ifdef H5
  if (typeof navigator === 'undefined' || !navigator.mediaDevices?.getUserMedia || typeof MediaRecorder === 'undefined') {
    recordingGestureActive = false
    voiceRecordError.value = '当前浏览器不支持录音，请使用最新版浏览器'
    voiceRecordState.value = 'error'
    return
  }

  const requestId = ++recordingRequestId
  voiceRecordState.value = 'requesting'
  try {
    const stream = await navigator.mediaDevices.getUserMedia({ audio: true })
    if (!recordingGestureActive || requestId !== recordingRequestId) {
      stream.getTracks?.().forEach((track) => track.stop())
      if (requestId === recordingRequestId) voiceRecordState.value = 'idle'
      return
    }

    const preferredType = ['audio/webm;codecs=opus', 'audio/webm', 'audio/mp4']
      .find((type) => MediaRecorder.isTypeSupported?.(type)) || ''
    mediaStream = stream
    mediaRecorder = new MediaRecorder(stream, preferredType ? { mimeType: preferredType } : undefined)
    recordingChunks = []
    discardRecording = false
    mediaRecorder.ondataavailable = (dataEvent) => {
      if (dataEvent.data?.size) recordingChunks.push(dataEvent.data)
    }
    mediaRecorder.onstop = finishVoiceRecording
    mediaRecorder.onerror = () => {
      voiceRecordError.value = '录音中断，请重试'
      voiceRecordState.value = 'error'
      releaseRecordingResources()
    }
    mediaRecorder.start(250)
    recordingStartedAt = Date.now()
    recordingSeconds.value = 0
    voiceRecordState.value = 'recording'
    recordingTimer = setInterval(() => {
      recordingSeconds.value = Math.floor((Date.now() - recordingStartedAt) / 1000)
      if (recordingSeconds.value >= 60) requestStopVoiceRecording(false)
    }, 250)
  } catch (error) {
    if (requestId !== recordingRequestId) return
    recordingGestureActive = false
    releaseRecordingResources()
    const denied = error?.name === 'NotAllowedError' || error?.name === 'PermissionDeniedError'
    voiceRecordError.value = denied ? '麦克风权限未开启，请在浏览器设置中允许后重试' : '麦克风不可用，请检查是否被其他应用占用'
    voiceRecordState.value = 'error'
  }
  // #endif
}

// #ifndef H5
function getNativeRecorderManager() {
  if (!nativeRecorderManager) nativeRecorderManager = uni.getRecorderManager()
  if (!nativeRecorderReady) {
    nativeRecorderReady = true
    nativeRecorderManager.onStart(() => {
      voiceRecordState.value = 'recording'
    })
    nativeRecorderManager.onStop((result) => {
      finishNativeVoiceRecording(result)
    })
    nativeRecorderManager.onError((error) => {
      recordingGestureActive = false
      releaseRecordingResources()
      const detail = String(error?.errMsg || error?.message || error?.error || '')
      logChatMediaFailure('native-recorder', error)
      voiceRecordError.value = /auth|permission|denied|mic permission/i.test(detail)
        ? '麦克风权限未开启，请在系统设置中允许后重试'
        : '录音中断，请重试'
      voiceRecordState.value = 'error'
    })
  }
  return nativeRecorderManager
}

async function requestNativeRecorderPermission() {
  // #ifdef H5
  return true
  // #endif
  // #ifndef H5
  if (typeof plus === 'undefined' || !plus.android) return true
  let isAndroid = true
  try { isAndroid = String(uni.getSystemInfoSync().platform || '').toLowerCase() === 'android' } catch {}
  // iOS and other APP-PLUS runtimes use the platform recorder permission
  // flow; Android is the runtime that requires an explicit dangerous
  // permission request here.
  if (!isAndroid) return true
  if (!plus.android.requestPermissions) {
    voiceRecordError.value = '无法申请麦克风权限，请在系统设置中手动开启'
    voiceRecordState.value = 'error'
    return false
  }
  // Avoid showing the system dialog on every recording. Some Android/Harmony
  // builds return an empty result object even when permission is already
  // granted, so check the native permission first and use it as a fallback.
  try {
    const granted = plus.android.checkSelfPermission?.('android.permission.RECORD_AUDIO')
    if (Number(granted) === 0) return true
  } catch {}
  return new Promise((resolve) => {
    plus.android.requestPermissions(
      ['android.permission.RECORD_AUDIO'],
      (result) => {
        const denied = [
          ...(result?.deniedAlways || []),
          ...(result?.deniedPresent || []),
        ]
        let grantedBySystem = false
        try { grantedBySystem = Number(plus.android.checkSelfPermission?.('android.permission.RECORD_AUDIO')) === 0 } catch {}
        const grantedList = result?.granted || []
        if (denied.length === 0 && (grantedBySystem || grantedList.length === 0 || grantedList.includes('android.permission.RECORD_AUDIO'))) {
          resolve(true)
          return
        }
        voiceRecordError.value = '麦克风权限未开启，请在系统设置中允许后重试'
        voiceRecordState.value = 'error'
        recordingGestureActive = false
        resolve(false)
      },
      () => {
        voiceRecordError.value = '无法申请麦克风权限，请在系统设置中手动开启'
        voiceRecordState.value = 'error'
        recordingGestureActive = false
        resolve(false)
      },
    )
  })
  // #endif
}

async function beginNativeVoiceRecording() {
  nativePermissionPending = true
  nativeStopAfterPermission = false
  voiceRecordState.value = 'requesting'
  const permitted = await requestNativeRecorderPermission()
  nativePermissionPending = false
  // Releasing the press while Android is displaying its permission dialog is
  // common. Do not leave a recorder running invisibly in that case; ask the
  // user to press again after granting permission.
  if (!permitted || nativeStopAfterPermission || !recordingGestureActive) {
    nativeStopAfterPermission = false
    if (permitted && voiceRecordState.value === 'requesting') voiceRecordState.value = 'idle'
    return
  }
  const manager = getNativeRecorderManager()
  discardRecording = false
  recordingStartedAt = Date.now()
  recordingSeconds.value = 0
  voiceRecordState.value = 'requesting'
  manager.start({
    duration: 60000,
    sampleRate: 16000,
    numberOfChannels: 1,
    encodeBitRate: 48000,
    format: 'mp3',
  })
  recordingTimer = setInterval(() => {
    recordingSeconds.value = Math.floor((Date.now() - recordingStartedAt) / 1000)
  }, 250)
}

async function finishNativeVoiceRecording(result) {
  const duration = Math.max(0, Number(result?.duration || Date.now() - recordingStartedAt) / 1000)
  const shouldDiscard = discardRecording
  releaseRecordingResources()
  voiceCancelPending.value = false
  if (shouldDiscard) {
    voiceRecordState.value = 'idle'
    return
  }
  if (duration < 1 || !result?.tempFilePath) {
    voiceRecordError.value = '录音时间太短，请按住说话至少 1 秒'
    voiceRecordState.value = 'error'
    return
  }
  voiceRecordState.value = 'sending'
  try {
    const message = await createSoundMessage(result.tempFilePath, duration)
    rememberAttachmentSource(message, { kind: 'sound', file: result.tempFilePath, duration })
    await sendMessage(message)
    voiceRecordState.value = 'idle'
  } catch {
    voiceRecordError.value = '语音发送失败，请检查网络后重试'
    voiceRecordState.value = 'error'
  }
}
// #endif

function moveVoiceGesture(event) {
  if (!recordingGestureActive) return
  voiceCancelPending.value = voiceGestureStartY - getVoiceGestureY(event) >= VOICE_CANCEL_DISTANCE
}

function finishVoiceGesture() {
  if (!recordingGestureActive) return
  recordingGestureActive = false
  requestStopVoiceRecording(voiceCancelPending.value)
}

function cancelVoiceGesture() {
  if (voiceRecordState.value !== 'recording' && voiceRecordState.value !== 'requesting') return
  recordingGestureActive = false
  voiceCancelPending.value = true
  requestStopVoiceRecording(true)
}

function handleVoicePointerLeave(event) {
  if (!recordingGestureActive || event?.type !== 'mouseleave') return
  voiceCancelPending.value = true
  finishVoiceGesture()
}

function requestStopVoiceRecording(discard) {
  discardRecording = discard
  // #ifndef H5
  if (nativePermissionPending) {
    nativeStopAfterPermission = true
    recordingGestureActive = false
    voiceCancelPending.value = false
    return
  }
  if (voiceRecordState.value === 'requesting' || voiceRecordState.value === 'recording') {
    if (!discard) voiceRecordState.value = 'sending'
    try { getNativeRecorderManager().stop() } catch { resetVoiceRecorder() }
  }
  return
  // #endif
  // #ifdef H5
  if (voiceRecordState.value === 'requesting') {
    recordingRequestId += 1
    releaseRecordingResources()
    voiceRecordState.value = 'idle'
    voiceCancelPending.value = false
    return
  }
  if (mediaRecorder && mediaRecorder.state !== 'inactive') {
    if (!discard) voiceRecordState.value = 'sending'
    try { mediaRecorder.stop() } catch { resetVoiceRecorder() }
  }
  // #endif
}

// #ifdef H5
async function finishVoiceRecording() {
  const duration = Math.max(0, (Date.now() - recordingStartedAt) / 1000)
  const chunks = recordingChunks.slice()
  const mimeType = mediaRecorder?.mimeType || chunks[0]?.type || 'audio/webm'
  const shouldDiscard = discardRecording
  releaseRecordingResources()
  voiceCancelPending.value = false

  if (shouldDiscard) {
    voiceRecordState.value = 'idle'
    return
  }
  if (isCurrentOfficialService.value) {
    voiceRecordState.value = 'idle'
    uni.showToast({ title: '官方客服不接收语音消息', icon: 'none' })
    return
  }
  if (duration < 1 || !chunks.length) {
    voiceRecordError.value = '录音时间太短，请按住说话至少 1 秒'
    voiceRecordState.value = 'error'
    return
  }

  voiceRecordState.value = 'sending'
  try {
    const extension = mimeType.includes('mp4') ? 'm4a' : 'webm'
    const file = new File(chunks, `voice_${Date.now()}.${extension}`, { type: mimeType })
    const message = await createSoundMessage(file, duration)
    rememberAttachmentSource(message, { kind: 'sound', file, duration })
    await sendMessage(message)
    voiceRecordState.value = 'idle'
  } catch (error) {
    voiceRecordError.value = '语音发送失败，请检查网络后重试'
    voiceRecordState.value = 'error'
  }
}
// #endif

function releaseRecordingResources() {
  if (recordingTimer) clearInterval(recordingTimer)
  recordingTimer = null
  mediaStream?.getTracks?.().forEach((track) => track.stop())
  mediaStream = null
  mediaRecorder = null
  recordingChunks = []
  recordingSeconds.value = 0
}

function resetVoiceRecorder() {
  recordingGestureActive = false
  recordingRequestId += 1
  discardRecording = true
  // #ifndef H5
  if (voiceRecordState.value === 'requesting' || voiceRecordState.value === 'recording') {
    try { getNativeRecorderManager().stop() } catch {}
  }
  // #endif
  // #ifdef H5
  if (mediaRecorder && mediaRecorder.state !== 'inactive') {
    try { mediaRecorder.stop() } catch {}
  }
  // #endif
  releaseRecordingResources()
  voiceCancelPending.value = false
  voiceRecordError.value = ''
  voiceRecordState.value = 'idle'
}

const holdToTalkLabel = computed(() => {
  if (voiceRecordState.value === 'requesting') return '正在请求麦克风…'
  if (voiceRecordState.value === 'sending') return '正在发送…'
  if (voiceCancelPending.value) return '松开取消'
  if (voiceRecordState.value === 'recording') return '松开发送'
  return '按住说话'
})

const voiceRecordingInstruction = computed(() => {
  if (voiceRecordState.value === 'requesting') return '正在请求麦克风权限…'
  if (voiceRecordState.value === 'sending') return '正在发送语音…'
  if (voiceRecordState.value === 'error') return voiceRecordError.value
  if (voiceCancelPending.value) return '松开手指，取消发送'
  return '松开发送 · 上滑取消'
})

function formatVoiceClock(seconds) {
  const safeSeconds = Math.floor(normalizeVoiceSeconds(seconds))
  return `${String(Math.floor(safeSeconds / 60)).padStart(2, '0')}:${String(safeSeconds % 60).padStart(2, '0')}`
}

function isResourceMessage(msg) {
  return [MessageType.Picture, MessageType.Sound, MessageType.Video, MessageType.File].includes(Number(msg?.contentType))
}

function browserFileFrom(value) {
  if (typeof File === 'undefined') return undefined
  if (value instanceof File) return value
  return value?.file instanceof File ? value.file : undefined
}

function rememberAttachmentSource(message, source) {
  if (!message?.clientMsgID || !source) return
  attachmentRetrySources.set(message.clientMsgID, source)
}

function releaseAttachmentSource(clientMsgID) {
  const source = attachmentRetrySources.get(clientMsgID)
  attachmentRetrySources.delete(clientMsgID)
  if (source?.revokePath && typeof URL !== 'undefined') {
    URL.revokeObjectURL(source.revokePath)
  }
}

async function rebuildAttachmentMessage(source) {
  if (source?.kind === 'image') return createImageMessage(source.path, source.metadata || {})
  if (source?.kind === 'video') return createVideoMessage(source.path, source.metadata || {})
  if (source?.kind === 'file') return createFileMessage(source.file, source.path)
  if (source?.kind === 'sound') return createSoundMessage(source.file, source.duration)
  throw new Error('原始附件已不可用，请重新选择文件')
}

function isVisualResourceMessage(msg) {
  return Number(msg?.contentType) === MessageType.Picture || Number(msg?.contentType) === MessageType.Video
}

function isResourceSending(msg) {
  return isSelf(msg) && isResourceMessage(msg) && Number(msg?.status) === 1
}

function attachmentProgressFor(msg) {
  const progress = Number(msg?.uploadProgress)
  if (Number.isFinite(progress)) return Math.max(0, Math.min(100, Math.round(progress)))
  return Number(msg?.status) === 2 ? 100 : 0
}

function resourceLocalPath(msg) {
  const contentType = Number(msg?.contentType)
  if (contentType === MessageType.Picture) {
    return String(msg?.pictureElem?.sourcePath || msg?.pictureElem?.sourcePicture?.url || '')
  }
  if (contentType === MessageType.Sound) return String(msg?.soundElem?.soundPath || '')
  if (contentType === MessageType.Video) return videoLocalPath(msg)
  if (contentType === MessageType.File) return String(msg?.fileElem?.filePath || '')
  return ''
}

async function handleLocateMessage(payload = {}) {
  if (payload.conversationID && payload.conversationID !== currentConversation.value?.conversationID) return
  const messageID = String(payload.messageID || '')
  if (!messageID) return

  let target = renderMessageList.value.find((message) => (
    message.clientMsgID === messageID || message.serverMsgID === messageID
  ))
  let attempts = 0
  while (!target && hasMoreMessage.value && attempts < 20) {
    const firstMessage = renderMessageList.value[0]
    if (!firstMessage?.clientMsgID) break
    await messageStore.getHistoryMessageList({
      conversationID: currentConversation.value.conversationID,
      startClientMsgID: firstMessage.clientMsgID,
      count: 100,
    })
    target = renderMessageList.value.find((message) => (
      message.clientMsgID === messageID || message.serverMsgID === messageID
    ))
    attempts += 1
  }

  if (!target) {
    uni.showToast({ title: '原消息不在本机记录中', icon: 'none' })
    return
  }
  scrollWithAnimation.value = false
  scrollToId.value = ''
  await nextTick()
  scrollToId.value = `msg-${target.clientMsgID || target.serverMsgID}`
  setTimeout(() => { scrollWithAnimation.value = true }, 180)
}

function imageRemoteURL(msg) {
  return msg?.pictureElem?.snapshotPicture?.url
    || msg?.pictureElem?.sourcePicture?.url
    || msg?.pictureElem?.bigPicture?.url
    || ''
}

const VIDEO_REMOTE_FIELDS = [
  'videoUrl',
  'videoURL',
  'video_url',
  'sourceUrl',
  'sourceURL',
  'source_url',
  'url',
]
const VIDEO_LOCAL_FIELDS = [
  'videoPath',
  'video_path',
  'sourcePath',
  'source_path',
  'path',
]
const VIDEO_POSTER_REMOTE_FIELDS = [
  'snapshotUrl',
  'snapshotURL',
  'snapshot_url',
  'posterUrl',
  'posterURL',
  'poster_url',
]
const VIDEO_POSTER_LOCAL_FIELDS = [
  'snapshotPath',
  'snapshot_path',
  'posterPath',
  'poster_path',
]

function parseHistoricalMediaObject(value) {
  let current = unwrapIMData(value)
  for (let depth = 0; depth < 4 && typeof current === 'string'; depth += 1) {
    const trimmed = current.trim()
    if (!trimmed) return {}
    try {
      current = unwrapIMData(JSON.parse(trimmed))
    } catch {
      return {}
    }
  }
  return current && typeof current === 'object' && !Array.isArray(current) ? current : {}
}

function historicalVideoElement(msg) {
  const root = parseHistoricalMediaObject(msg)
  const parsed = parseHistoricalMediaObject(
    msg?.videoElem
      || msg?.video_elem
      || msg?.video
      || msg?.videoMessage,
  )
  return Object.keys(parsed).length > 0 ? { ...root, ...parsed } : root
}

function firstMediaField(source, fields) {
  for (const field of fields) {
    const value = source?.[field]
    if (typeof value === 'string' && value.trim()) return value.trim()
  }
  return ''
}

function firstRemoteMediaField(source, fields) {
  for (const field of fields) {
    const value = source?.[field]
    if (isRemoteAttachmentURL(resolveMediaURL(value))) return String(value).trim()
  }
  return ''
}

function videoOnlineURL(msg) {
  const video = historicalVideoElement(msg)
  const legacyRemoteLocalPath = VIDEO_LOCAL_FIELDS
    .map((field) => video?.[field])
    .find((value) => isRemoteAttachmentURL(resolveMediaURL(value)))
  return firstRemoteMediaField(video, VIDEO_REMOTE_FIELDS)
    || String(legacyRemoteLocalPath || '').trim()
}

function videoLocalPath(msg) {
  return firstMediaField(historicalVideoElement(msg), VIDEO_LOCAL_FIELDS)
}

function videoRemoteURL(msg) {
  return videoOnlineURL(msg)
}

function videoPosterRemoteURL(msg) {
  const video = historicalVideoElement(msg)
  const legacyRemoteLocalPath = VIDEO_POSTER_LOCAL_FIELDS
    .map((field) => video?.[field])
    .find((value) => isRemoteAttachmentURL(resolveMediaURL(value)))
  return firstRemoteMediaField(video, VIDEO_POSTER_REMOTE_FIELDS)
    || String(legacyRemoteLocalPath || '').trim()
}

function videoPosterLocalPath(msg) {
  return firstMediaField(historicalVideoElement(msg), VIDEO_POSTER_LOCAL_FIELDS)
}

function videoMessageIdentity(msg) {
  return String(
    msg?.clientMsgID
      || msg?.serverMsgID
      || videoOnlineURL(msg)
      || videoLocalPath(msg)
      || '',
  ).trim()
}

function videoPosterCacheValue(msg) {
  return videoPosterRemoteURL(msg) || `message:${videoMessageIdentity(msg)}`
}

function attachmentCacheKey(kind, value) {
  const url = resolveMediaURL(value)
  return url ? `${kind}|${url}` : ''
}

function cachedAttachmentPath(kind, value) {
  const key = attachmentCacheKey(kind, value)
  return key ? cachedAttachmentPaths.value[key] || '' : ''
}

function rememberCachedAttachment(kind, value, path) {
  const key = attachmentCacheKey(kind, value)
  if (!key || !path || cachedAttachmentPaths.value[key] === path) return
  cachedAttachmentPaths.value = { ...cachedAttachmentPaths.value, [key]: path }
}

async function ensurePersistentAttachment(kind, value, fileName = '') {
  const remoteUrl = resolveMediaURL(value)
  if (!isRemoteAttachmentURL(remoteUrl)) return remoteUrl
  const path = await cacheRemoteAttachment({ kind, remoteUrl, fileName })
  rememberCachedAttachment(kind, remoteUrl, path)
  return path || remoteUrl
}

function warmVisibleAttachmentCache(messages) {
  // #ifdef APP-PLUS
  // Only warm the likely first viewport. The shared cache queue limits all
  // downloads to three concurrent tasks, so opening a media-heavy chat no
  // longer starts dozens of requests at once.
  messages.slice(-8).forEach((msg) => {
    const contentType = Number(msg?.contentType)
    if (contentType === MessageType.Picture) {
      const remoteUrl = imageRemoteURL(msg)
      if (remoteUrl) ensurePersistentAttachment('image', remoteUrl).catch(() => {})
    } else if (contentType === MessageType.Video) {
      const remoteUrl = videoPosterRemoteURL(msg)
      if (remoteUrl) ensurePersistentAttachment('video-poster', remoteUrl).catch(() => {})
    }
  })
  // #endif
}

async function warmHistoricalVideoCache(messages) {
  // #ifdef APP-PLUS
  const jobs = (Array.isArray(messages) ? messages : [])
    .filter((msg) => Number(msg?.contentType) === MessageType.Video)
    .map((msg) => ({
      kind: 'video',
      promise: warmHistoricalVideoMessage(msg),
    }))
  const results = await Promise.allSettled(jobs.map((job) => job.promise))
  results.forEach((result, index) => {
    if (result.status === 'rejected') {
      logChatMediaFailure('historical-video-cache', result.reason)
    }
  })
  // #endif
  return []
}

async function warmHistoricalVideoMessage(msg) {
  let videoPath = ''
  const remoteUrl = videoRemoteURL(msg)
  const resolvedRemoteUrl = resolveMediaURL(remoteUrl)
  if (isRemoteAttachmentURL(resolvedRemoteUrl)) {
    try {
      videoPath = await ensurePersistentAttachment(
        'video',
        remoteUrl,
        videoFileName(msg, resolvedRemoteUrl),
      )
    } catch (error) {
      logChatMediaFailure('historical-video-download', error)
    }
  }

  const posterUrl = videoPosterRemoteURL(msg)
  const resolvedPosterUrl = resolveMediaURL(posterUrl)
  if (isRemoteAttachmentURL(resolvedPosterUrl)) {
    try {
      await ensurePersistentAttachment('video-poster', posterUrl, 'video-poster.jpg')
    } catch (error) {
      logChatMediaFailure('historical-video-poster', error)
    }
  }

  const posterCacheValue = videoPosterCacheValue(msg)
  const generatedPoster = cachedAttachmentPath('video-poster', posterCacheValue)
  if (generatedPoster && await isExistingLocalFile(generatedPoster)) return videoPath
  if (!videoPath || !isLocalFileURL(videoPath) || !await isExistingLocalFile(videoPath)) return videoPath

  try {
    const firstFramePath = await createNativeVideoSnapshot(videoPath)
    if (!firstFramePath || /static[\\/]icons[\\/]video\.png$/i.test(String(firstFramePath))) return videoPath
    const cachedPosterPath = await cacheLocalAttachment({
      kind: 'video-poster',
      localPath: firstFramePath,
      identity: posterCacheValue,
      fileName: 'video-poster.jpg',
    })
    rememberCachedAttachment('video-poster', posterCacheValue, cachedPosterPath)
  } catch (error) {
    logChatMediaFailure('historical-video-frame', error)
  }
  return videoPath
}

function persistSentAttachment(originalMessage, sentMessage, source) {
  // #ifdef APP-PLUS
  if (!source) return
  const message = { ...originalMessage, ...(sentMessage || {}) }
  const cacheSource = ({ kind, localPath, remoteUrl, fileName = '', identity = '' }) => {
    if (!localPath) return
    const resolvedRemoteUrl = resolveMediaURL(remoteUrl)
    cacheLocalAttachment({
      kind,
      localPath,
      remoteUrl: resolvedRemoteUrl,
      fileName,
      identity: identity || message.clientMsgID,
    }).then((path) => {
      if (resolvedRemoteUrl) rememberCachedAttachment(kind, resolvedRemoteUrl, path)
    }).catch(() => {})
  }

  if (source.kind === 'image') {
    cacheSource({ kind: 'image', localPath: source.path, remoteUrl: imageRemoteURL(message), fileName: source.metadata?.name })
  } else if (source.kind === 'video') {
    cacheSource({ kind: 'video', localPath: source.path, remoteUrl: videoRemoteURL(message), fileName: source.metadata?.name })
    cacheSource({
      kind: 'video-poster',
      localPath: source.metadata?.snapshotPath,
      remoteUrl: videoPosterRemoteURL(message),
      fileName: source.metadata?.snapshotPath,
      identity: `${message.clientMsgID}:poster`,
    })
  } else if (source.kind === 'sound') {
    const localPath = typeof source.file === 'string' ? source.file : source.file?.path || source.file?.tempFilePath
    const soundRemoteUrl = message?.soundElem?.sourceUrl
      || (isRemoteAttachmentURL(message?.soundElem?.soundPath) ? message.soundElem.soundPath : '')
    cacheSource({
      kind: 'audio',
      localPath,
      remoteUrl: soundRemoteUrl,
      fileName: localPath,
    })
  } else if (source.kind === 'file') {
    const fileRemoteUrl = message?.fileElem?.sourceUrl
      || (isRemoteAttachmentURL(message?.fileElem?.filePath) ? message.fileElem.filePath : '')
    cacheSource({
      kind: 'file',
      localPath: source.path || source.file?.path,
      remoteUrl: fileRemoteUrl,
      fileName: message?.fileElem?.fileName || source.file?.name,
    })
  }
  // #endif
}

function imageDisplayURL(msg) {
  const remote = imageRemoteURL(msg)
  const local = msg?.localMediaPath || msg?.pictureElem?.sourcePath || ''
  if (isResourceSending(msg) && local) return resolveMediaURL(local)
  return cachedAttachmentPath('image', remote) || resolveMediaURL(remote || local)
}

function videoDisplayURL(msg) {
  const remote = videoRemoteURL(msg)
  const local = msg?.localMediaPath || videoLocalPath(msg)
  if (isResourceSending(msg) && local) return resolveMediaURL(local)
  return cachedAttachmentPath('video', remote) || resolveMediaURL(remote || '')
}

function videoPosterURL(msg) {
  const remote = videoPosterRemoteURL(msg)
  const cachedRemote = remote ? cachedAttachmentPath('video-poster', remote) : ''
  const generated = cachedAttachmentPath('video-poster', videoPosterCacheValue(msg))
  const local = isResourceSending(msg) ? videoPosterLocalPath(msg) : ''
  return generated
    || cachedRemote
    || resolveMediaURL(remote || local || '')
}

function videoDurationText(msg) {
  const video = historicalVideoElement(msg)
  const duration = Math.max(0, Math.round(Number(video?.duration || video?.video_duration || 0)))
  return duration > 0 ? formatVoiceClock(duration) : ''
}

function isIOSVideoRuntime() {
  // #ifdef APP-PLUS
  try {
    return String(uni.getSystemInfoSync().platform || '').toLowerCase() === 'ios'
  } catch {}
  // #endif
  return false
}

function logChatMediaFailure(scope, error) {
  // Native errors can contain signed media URLs and private sandbox paths.
  // Keep only a numeric provider code and a fixed diagnostic description.
  const code = Number(error?.errCode ?? error?.code)
  logIMError(scope, {
    errCode: Number.isFinite(code) ? code : -1,
    message: '媒体操作失败',
  })
}

function clearVideoPreviewLoading(generation) {
  if (videoPreviewLoading !== generation) return
  videoPreviewLoading = 0
  uni.hideLoading()
}

function resetVideoPreviewNavigation(disposed = false) {
  if (videoPreviewLoading) clearVideoPreviewLoading(videoPreviewLoading)
  videoPreviewGeneration += 1
  videoPreviewOpening = false
  videoPreviewActive = false
  videoPreviewDisposed = disposed
}

async function openVideo(msg) {
  if (videoPreviewOpening || videoPreviewActive) return
  if (videoPreviewDisposed || !videoPreviewVisible) return
  const owner = getIMUserID()
  const session = getAuthSessionID()
  const conversationID = currentConversation.value?.conversationID
  if (!owner || !conversationID) return
  const generation = ++videoPreviewGeneration
  const current = () => !videoPreviewDisposed
    && generation === videoPreviewGeneration
    && owner === getIMUserID() && session === getAuthSessionID()
    && conversationID === currentConversation.value?.conversationID
  videoPreviewOpening = true
  try {
    const remoteUrl = videoRemoteURL(msg)
    const resolvedRemoteUrl = resolveMediaURL(remoteUrl)
    const isIOSApp = isIOSVideoRuntime()
    let url = ''
    if (isIOSApp && isRemoteAttachmentURL(resolvedRemoteUrl)) {
      videoPreviewLoading = generation
      uni.showLoading({ title: '正在加载视频', mask: true })
      try {
        const cachedPath = await ensurePersistentAttachment('video', remoteUrl, videoFileName(msg, resolvedRemoteUrl))
        if (!current()) return
        if (cachedPath && isLocalFileURL(cachedPath) && await isExistingLocalFile(cachedPath)) {
          if (!current()) return
          url = cachedPath
        }
      } catch (error) {
        if (current()) logChatMediaFailure('video-preview-cache', error)
      } finally {
        clearVideoPreviewLoading(generation)
      }
    } else if (isRemoteAttachmentURL(resolvedRemoteUrl)) {
      videoPreviewLoading = generation
      uni.showLoading({ title: '正在加载视频', mask: true })
      try {
        // Non-iOS runtimes keep using the managed cache for stable playback.
        url = await ensurePersistentAttachment('video', remoteUrl, videoFileName(msg, resolvedRemoteUrl))
      } catch (error) {
        if (!current()) return
        uni.showToast({ title: '视频下载失败', icon: 'none' })
        return
      } finally {
        clearVideoPreviewLoading(generation)
      }
    }
    if (!current()) return
    if (!url && isResourceSending(msg)) {
      const localPath = msg?.localMediaPath || videoLocalPath(msg)
      if (localPath && await isExistingLocalFile(localPath)) url = resolveMediaURL(localPath)
    }
    if (!current() || !videoPreviewVisible) return
    if (!url) {
      uni.showToast({ title: isIOSApp ? '历史视频缓存失败，请重试' : '视频地址不可用', icon: 'none' })
      return
    }
    const poster = videoPosterURL(msg)
    videoPreviewActive = true
    await new Promise((resolve, reject) => {
      uni.navigateTo({
        url: `/pages/conversation/videoPreview/index?url=${encodeURIComponent(url)}&poster=${encodeURIComponent(poster)}`,
        events: {
          videoAction: ({ action, url: previewURL }) => {
            if (!current()) return
            if (action === 'quote') beginQuote(msg)
            else if (action === 'forward') forwardMessage(msg)
            else if (action === 'favorite') favoriteMessage(msg)
            else if (action === 'save') saveVideoToAlbum(msg, previewURL)
          },
        },
        success: (result) => {
          try {
            if (current()) result?.eventChannel?.emit('videoPreviewMessage', {
              message: JSON.parse(JSON.stringify(msg || {})),
            })
          } catch (error) {
            if (current()) logChatMediaFailure('video-preview-context', error)
          } finally {
            resolve()
          }
        },
        fail: reject,
      })
    })
  } catch (error) {
    if (!current()) return
    videoPreviewActive = false
    uni.showToast({ title: '无法打开视频', icon: 'none' })
  } finally {
    clearVideoPreviewLoading(generation)
    if (generation === videoPreviewGeneration) videoPreviewOpening = false
  }
}

async function saveVideoToAlbum(msg, previewURL = '') {
  const remoteURL = String(resolveMediaURL(videoRemoteURL(msg) || '') || '').trim()
  const isIOSApp = isIOSVideoRuntime()
  let source = String(previewURL || videoDisplayURL(msg) || remoteURL || '').trim()
  if (!source) {
    uni.showToast({ title: '视频地址不可用', icon: 'none' })
    return
  }
  // #ifndef APP-PLUS
  uni.showToast({ title: '当前平台不支持保存到相册', icon: 'none' })
  return
  // #endif
  uni.showLoading({ title: '正在保存', mask: true })
  try {
    let filePath = source
    // iOS history messages contain the sender's old sandbox videoPath.
    // A remote videoUrl is the only stable source after reinstalling the app.
    const sourceIsReadableLocal = isLocalFileURL(filePath) && await isExistingLocalFile(filePath)
    if (isIOSApp && remoteURL && !sourceIsReadableLocal) {
      try {
        // History loading may already be warming this exact cache entry.
        // Await the same deduplicated task instead of downloading twice.
        const cachedPath = await ensurePersistentAttachment('video', remoteURL, videoFileName(msg, remoteURL))
        filePath = cachedPath && isLocalFileURL(cachedPath) && await isExistingLocalFile(cachedPath)
          ? cachedPath
          : await downloadVideoForAlbum(remoteURL, msg)
      } catch {
        filePath = await downloadVideoForAlbum(remoteURL, msg)
      }
    } else if (isLocalFileURL(filePath) && !sourceIsReadableLocal) {
      filePath = remoteURL
    }
    if (!isIOSApp && remoteURL && !isLocalFileURL(filePath)) {
      const cachedPath = await ensurePersistentAttachment('video', remoteURL, videoFileName(msg, remoteURL))
      if (cachedPath && isLocalFileURL(cachedPath) && await isExistingLocalFile(cachedPath)) filePath = cachedPath
    }
    if (!filePath) throw new Error('视频地址不可用')
    if (!isLocalFileURL(filePath)) {
      filePath = await downloadVideoForAlbum(resolveMediaURL(filePath), msg)
    }
    if (isIOSApp && !sourceIsReadableLocal) {
      try {
        // Put history downloads in UniApp's persistent file directory before
        // handing them to Photos. This avoids passing a temporary/cache path
        // that iOS may reject even though the file is readable in the app.
        filePath = await persistVideoForAlbum(filePath)
      } catch (error) {
        logChatMediaFailure('video-album-persist', error)
      }
    }
    await saveVideoFileToPhotos(filePath, isIOSApp)
    uni.showToast({ title: '已保存到相册', icon: 'success' })
  } catch (error) {
    logChatMediaFailure('video-album-save', error)
    const message = /permission|denied|权限|拒绝/i.test(String(error?.errMsg || error?.message || ''))
      ? '请允许相册权限后重试'
      : '保存到相册失败'
    uni.showToast({ title: message, icon: 'none' })
  } finally {
    uni.hideLoading()
  }
}

function persistVideoForAlbum(filePath) {
  // #ifdef APP-PLUS
  if (!filePath || typeof uni.saveFile !== 'function') return Promise.resolve(filePath)
  return new Promise((resolve, reject) => {
    uni.saveFile({
      tempFilePath: filePath,
      success: (result) => resolve(result?.savedFilePath || filePath),
      fail: reject,
    })
  })
  // #endif
  return Promise.resolve(filePath)
}

async function saveVideoFileToPhotos(filePath, isIOSApp) {
  const candidates = [String(filePath || '')]
  if (isIOSApp) {
    const normalizedPath = normalizeNativeMediaPath(filePath)
    if (normalizedPath && normalizedPath !== filePath) candidates.push(normalizedPath)
  }
  let lastError = new Error('保存到相册失败')
  for (const candidate of [...new Set(candidates)].filter(Boolean)) {
    try {
      await new Promise((resolve, reject) => {
        uni.saveVideoToPhotosAlbum({ filePath: candidate, success: resolve, fail: reject })
      })
      return
    } catch (uniError) {
      lastError = uniError
      try {
        await saveToNativeGallery(candidate, uniError)
        return
      } catch (galleryError) {
        lastError = galleryError || uniError
      }
    }
  }
  throw lastError
}

function downloadVideoForAlbum(url, msg) {
  return new Promise((resolve, reject) => {
    uni.downloadFile({
      url: resolveMediaURL(url),
      success: async (result) => {
        const statusCode = Number(result?.statusCode || 0)
        const temporaryPath = String(result?.tempFilePath || '')
        if (statusCode < 200 || statusCode >= 300 || !temporaryPath) {
          reject(new Error(`视频下载失败(${statusCode})`))
          return
        }
        const remoteURL = String(resolveMediaURL(url) || '').trim()
        const fileName = videoFileName(msg, remoteURL)
        let albumPath = temporaryPath
        if (remoteURL) {
          try {
            // iOS Photos needs a local path with a real video extension.
            // Wait for the shared cache copy so a download temp name without
            // ".mp4" or ".mov" is never sent to plus.gallery.save.
            albumPath = await cacheLocalAttachment({
              kind: 'video',
              localPath: temporaryPath,
              remoteUrl: remoteURL,
              fileName,
            }) || temporaryPath
            rememberCachedAttachment('video', remoteURL, albumPath)
          } catch (error) {
            logChatMediaFailure('video-download-cache', error)
          }
        }
        resolve(albumPath)
      },
      fail: reject,
    })
  })
}

function videoFileName(msg, remoteURL = '') {
  const video = historicalVideoElement(msg)
  const declaredType = String(video?.videoType || video?.video_type || '')
    .split(/[\/.;?#]/)
    .filter(Boolean)
    .pop()
    .toLowerCase()
  const urlType = String(remoteURL || '')
    .split(/[?#]/)[0]
    .match(/\.([a-z0-9]{2,8})$/i)?.[1]
    ?.toLowerCase()
  const supportedTypes = new Set(['mp4', 'mov', 'm4v', '3gp', 'avi', 'webm', 'mpeg', 'mpg'])
  const extension = [declaredType, urlType].find((value) => supportedTypes.has(value)) || 'mp4'
  return `video.${extension}`
}

function saveToNativeGallery(filePath, previousError) {
  // #ifdef APP-PLUS
  if (typeof plus === 'undefined' || !plus.gallery?.save) return Promise.reject(previousError)
  return new Promise((resolve, reject) => {
    plus.gallery.save(filePath, resolve, (error) => reject(error || previousError))
  })
  // #endif
  return Promise.reject(previousError)
}

function normalizeNativeMediaPath(value) {
  let path = String(value || '')
  // iOS gallery APIs require the current installation's absolute path.
  // UniApp commonly returns _doc/... for files under PRIVATE_DOC.
  // #ifdef APP-PLUS
  if (typeof plus !== 'undefined' && plus.os?.name === 'iOS' && plus.io) {
    if (/^\/?_(?:doc|documents|downloads)\//i.test(path)) {
      try { path = plus.io.convertLocalFileSystemURL(path.replace(/^\//, '')) || path } catch {}
    }
    if (/^file:\/\//i.test(path)) {
      try { path = decodeURI(path) } catch {}
    }
  }
  // #endif
  return path
}

async function saveImageToAlbum(msg, previewURL = '') {
  const remoteURL = String(resolveMediaURL(imageRemoteURL(msg) || '') || '').trim()
  let source = String(previewURL || imageDisplayURL(msg) || remoteURL || '').trim()
  if (!source) {
    uni.showToast({ title: '图片地址不可用', icon: 'none' })
    return
  }
  // #ifndef APP-PLUS
  uni.showToast({ title: '当前平台不支持保存到相册', icon: 'none' })
  return
  // #endif
  uni.showLoading({ title: '正在保存', mask: true })
  try {
    let filePath = source
    if (isLocalFileURL(filePath) && !(await isExistingLocalFile(filePath))) {
      filePath = remoteURL
    }
    if (!filePath || !isRemoteAttachmentURL(resolveMediaURL(filePath))) {
      if (!isLocalFileURL(filePath)) throw new Error('图片地址不可用')
    }
    if (!isLocalFileURL(filePath)) {
      filePath = await new Promise((resolve, reject) => {
        uni.downloadFile({
          url: resolveMediaURL(filePath),
          success: (result) => {
            if (Number(result?.statusCode || 200) >= 200 && Number(result?.statusCode || 200) < 400 && result?.tempFilePath) resolve(result.tempFilePath)
            else reject(new Error('图片下载失败'))
          },
          fail: reject,
        })
      })
    }
    await new Promise((resolve, reject) => {
      uni.saveImageToPhotosAlbum({ filePath, success: resolve, fail: reject })
    })
    uni.showToast({ title: '已保存到相册', icon: 'success' })
  } catch (error) {
    logChatMediaFailure('image-album-save', error)
    const message = /permission|denied|权限|拒绝/i.test(String(error?.errMsg || error?.message || ''))
      ? '请允许相册权限后重试'
      : '保存到相册失败'
    uni.showToast({ title: message, icon: 'none' })
  } finally {
    uni.hideLoading()
  }
}

async function isExistingLocalFile(path) {
  // #ifdef APP-PLUS
  return new Promise((resolve) => {
    try {
      plus.io.resolveLocalFileSystemURL(path, () => resolve(true), () => resolve(false))
    } catch {
      resolve(false)
    }
  })
  // #endif
  return true
}

function attachmentProgressVisible(msg) {
  return isResourceSending(msg)
}

function previewImage(msg) {
  if (isImageUnavailable(msg)) return
  const url = imageDisplayURL(msg)
  if (!url) return
  uni.navigateTo({
    url: `/pages/conversation/imagePreview/index?url=${encodeURIComponent(url)}`,
    events: {
      imageAction: ({ action, url: previewURL }) => {
        if (action === 'quote') beginQuote(msg)
        else if (action === 'forward') forwardMessage(msg)
        else if (action === 'favorite') favoriteMessage(msg)
        else if (action === 'save') saveImageToAlbum(msg, previewURL)
      },
    },
    success: (result) => {
      result?.eventChannel?.emit('imagePreviewMessage', {
        message: JSON.parse(JSON.stringify(msg || {})),
      })
    },
    fail: () => uni.previewImage({ urls: [url] }),
  })
}

function resolveMediaURL(value) {
  return typeof config !== 'undefined' ? config.resolveMediaUrl(value) : value
}

function imageMessageID(msg) {
  return msg.clientMsgID || msg.serverMsgID || msg.pictureElem?.sourcePicture?.url || ''
}

function isImageUnavailable(msg) {
  const id = imageMessageID(msg)
  const url = imageDisplayURL(msg)
  return !url || (Boolean(id) && unavailableImageIDs.value.has(id))
}

function markImageUnavailable(msg) {
  if (isResourceSending(msg)) return
  const id = imageMessageID(msg)
  if (!id || unavailableImageIDs.value.has(id)) return
  unavailableImageIDs.value = new Set([...unavailableImageIDs.value, id])
}

function voiceMessageID(msg) {
  return msg.clientMsgID || msg.serverMsgID || msg.soundElem?.sourceUrl || msg.soundElem?.soundPath || ''
}

function isMessageMentioningMe(msg) {
  const selfUserID = getLoginUserIDSync()
  if (!isGroup.value || !selfUserID || msg?.sendID === selfUserID || !msg?.atTextElem) return false
  if (msg.atTextElem.isAtSelf === true) return true
  return Array.isArray(msg.atTextElem.atUserList) && msg.atTextElem.atUserList.includes(selfUserID)
}

function normalizeVoiceSeconds(value, fallback = 0) {
  const seconds = Number(value)
  return Number.isFinite(seconds) && seconds >= 0 ? seconds : fallback
}

function voiceDurationSeconds(msg) {
  return normalizeVoiceSeconds(msg.soundElem?.duration)
}

function isVoicePlayback(msg, state) {
  return voicePlayback.value.messageID === voiceMessageID(msg) && voicePlayback.value.state === state
}

function voiceProgressFor(msg) {
  if (voicePlayback.value.messageID !== voiceMessageID(msg)) return 0
  return Math.min(100, normalizeVoiceSeconds(voicePlayback.value.progress))
}

function voiceDurationText(msg) {
  const active = voicePlayback.value.messageID === voiceMessageID(msg)
  const current = active ? normalizeVoiceSeconds(voicePlayback.value.currentTime) : 0
  const duration = normalizeVoiceSeconds(active ? voicePlayback.value.duration : 0) || voiceDurationSeconds(msg)
  if (!duration) return active ? `${formatVoiceClock(current)} / --:--` : '--:--'
  return active && current > 0 ? `${formatVoiceClock(current)} / ${formatVoiceClock(duration)}` : formatVoiceClock(duration)
}

function isVoicePlaybackActive(msg) {
  return voicePlayback.value.messageID === voiceMessageID(msg)
    && ['loading', 'playing', 'paused'].includes(voicePlayback.value.state)
}

function voicePlaybackStatusText(msg) {
  if (!isVoicePlayback(msg, voicePlayback.value.state)) return '点击播放'
  if (voicePlayback.value.state === 'loading') return '正在加载…'
  if (voicePlayback.value.state === 'playing') return '播放中'
  if (voicePlayback.value.state === 'paused') return '已暂停'
  return '点击播放'
}

function voicePlaybackLabel(msg) {
  if (isVoicePlayback(msg, 'playing')) return '暂停语音'
  if (isVoicePlayback(msg, 'paused')) return '继续播放语音'
  if (isVoicePlayback(msg, 'error')) return '重试播放语音'
  const duration = voiceDurationSeconds(msg)
  return duration ? `播放语音，时长 ${Math.ceil(duration)} 秒` : '播放语音，时长未知'
}

function voiceWaveBarStyle(msg, bar) {
  const played = voiceProgressFor(msg) >= (bar / 12) * 100
  return { opacity: played ? 1 : 0.32 }
}

function releaseVoiceAudioContext(context) {
  if (!context) return
  try { context.stop() } catch {}
  try { context.destroy() } catch {}
  if (voiceAudioContext === context) voiceAudioContext = null
}

function resetVoicePlaybackState(messageID = '') {
  voicePlayback.value = { messageID, state: 'idle', progress: 0, currentTime: 0, duration: 0, error: '' }
}

function cleanupVoicePlayback(resetState = true) {
  voicePlaybackRequestID += 1
  releaseVoiceAudioContext(voiceAudioContext)
  if (resetState) resetVoicePlaybackState()
}

function stopVoicePlayback(msg) {
  if (voicePlayback.value.messageID !== voiceMessageID(msg)) return
  cleanupVoicePlayback()
}

function markVoicePlaybackError(context, messageID, error) {
  releaseVoiceAudioContext(context)
  voicePlayback.value = {
    ...voicePlayback.value,
    messageID,
    state: 'error',
    error: error?.errMsg || error?.message || '播放失败',
  }
}

function resolveVoicePlaybackSource(url) {
  // #ifdef APP-PLUS
  if (/^https?:\/\//i.test(url)) {
    return ensurePersistentAttachment('audio', url, 'voice.mp3')
  }
  // #endif
  return Promise.resolve(url)
}

function createVoiceAudioContext(source) {
  // #ifdef APP-PLUS
  if (typeof plus !== 'undefined' && plus.audio?.createPlayer) {
    return createPlusVoiceAudioContext(source)
  }
  // #endif
  const context = uni.createInnerAudioContext()
  context.src = source
  return context
}

// #ifdef APP-PLUS
function createPlusVoiceAudioContext(source) {
  const player = plus.audio.createPlayer(source)
  const callbacks = {}
  let timer = null
  let started = false
  let stopped = false
  let canPlayReported = false

  const clearProgressTimer = () => {
    if (timer) clearInterval(timer)
    timer = null
  }
  const updateProgress = () => {
    try {
      const position = Number(player.getPosition?.() || 0)
      const duration = Number(player.getDuration?.() || 0)
      if (Number.isFinite(position) && position >= 0) context.currentTime = position
      if (Number.isFinite(duration) && duration > 0) {
        context.duration = duration
        if (!canPlayReported) {
          canPlayReported = true
          callbacks.canplay?.()
        }
      }
      callbacks.timeupdate?.()
    } catch {}
  }
  const startProgressTimer = () => {
    clearProgressTimer()
    updateProgress()
    timer = setInterval(updateProgress, 250)
  }

  const context = {
    src: source,
    autoplay: false,
    obeyMuteSwitch: false,
    currentTime: 0,
    duration: 0,
    onCanplay: (callback) => { callbacks.canplay = callback },
    onPlay: (callback) => { callbacks.play = callback },
    onPause: (callback) => { callbacks.pause = callback },
    onTimeUpdate: (callback) => { callbacks.timeupdate = callback },
    onEnded: (callback) => { callbacks.ended = callback },
    onError: (callback) => { callbacks.error = callback },
    play() {
      stopped = false
      if (started) {
        player.resume()
        callbacks.play?.()
        startProgressTimer()
        return
      }
      started = true
      player.play(() => {
        clearProgressTimer()
        if (!stopped) callbacks.ended?.()
      }, (error) => {
        clearProgressTimer()
        callbacks.error?.(error)
      })
      callbacks.play?.()
      startProgressTimer()
    },
    pause() {
      player.pause()
      clearProgressTimer()
      callbacks.pause?.()
    },
    stop() {
      stopped = true
      clearProgressTimer()
      try { player.stop() } catch {}
    },
    destroy() {
      stopped = true
      clearProgressTimer()
      try { player.stop() } catch {}
    },
  }
  return context
}
// #endif

async function playVoice(msg) {
  const url = resolveMediaURL(msg.soundElem?.sourceUrl || msg.soundElem?.soundPath)
  const messageID = voiceMessageID(msg)
  if (!url || !messageID) return

  if (voicePlayback.value.messageID === messageID && voiceAudioContext) {
    if (voicePlayback.value.state === 'playing' || voicePlayback.value.state === 'loading') {
      try { voiceAudioContext.pause() } catch {}
      voicePlayback.value.state = 'paused'
      return
    }
    if (voicePlayback.value.state === 'paused') {
      voicePlayback.value.state = 'loading'
      try {
        const resumeResult = voiceAudioContext.play()
        resumeResult?.catch?.((error) => markVoicePlaybackError(voiceAudioContext, messageID, error))
      } catch (error) {
        markVoicePlaybackError(voiceAudioContext, messageID, error)
      }
      return
    }
  }

  cleanupVoicePlayback(false)
  const requestID = ++voicePlaybackRequestID
  voicePlayback.value = {
    messageID,
    state: 'loading',
    progress: 0,
    currentTime: 0,
    duration: voiceDurationSeconds(msg),
    error: '',
  }

  let playbackSource
  try {
    playbackSource = await resolveVoicePlaybackSource(url)
  } catch (error) {
    if (requestID === voicePlaybackRequestID) markVoicePlaybackError(null, messageID, error)
    return
  }
  if (requestID !== voicePlaybackRequestID || voicePlayback.value.messageID !== messageID) return

  const context = createVoiceAudioContext(playbackSource)
  voiceAudioContext = context
  context.autoplay = false
  context.obeyMuteSwitch = false
  context.onCanplay?.(() => {
    if (voiceAudioContext !== context) return
    const duration = normalizeVoiceSeconds(context.duration) || normalizeVoiceSeconds(voicePlayback.value.duration)
    voicePlayback.value = { ...voicePlayback.value, duration }
  })
  context.onPlay?.(() => {
    if (voiceAudioContext === context) voicePlayback.value.state = 'playing'
  })
  context.onPause?.(() => {
    if (voiceAudioContext === context) voicePlayback.value.state = 'paused'
  })
  context.onTimeUpdate?.(() => {
    if (voiceAudioContext !== context) return
    const currentTime = normalizeVoiceSeconds(context.currentTime)
    const duration = normalizeVoiceSeconds(context.duration) || normalizeVoiceSeconds(voicePlayback.value.duration)
    const progress = duration > 0 ? Math.min(100, (currentTime / duration) * 100) : 0
    voicePlayback.value = { ...voicePlayback.value, currentTime, duration, progress }
  })
  context.onEnded?.(() => {
    releaseVoiceAudioContext(context)
    resetVoicePlaybackState(messageID)
  })
  context.onError?.((error) => markVoicePlaybackError(context, messageID, error))
  try {
    const playResult = context.play()
    playResult?.catch?.((error) => markVoicePlaybackError(context, messageID, error))
  } catch (error) {
    markVoicePlaybackError(context, messageID, error)
  }
}

async function openFile(msg) {
  if (fileOpenInProgress) return
  const remoteUrl = resolveMediaURL(msg.fileElem?.sourceUrl || '')
  let url = cachedAttachmentPath('file', remoteUrl)
    || resolveMediaURL(msg.fileElem?.sourceUrl || msg.fileElem?.filePath)
  if (!url) {
    uni.showToast({ title: '文件地址不可用', icon: 'none' })
    return
  }
  if (typeof window !== 'undefined') {
    window.open(url, '_blank', 'noopener,noreferrer')
    return
  }

  fileOpenInProgress = true
  uni.showLoading({ title: isLocalFileURL(url) ? '正在打开文件' : '正在下载文件', mask: true })
  try {
    if (!isLocalFileURL(url)) {
      url = await ensurePersistentAttachment('file', remoteUrl || url, msg.fileElem?.fileName || '')
    }
    const localPath = normalizeOpenDocumentPath(url)
    if (!localPath) throw new Error('文件地址不可用')
    await openLocalDocument(localPath)
  } catch (error) {
    uni.showToast({ title: error?.message || '文件打开失败', icon: 'none' })
  } finally {
    fileOpenInProgress = false
    uni.hideLoading()
  }
}

function isLocalFileURL(value) {
  return /^(?:file:\/\/|\/|_doc\/|_downloads\/|_documents\/)/i.test(String(value || ''))
}

function normalizeOpenDocumentPath(value) {
  const url = String(value || '')
  if (!url) return ''
  // #ifdef APP-PLUS
  if (typeof plus !== 'undefined' && plus.os?.name === 'iOS' && plus.io) {
    if (/^\/?_(?:doc|documents|downloads)\//i.test(url)) {
      try { return plus.io.convertLocalFileSystemURL(url.replace(/^\//, '')) || url }
      catch { return url }
    }
  }
  // #endif
  return url
}

function openLocalDocument(filePath) {
  return new Promise((resolve, reject) => {
    const options = {
      filePath,
      showMenu: true,
      success: resolve,
      fail: reject,
    }
    // iOS 26 can assert inside UIActivityViewController when the share menu
    // is presented from the Weex bridge thread. Preview the document directly
    // and leave sharing to the system preview's own controls.
    // #ifdef APP-PLUS
    if (typeof plus !== 'undefined' && plus.os?.name === 'iOS') options.showMenu = false
    // #endif
    const extension = String(filePath || '').split(/[?#]/)[0].match(/\.([a-z0-9]{1,10})$/i)?.[1]
    if (extension) options.fileType = extension.toLowerCase()
    uni.openDocument(options)
  })
}

function formatFileSize(size) {
  const bytes = Number(size || 0)
  if (bytes < 1024) return `${bytes} B`
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`
  return `${(bytes / 1024 / 1024).toFixed(1)} MB`
}

async function resendMessage(msg) {
  if (!await ensureGroupSendAllowed()) return
  const source = attachmentRetrySources.get(msg.clientMsgID)
  if (isResourceMessage(msg) && source) {
    let activeClientMsgID = msg.clientMsgID
    try {
      const previousClientMsgID = msg.clientMsgID
      const rebuilt = await rebuildAttachmentMessage(source)
      activeClientMsgID = rebuilt.clientMsgID
      attachmentRetrySources.delete(previousClientMsgID)
      rememberAttachmentSource(rebuilt, source)
      messageStore.updateOneMessage(previousClientMsgID, {
        ...rebuilt,
        status: 1,
        uploadProgress: 0,
        localMediaPath: resourceLocalPath(rebuilt),
      })
      await sendMessage(rebuilt, false)
    } catch (error) {
      messageStore.updateOneMessage(activeClientMsgID, { status: 3 })
      uni.showToast({ title: error?.message || '附件重发失败', icon: 'none' })
    }
    return
  }
  messageStore.updateOneMessage(msg.clientMsgID, { status: 1, uploadProgress: 0 })
  await sendMessage(msg, false)
}

function messageTextForClipboard(msg) {
  const content = msg?.textElem?.content
  if (typeof content === 'string') return content
  if (typeof content?.text === 'string') return content.text
  if (typeof msg?.atTextElem?.text === 'string') return msg.atTextElem.text
  return ''
}

function onLongPress(msg) {
  if (messageGesture.key === messageGestureKey(msg) && messageGesture.moved) return

  const items = []
  if (msg.contentType === MessageType.Text || msg.contentType === MessageType.AtText) {
    items.push('复制')
  }
  if (msg.contentType !== MessageType.Revoke) {
    items.push('引用', '转发', '收藏')
  }
  if (isSelf(msg)) {
    items.push('撤回')
  } else if (isGroupManager.value && msg.contentType !== MessageType.Revoke) {
    items.push('管理员撤回')
  }
  items.push('删除')
  if (!isSelf(msg)) {
    items.push('举报')
  }

  if (items.length === 0) return

  uni.showActionSheet({
    itemList: items,
    success: async (res) => {
      const action = items[res.tapIndex]
      if (action === '复制') {
        uni.setClipboardData({
          data: messageTextForClipboard(msg),
          success: () => uni.showToast({ title: '已完整复制', icon: 'success' }),
          fail: () => uni.showToast({ title: '复制失败，请重试', icon: 'none' }),
        })
      } else if (action === '引用') {
        beginQuote(msg)
      } else if (action === '转发') {
        forwardMessage(msg)
      } else if (action === '收藏') {
        favoriteMessage(msg)
      } else if (action === '撤回' || action === '管理员撤回') {
        if (action === '管理员撤回') {
          const confirmed = await new Promise((resolve) => {
            uni.showModal({
              title: '管理员撤回',
              content: `确定撤回 ${msg.senderNickname || '该成员'} 的这条群消息吗？`,
              confirmText: '撤回',
              confirmColor: '#ee0a24',
              success: (result) => resolve(Boolean(result.confirm)),
              fail: () => resolve(false),
            })
          })
          if (!confirmed) return
        }
        try {
          await revokeMessage({
            conversationID: currentConversation.value.conversationID,
            clientMsgID: msg.clientMsgID,
          })
          const revokerUserID = getLoginUserIDSync()
          messageStore.updateOneMessage(msg.clientMsgID, {
            contentType: MessageType.Revoke,
            revokerUserID,
            revokerNickname: userStore.selfInfo?.nickname || conversationStore.currentMemberInGroup?.nickname || '',
            sourceMessageSenderNickname: msg.senderNickname || '',
            isAdminRevoke: action === '管理员撤回',
          })
        } catch (e) {
          const title = action === '管理员撤回' ? '无权撤回该消息或消息已过期' : '撤回失败'
          uni.showToast({ title, icon: 'none' })
        }
      } else if (action === '删除') {
        try {
          await deleteMessage({
            conversationID: currentConversation.value.conversationID,
            clientMsgID: msg.clientMsgID,
          })
          messageStore.removeMessage(msg.clientMsgID)
        } catch (e) {
          uni.showToast({ title: '删除失败', icon: 'none' })
        }
      } else if (action === '举报') {
        reportMessage(msg)
      }
    },
  })
}

async function favoriteMessage(msg) {
  const conversation = currentConversation.value
  if (!conversation?.conversationID) return
  const snapshot = JSON.parse(JSON.stringify(msg || {}))
  delete snapshot.localMediaPath
  delete snapshot.uploadProgress
  try {
    await addFavorite({
      source_message_id: msg.serverMsgID || msg.clientMsgID,
      source_conversation_id: conversation.conversationID,
      source_conversation_type: conversation.conversationType,
      source_conversation_name: conversation.showName || conversation.groupName || '',
      sender_id: msg.sendID || '',
      sender_name: msg.senderNickname || '',
      sender_face_url: msg.senderFaceUrl || '',
      content_type: Number(msg.contentType || 0),
      content_summary: getMessagePreview(msg),
      message_snapshot: snapshot,
    })
    uni.showToast({ title: '已收藏', icon: 'success' })
  } catch (error) {
    uni.showToast({ title: '收藏失败', icon: 'none' })
  }
}

function beginQuote(msg) {
  quotedMessage.value = msg
  showActionBar.value = false
  showEmoji.value = false
}

function cancelQuote() {
  quotedMessage.value = null
}

function normalizeMessage(value) {
  let current = value
  for (let i = 0; i < 2 && typeof current === 'string'; i += 1) {
    try { current = JSON.parse(current) } catch (e) { break }
  }
  return current && typeof current === 'object' ? current : null
}

function getMessagePreview(value) {
  const message = normalizeMessage(value)
  if (!message) return '[消息]'
  const preview = parseMessageByType(message)
  if (typeof preview === 'string') return preview.slice(0, 80)
  return String(preview?.text || '[消息]').slice(0, 80)
}

function getQuoteAuthor(value) {
  const message = normalizeMessage(value)
  if (!message) return '消息'
  if (message.sendID === getLoginUserIDSync()) return '你'
  return message.senderNickname || message.sendID || '用户'
}

function forwardMessage(msg) {
  uni.navigateTo({
    url: '/pages/common/contactChoose/index?mode=forward',
    events: {
      onChoose: async (data) => {
        const targets = data.selected || []
        if (!targets.length) return
        uni.showLoading({ title: '正在转发' })
        let successCount = 0
        for (const target of targets) {
          const isGroupTarget = target.targetType === 'group' || Boolean(target.groupID)
          const targetID = target.targetID || target.groupID || target.friendUserID || target.userID
          if (!targetID) continue
          try {
            const sessionType = isGroupTarget ? SessionType.Group : SessionType.Single
            await getOneConversation({ sourceID: targetID, sessionType })
            const forwarded = await createForwardMessage(msg)
            await sdkSendMessage({
              recvID: isGroupTarget ? '' : targetID,
              groupID: isGroupTarget ? targetID : '',
              message: forwarded,
              offlinePushInfo: {
                title: '新消息',
                desc: '[转发消息]',
                iOSPushSound: 'linkx-message.wav',
                ex: JSON.stringify({
                  conversationID: isGroupTarget ? `sg_${targetID}` : '',
                  conversationType: sessionType,
                  userID: isGroupTarget ? '' : targetID,
                  groupID: isGroupTarget ? targetID : '',
                }),
              },
            })
            successCount += 1
          } catch (e) {
          }
        }
        uni.hideLoading()
        if (successCount > 0) {
          await conversationStore.getConversationList(0, true)
          uni.showToast({ title: `已转发到${successCount}个会话`, icon: 'success' })
        } else {
          uni.showToast({ title: '转发失败', icon: 'none' })
        }
      },
    },
  })
}

function reportMessage(msg) {
  uni.showModal({
    title: '举报消息',
    editable: true,
    placeholderText: '请填写举报原因',
    success: async (res) => {
      if (!res.confirm || !res.content?.trim()) return
      try {
        await submitReport({
          target_type: 'message',
          target_id: msg.clientMsgID || msg.serverMsgID,
          reason: res.content.trim().slice(0, 100),
          description: res.content.trim(),
          snapshot: {
            sender_id: msg.sendID,
            sender_nickname: msg.senderNickname || '',
            conversation_id: currentConversation.value?.conversationID || '',
            content_type: msg.contentType,
            text: msg.textElem?.content?.text || msg.textElem?.content || msg.atTextElem?.text || '',
          },
        })
        uni.showToast({ title: '举报已提交', icon: 'success' })
      } catch (e) {}
    },
  })
}

function goSettings() {
  const conv = currentConversation.value
  if (conv.conversationType === SessionType.Group) {
    uni.navigateTo({ url: '/pages/conversation/groupSettings/index' })
  } else {
    uni.navigateTo({ url: '/pages/conversation/singleSettings/index' })
  }
}

function goUserCard(userID) {
  if (!userID) return
  const query = [`user_id=${encodeURIComponent(userID)}`]
  const groupID = currentConversation.value?.groupID || ''
  if (isGroup.value && groupID) {
    query.push('source=group', `group_id=${encodeURIComponent(groupID)}`)
  }
  uni.navigateTo({ url: `/pages/common/userCard/index?${query.join('&')}` })
}

function toggleEmoji() {
  if (showEmoji.value) {
    showEmoji.value = false
    showActionBar.value = false
    nextTick(() => { composerFocused.value = true })
    return
  }
  hideComposerKeyboard()
  showEmoji.value = true
  showActionBar.value = false
}

function insertEmoji(emoji) {
  inputText.value += emoji
}

function clampComposerHeight(height) {
  const next = Math.ceil(Number(height) || COMPOSER_MIN_HEIGHT)
  return Math.min(COMPOSER_MAX_HEIGHT, Math.max(COMPOSER_MIN_HEIGHT, next))
}

function resetComposerHeight() {
  composerHeight.value = COMPOSER_MIN_HEIGHT
}

function handleComposerLineChange(event) {
  composerHeight.value = clampComposerHeight(event?.detail?.height)
}

function handleComposerInput(event) {
  const nextValue = String(event?.detail?.value ?? inputText.value ?? '')
  inputText.value = nextValue
  if (!nextValue) resetComposerHeight()
  if (isGroup.value && /(^|\s)@$/.test(nextValue)) openMentionPicker()
}

function handleComposerFocus() {
  composerFocused.value = true
  showActionBar.value = false
  showEmoji.value = false
}

function handleComposerKeydown(event) {
  // #ifdef H5
  if (event?.key === 'Enter' && !event.shiftKey && !/Android|iPhone|iPad|Mobile/i.test(navigator.userAgent || '')) {
    event.preventDefault?.()
    sendText()
  }
  // #endif
}

function handleKeyboardHeightChange(event) {
  keyboardHeight.value = Math.max(0, Number(event?.height || 0))
  if (keyboardHeight.value === 0) composerFocused.value = false
}

function hideComposerKeyboard() {
  if (!composerFocused.value && keyboardHeight.value <= 0) return
  composerFocused.value = false
  uni.hideKeyboard?.()
}

function handleMessageListTouchStart(event) {
  listTouchStartY.value = Number(event?.touches?.[0]?.clientY || 0)
}

function handleMessageListTouchMove(event) {
  const currentY = Number(event?.touches?.[0]?.clientY || 0)
  if (!listTouchStartY.value || Math.abs(currentY - listTouchStartY.value) < 12) return
  hideComposerKeyboard()
  showActionBar.value = false
  showEmoji.value = false
  listTouchStartY.value = currentY
}

function openGroupInvite() {
  const groupID = currentConversation.value?.groupID
  if (!groupID || !isGroup.value) return
  showActionBar.value = false
  uni.navigateTo({ url: `/pages/conversation/groupMembers/index?mode=invite&groupID=${encodeURIComponent(groupID)}` })
}

function toggleActionBar() {
  hideComposerKeyboard()
  showActionBar.value = !showActionBar.value
  if (showActionBar.value) showEmoji.value = false
}

async function sendSticker(sticker) {
  try {
    const payload = createStickerPayload(sticker)
    const message = await createCustomMessage(
      JSON.stringify(payload),
      payload.protocol,
      `[表情] ${payload.name}`,
    )
    await sendMessage(message)
  } catch (error) {
    uni.showToast({ title: '表情发送失败', icon: 'none' })
  }
}

function isStickerMessage(message) {
  return isStickerCustomMessage(message)
}

function stickerData(message) {
  const payload = getCustomMessageData(message)
  return getStickerByID(payload.sticker_id) || payload || {}
}

async function openMentionPicker() {
  const groupID = currentConversation.value?.groupID
  if (!groupID) return
  showActionBar.value = false
  showEmoji.value = false
  mentionKeyword.value = ''
  showMentionPicker.value = true
  mentionLoading.value = true
  try {
    const res = await getGroupMemberList({
      groupID,
      filter: 0,
      offset: 0,
      count: 500,
    })
    const data = res?.data || res
    const members = Array.isArray(data) ? data : []
    mentionMembers.value = members.filter((member) => member.userID !== getLoginUserIDSync())
  } catch (error) {
    mentionMembers.value = []
    uni.showToast({ title: '群成员加载失败', icon: 'none' })
  } finally {
    mentionLoading.value = false
  }
}

function selectMentionMember(member) {
  const atUserID = member.userID
  const groupNickname = member.nickname || member.userID
  if (!atUserID) return
  mentionedUsers.value = mentionedUsers.value.filter((user) => !user.isAll)
  if (!mentionedUsers.value.some((user) => user.atUserID === atUserID)) {
    mentionedUsers.value.push({ atUserID, groupNickname })
  }
  const token = `@${groupNickname}`
  if (/(^|\s)@$/.test(inputText.value)) {
    inputText.value = inputText.value.replace(/@$/, `${token} `)
  } else if (!inputText.value.includes(token)) {
    const separator = inputText.value && !/\s$/.test(inputText.value) ? ' ' : ''
    inputText.value += `${separator}${token} `
  }
  closeMentionPicker()
}

async function selectMentionAll() {
  try {
    const atUserID = await getAtAllTag()
    mentionedUsers.value = [{ atUserID, groupNickname: '所有人', isAll: true }]
    const token = '@所有人'
    if (/(^|\s)@$/.test(inputText.value)) {
      inputText.value = inputText.value.replace(/@$/, `${token} `)
    } else if (!inputText.value.includes(token)) {
      const separator = inputText.value && !/\s$/.test(inputText.value) ? ' ' : ''
      inputText.value += `${separator}${token} `
    }
    closeMentionPicker()
  } catch {
    uni.showToast({ title: '当前版本暂不支持@所有人，请升级后重试', icon: 'none' })
  }
}

function closeMentionPicker() {
  showMentionPicker.value = false
  mentionKeyword.value = ''
}
</script>

<style scoped>
.chat-page :deep(.nav-bar) { color: var(--im-ink); border-bottom-color: rgba(7,38,112,.07); background: rgba(250,252,255,.96); box-shadow: 0 5rpx 18rpx rgba(7,38,112,.035); }
.chat-page :deep(.nav-title),
.chat-page :deep(.back-button) { color: var(--im-ink); }
.chat-page :deep(.nav-right) { width: auto; min-width: 44px; }
.official-chat-title { position: absolute; z-index: 0; left: calc(50% - 18rpx); max-width: calc(100% - 300rpx); display: flex; align-items: center; justify-content: center; gap: 6rpx; transform: translateX(-50%); pointer-events: none; white-space: nowrap; }
.official-chat-name { min-width: 0; overflow: hidden; color: var(--im-ink); font-size: 31rpx; font-weight: 600; text-overflow: ellipsis; white-space: nowrap; }
.chat-header-actions { display: flex; align-items: center; gap: 0; }
.chat-tool-button { display: flex; align-items: center; justify-content: center; min-width: 44px; min-height: 44px; width: 44px; height: 44px; border-radius: 50%; color: var(--im-ink); background: transparent; transition: transform .12s ease, background .12s ease; box-sizing: border-box; }
.chat-tool-button:active { transform: scale(.9); background: var(--im-primary-soft); }
.header-tool-icon { width: 22px; height: 22px; display: block; }
.chat-page {
  display: flex;
  flex-direction: column;
  height: 100vh;
  height: 100dvh;
  overflow: hidden;
  background: radial-gradient(circle at 90% 5%,rgba(23,71,255,.045),transparent 35%), var(--im-bg);
}

.group-announcement-banner { min-height:44px; margin:8px 12px 0; padding:0 12px; display:flex; align-items:center; gap:9px; flex:0 0 auto; border:1px solid #dbeafe; border-radius:14px; background:#eff6ff; box-sizing:border-box; }
.group-announcement-label { display:flex; align-items:center; gap:5px; flex:0 0 auto; color:#2563eb; font-size:12px; font-weight:600; }
.group-announcement-label image { width:16px; height:16px; }
.group-announcement-copy { min-width:0; flex:1; color:#334155; font-size:12px; line-height:18px; }
.group-announcement-chevron { width:15px; height:15px; flex:0 0 15px; opacity:.55; }
.group-announcement-banner:active { background:#dbeafe; }

.message-list {
  flex: 1;
  min-height: 0;
  overflow: hidden;
  display: flex;
  flex-direction: column;
  box-sizing: border-box;
  overscroll-behavior: contain;
}

.message-container {
  display: flex;
  flex-direction: column;
  width: 100%;
  padding: 30rpx 26rpx 42rpx;
  box-sizing: border-box;
}

.conversation-context-error,
.history-load-error,
.chat-empty-state { display: flex; flex-direction: column; align-items: center; justify-content: center; min-height: 180px; padding: 24px; text-align: center; }
.state-title { color: var(--im-ink); font-size: 17px; font-weight: 600; }
.state-description { margin-top: 8px; color: var(--im-muted); font-size: 14px; }
.state-retry { min-width: 124px; min-height: 44px; margin-top: 18px; padding: 0 20px; border: 0; border-radius: 14px; color: #fff; background: var(--im-primary); font-size: 15px; line-height: 44px; }
.state-retry::after { border: 0; }

.loading-more, .no-more {
  text-align: center;
  padding: 24rpx;
}

.loading-text, .no-more-text {
  font-size: 24rpx;
  color: #9d9a9e;
}

.time-divider {
  text-align: center;
  padding: 18rpx 0 14rpx;
}

.time-text {
  padding: 0 10rpx;
  border: 0;
  border-radius: 0;
  color: #8a99af;
  background: transparent;
  font-family: var(--linkx-font-sans);
  font-size: 20rpx;
  letter-spacing: .03em;
}

.notification-msg {
  text-align: center;
  padding: 12rpx 18rpx;
}

.notification-text {
  display: inline;
  padding: 0;
  border-radius: 0;
  color: #7e8ea7;
  background: transparent;
  font-size: 21rpx;
  line-height: 1.55;
}

.app-message-row {
  display: flex;
  flex-direction: column;
  width: 100%;
  margin-bottom: 24rpx;
}

.app-message-time {
  margin: 12rpx 0 16rpx;
  color: #8a99af;
  font-size: 20rpx;
  text-align: center;
}

.app-message-line {
  display: flex;
  align-items: flex-start;
  width: 100%;
  gap: 14rpx;
}

.app-message-line.is-self {
  justify-content: flex-end;
}

.app-message-line.is-notice {
  justify-content: center;
  align-items: center;
}

.app-message-avatar {
  flex: 0 0 72rpx;
}

.app-message-content {
  display: flex;
  flex-direction: column;
  align-items: flex-start;
  max-width: calc(84% - 86rpx);
  min-width: 0;
}

.app-message-content.is-self {
  align-items: flex-end;
}

.app-message-content.is-notice {
  align-items: center;
  max-width: 92%;
}

.app-message-sender {
  margin: 0 12rpx 7rpx;
  color: #74839a;
  font-size: 21rpx;
}

.app-message-bubble {
  max-width: 100%;
  padding: 20rpx 24rpx;
  border-radius: 8rpx;
  color: #10234a;
  background: #fff;
  box-shadow: 0 5rpx 18rpx rgba(25, 57, 112, .08);
  box-sizing: border-box;
}

.app-message-bubble.is-self {
  color: #fff;
  background: #1747ff;
}

.app-message-bubble.is-self.is-voice-resource {
  border: 1rpx solid rgba(23,71,255,.14);
  color: #214579;
  background: #fff;
}

.app-message-bubble.is-resource:not(.is-visual-resource) {
  min-width: 260rpx;
}

.app-message-bubble.is-visual-resource {
  padding: 0;
  overflow: hidden;
  background: transparent;
  box-shadow: none;
}

.app-message-bubble.is-call-record { min-width: 250rpx; }
.app-message-bubble.is-self.is-call-record {
  color: #17345f;
  background: linear-gradient(145deg,#edf3ff 0%,#e1ebff 100%);
}

.app-message-bubble.is-notice {
  padding: 8rpx 14rpx;
  color: #74839a;
  background: transparent;
  box-shadow: none;
}

.app-message-text {
  display: block;
  max-width: 100%;
  font-size: 29rpx;
  line-height: 1.55;
  white-space: pre-wrap;
  overflow-wrap: anywhere;
  word-break: break-word;
}

.app-message-status {
  min-height: 24rpx;
  margin-top: 6rpx;
  color: #8492a8;
  font-size: 19rpx;
}

.message-item {
  display: flex;
  align-items: flex-start;
  margin-bottom: 30rpx;
}
.message-item.is-latest,
.app-message-row.is-latest { animation: message-in .24s ease both; }

.message-item.is-self {
  justify-content: flex-end;
}

.message-body {
  max-width: 72%;
  margin: 0 16rpx;
  display: flex;
  flex-direction: column;
  flex-shrink: 0;
}

.message-item.is-self .message-body {
  align-items: flex-end;
  margin-left: 0;
  margin-right: 16rpx;
}

.sender-identity { display: flex; align-items: center; gap: 8rpx; margin-bottom: 8rpx; }
.sender-name {
  font-size: 24rpx;
  color: #8e8790;
}

.bubble {
  position: relative;
  padding: 18rpx 23rpx;
  border: 1rpx solid rgba(37,39,53,.055);
  border-radius: 8rpx 24rpx 24rpx 24rpx;
  color: #4f5058;
  background: rgba(255,255,255,.96);
  word-break: break-all;
  box-shadow: 0 16rpx 44rpx rgba(37,39,53,.06);
  transition: transform .16s ease, box-shadow .16s ease;
}

.bubble:active { transform: scale(.985); box-shadow: 0 8rpx 20rpx rgba(37,39,53,.05); }

.bubble-self {
  border: 1rpx solid rgba(21,88,255,.11);
  border-radius: 24rpx 8rpx 24rpx 24rpx;
  color: #17345f;
  background: linear-gradient(145deg,#edf3ff 0%,#e1ebff 100%);
  box-shadow: 0 8rpx 24rpx rgba(32,75,145,.08);
}

.bubble-face {
  background: transparent;
  padding: 4rpx;
  box-shadow: none;
}

.bubble-emoji-only {
  padding: 2rpx 4rpx;
  border: 0;
  background: transparent;
  box-shadow: none;
  backdrop-filter: none;
}

.bubble-emoji-only .msg-text { font-size: 44rpx; line-height: 1.35; }

.msg-text {
  color: inherit;
  font-size: 30rpx;
  line-height: 1.66;
}
.msg-call-record { min-width: 250rpx; display: flex; align-items: center; gap: 18rpx; }
.call-record-icon { width: 62rpx; height: 62rpx; display: flex; align-items: center; justify-content: center; border-radius: 50%; background: rgba(21,88,255,.1); }
.call-record-icon image { width: 32rpx; height: 32rpx; opacity: .82; }
.call-record-copy { display: flex; flex-direction: column; gap: 5rpx; }
.call-record-title { color: var(--im-ink); font-size: 26rpx; font-weight: 600; line-height: 1.3; }
.call-record-result { color: var(--im-muted); font-size: 21rpx; line-height: 1.3; }

.resource-message-shell {
  position: relative;
  max-width: 100%;
  overflow: hidden;
  border-radius: 24rpx;
}
.app-message-status.read { color: #1747ff; }
.app-message-status.actionable { text-decoration: underline; text-underline-offset: 4rpx; }
.app-send-fail {
  display: flex;
  min-height: 44px;
  margin-top: 6rpx;
  align-items: center;
  justify-content: flex-end;
  gap: 8rpx;
  color: #d53d47;
  font-size: 22rpx;
}
.app-message-bubble.is-self .quoted-card { border-left-color: rgba(255,255,255,.72); background: rgba(255,255,255,.16); }
.app-message-bubble.is-self .quoted-author { color: #fff; }
.app-message-bubble.is-self .quoted-preview { color: rgba(255,255,255,.78); }

.visual-resource-shell {
  display: block;
  line-height: 0;
}

.msg-image {
  display: block;
  width: 420rpx;
  max-width: 450rpx;
  border-radius: 24rpx;
}

.app-msg-image {
  width: min(420rpx, 62vw);
  max-width: 100%;
}

.msg-image-unavailable {
  display: flex;
  width: 260rpx;
  min-height: 116rpx;
  align-items: center;
  justify-content: center;
  gap: 12rpx;
  border: 1rpx solid rgba(36, 83, 158, .09);
  border-radius: 18rpx;
  color: var(--im-muted);
  background: rgba(244, 247, 251, .94);
  font-size: 25rpx;
}

.msg-image-unavailable-icon {
  width: 38rpx;
  height: 38rpx;
  opacity: .58;
}

.msg-voice {
  display: flex;
  align-items: center;
  gap: 12rpx;
  min-width: 236rpx;
  max-width: 410rpx;
  min-height: 44px;
  cursor: pointer;
  user-select: none;
}

.voice-playback-icon {
  position: relative;
  display: flex;
  align-items: center;
  justify-content: center;
  width: 36px;
  height: 36px;
  flex: 0 0 36px;
}

.voice-control-icon { width: 22px; height: 22px; display: block; }
.bubble-self .voice-control-icon { filter: none; }

.voice-loading-ring {
  width: 18px;
  height: 18px;
  border: 2px solid currentColor;
  border-right-color: transparent;
  border-radius: 50%;
  animation: voice-spin .8s linear infinite;
}

.voice-playback-body {
  display: flex;
  flex: 1;
  min-width: 128rpx;
  flex-direction: column;
  gap: 5rpx;
}

.voice-waveform {
  display: flex;
  align-items: center;
  gap: 3rpx;
  height: 24rpx;
}

.voice-wave-bar {
  width: 3rpx;
  height: 8rpx;
  background: currentColor;
  opacity: .28;
  transition: opacity .15s ease, transform .15s ease;
}
.voice-wave-bar:nth-child(3n + 1) { height: 17rpx; }
.voice-wave-bar:nth-child(3n + 2) { height: 11rpx; }
.msg-voice.is-playing .voice-wave-bar { animation: voice-wave 1s ease-in-out infinite alternate; }
.msg-voice.is-playing .voice-wave-bar:nth-child(2n) { animation-delay: -.32s; }

.voice-playback-progress {
  height: 3rpx;
  overflow: hidden;
  background: currentColor;
  opacity: .22;
}

.voice-playback-progress-fill {
  height: 100%;
  background: currentColor;
  opacity: 1;
  transition: width .12s linear;
}

.voice-playback-state,
.voice-playback-error {
  font-size: 19rpx;
  line-height: 1.2;
  opacity: .62;
}
.bubble-self .voice-playback-state {
  color: #526a91;
  opacity: 1;
}
.voice-playback-error { color: #d53d47; opacity: 1; }
.msg-voice.has-error { color: #d53d47; }
.voice-stop-button { width: 28px; height: 28px; min-width: 28px; min-height: 28px; margin: 0 0 0 2rpx; padding: 0; display: flex; align-items: center; justify-content: center; border: 0; border-radius: 50%; color: inherit; background: currentColor; opacity: .72; line-height: 1; }
.voice-stop-button::after { border: 0; }
.voice-stop-button image { width: 15px; height: 15px; filter: brightness(0) invert(1); }
.app-message-bubble.is-self .voice-stop-button { background: rgba(255,255,255,.18); }
.app-message-bubble.is-self .voice-stop-button image { filter: brightness(0) invert(1); opacity: .9; }
.app-message-bubble.is-self.is-voice-resource .voice-stop-button { background: rgba(21,88,255,.10); }
.app-message-bubble.is-self.is-voice-resource .voice-stop-button image { filter: none; opacity: .72; }
.bubble-self .voice-stop-button { background: rgba(21,88,255,.10); }
.bubble-self .voice-stop-button image { filter: none; opacity: .72; }
.bubble:not(.bubble-self) .voice-stop-button { background: rgba(35,53,84,.10); }
.bubble:not(.bubble-self) .voice-stop-button image { filter: none; opacity: .72; }

@keyframes voice-spin { to { transform: rotate(360deg); } }
@keyframes voice-wave { to { transform: scaleY(1.65); } }

.msg-video {
  width: 420rpx;
  max-height: 560rpx;
  border-radius: 24rpx;
  background: #111;
}

.app-msg-video {
  width: min(420rpx, 62vw);
  max-width: 100%;
}

.msg-file {
  display: flex;
  align-items: center;
  min-width: 360rpx;
  max-width: 480rpx;
}

.file-icon { display: flex; align-items: center; justify-content: center; width: 44px; height: 44px; margin-right: 14rpx; border-radius: 14px; color: var(--im-primary); background: var(--im-primary-soft); flex-shrink: 0; }
.file-semantic-icon { width: 24px; height: 24px; display: block; }
.file-info { flex: 1; min-width: 0; display: flex; flex-direction: column; }
.file-name { max-width: 270rpx; font-size: 28rpx; color: inherit; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.file-size { margin-top: 8rpx; font-size: 22rpx; color: #aaa7ad; }
.file-open { margin-left: 16rpx; color: #1747ff; font-size: 24rpx; }

.msg-quote { display: flex; flex-direction: column; gap: 12rpx; }
.msg-face { display: flex; align-items: center; justify-content: center; flex-direction: column; min-width: 112rpx; min-height: 112rpx; }
.msg-face-emoji { font-size: 88rpx; line-height: 1.2; }
.msg-face-name { margin-top: 4rpx; color: #74829b; font-size: 19rpx; line-height: 1.2; }
.quoted-card { display: flex; flex-direction: column; padding: 13rpx 17rpx; border: 1rpx solid rgba(21,88,255,.10); border-left: 5rpx solid #1558ff; background: rgba(21,88,255,.065); border-radius: 12rpx; }
.bubble-self .quoted-card { border-left-color: rgba(21,88,255,.38); background: rgba(21,88,255,.06); }
.quoted-author { font-size: 22rpx; font-weight: 600; color: #1558ff; }
.bubble-self .quoted-author { color: #1558ff; }
.bubble-self .quoted-preview { color: #60708c; }
.quoted-preview { margin-top: 4rpx; max-width: 360rpx; font-size: 22rpx; color: #52657f; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }


.voice-duration {
  font-size: 28rpx;
  color: inherit;
}

.bubble-self .msg-voice,
.bubble-self .voice-duration,
.bubble-self .voice-waveform,
.bubble-self .voice-playback-progress,
.bubble-self .voice-loading-ring {
  color: #214579;
}

.msg-revoke {
  font-size: 26rpx;
  color: #999;
  font-style: italic;
}

.send-fail {
  margin-top: 12rpx;
  display: flex;
  align-items: center;
  gap: 8rpx;
  min-height: 44px;
  box-sizing: border-box;
}

.fail-icon {
  width: 34rpx;
  height: 34rpx;
  display: block;
}

.fail-text { font-size: 22rpx; color: #ee0a24; }

.send-state {
  margin-top: 8rpx;
  display: inline-flex;
  align-items: center;
  min-height: 44px;
  font-size: 22rpx;
  color: #74829b;
}

.send-state.read { color: #1747ff; }
.send-state.actionable { text-decoration: underline; text-underline-offset: 4rpx; }

/* 底部输入区 */
.chat-footer {
  position: relative;
  z-index: 20;
  padding: 8rpx 16rpx calc(10rpx + env(safe-area-inset-bottom));
  border-top: 1rpx solid rgba(37,39,53,.06);
  background: rgba(244,247,251,.96);
  box-shadow: 0 -8rpx 28rpx rgba(37,39,53,.045);
  backdrop-filter: blur(30rpx) saturate(1.15);
}

.group-read-only { display:flex; align-items:center; justify-content:center; gap:12px; min-height:52px; padding:8px 12px; box-sizing:border-box; color:#64748b; font-size:14px; line-height:22px; text-align:center; }
.group-status-retry { margin:0; padding:4px 10px; flex-shrink:0; border:0; background:transparent; color:#1558ff; font-size:14px; line-height:24px; }
.group-status-retry::after { border:0; }
.failed-read-only { display:block; margin-top:6px; color:#64748b; font-size:12px; line-height:18px; }

.mute-bar {
  display: flex;
  align-items: center;
  justify-content: center;
  padding: 28rpx 32rpx;
}

.mute-text {
  font-size: 28rpx;
  color: #74829b;
}

.input-bar {
  display: flex;
  align-items: flex-end;
  min-height: 52px;
  gap: 4px;
  padding: 2px 0;
  border: 0;
  border-radius: 0;
  background: transparent;
  box-shadow: none;
}

.composer-voice-button {
  position: relative;
  display: flex;
  align-items: center;
  justify-content: center;
  width: 44px;
  height: 44px;
  flex: 0 0 44px;
  border-radius: 50%;
  color: var(--im-ink);
  background: transparent;
  cursor: pointer;
}
.composer-voice-button.active { color: var(--im-ink); background: transparent; }
.composer-voice-button:active { color: var(--im-primary); background: rgba(21,88,255,.08); }

.composer-semantic-icon { width: 24px; height: 24px; display: block; }

.hold-to-talk {
  display: flex;
  flex: 1;
  align-items: center;
  justify-content: center;
  gap: 16rpx;
  height: 44px;
  margin: 0 2px 0 4px;
  border: 1px solid rgba(36,83,158,.13);
  border-radius: 9px;
  color: var(--im-ink);
  background: #fff;
  font-size: 27rpx;
  font-weight: 500;
  letter-spacing: .06em;
  cursor: pointer;
  user-select: none;
  touch-action: none;
}
.hold-to-talk.is-requesting { color: var(--im-muted); }
.hold-to-talk.is-recording { color: var(--im-primary-deep); background: var(--im-primary); }
.hold-to-talk.is-cancel-pending { color: #fff; border-color: #d53d47; background: #d53d47; }
.hold-to-talk:active { transform: translateY(1px); }

.emoji-btn {
  width: 44px;
  height: 44px;
  display: flex;
  align-items: center;
  justify-content: center;
  margin-left: 0;
  border-radius: 50%;
  color: var(--im-ink);
  background: transparent;
  flex-shrink: 0;
}
.mention-shortcut { width: 40px; height: 40px; display: flex; align-items: center; justify-content: center; flex: 0 0 40px; border-radius: 50%; color: var(--im-ink); background: transparent; font-size: 25px; font-weight: 500; line-height: 1; }
.mention-shortcut:active { color: var(--im-primary); background: rgba(21,88,255,.08); transform: scale(.92); }
.emoji-btn:active { color: var(--im-primary); background: rgba(21,88,255,.08); }

.composer-field {
  display: flex;
  flex: 1;
  min-width: 0;
  min-height: 40px;
  padding: 9px 14px;
  align-items: flex-end;
  overflow: hidden;
  border: 1px solid rgba(36,83,158,.10);
  border-radius: 20px;
  background: #fff;
  box-sizing: border-box;
}

.chat-input {
  flex: 1;
  min-width: 0;
  min-height: 22px;
  max-height: 88px;
  height: 22px;
  margin-left: 0;
  padding: 0;
  border: 0!important;
  border-radius: 0!important;
  background: transparent!important;
  box-shadow: none!important;
  font-size: 29rpx;
  line-height: 22px;
  white-space: pre-wrap;
  word-break: break-word;
  overflow-wrap: anywhere;
  overflow-y: auto;
  box-sizing: border-box;
}

.composer-send { min-width: 58px; height: 40px; margin: 0; padding: 0 13px; border: 0; border-radius: 20px; color: #fff; background: #1558ff; font-size: 13px; font-weight: 600; line-height: 40px; }
.composer-send::after { border: 0; }

.plus-btn {
  width: 44px;
  height: 44px;
  display: flex;
  align-items: center;
  justify-content: center;
  margin-left: 0;
  border-radius: 50%;
  color: var(--im-ink);
  background: transparent;
  flex-shrink: 0;
}
.plus-btn:active { color: var(--im-primary); background: rgba(21,88,255,.08); }

.action-bar {
  display: grid;
  grid-template-columns: repeat(4, minmax(0, 1fr));
  margin-top: 12rpx;
  padding: 24rpx 18rpx;
  border: 1rpx solid rgba(37,39,53,.06);
  border-radius: 32rpx;
  background: rgba(255,255,255,.96);
  box-shadow: 0 18rpx 52rpx rgba(37,39,53,.07);
}

.action-item {
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  min-height: 76px;
  padding: 8px 0;
  transition: transform .16s ease;
}


.recording-panel {
  display: flex;
  align-items: center;
  gap: 16rpx;
  min-height: 72px;
  margin-bottom: 10rpx;
  padding: 14rpx 16rpx 14rpx 22rpx;
  border: 1px solid var(--im-line-strong);
  color: var(--im-ink);
  background: var(--im-paper);
}
.recording-panel.is-cancel-pending { border-color: #d53d47; color: #a51f2a; background: #fff0f1; }
.recording-panel.state-error { border-color: #d53d47; color: #a51f2a; background: #fff0f1; }
.recording-panel.state-sending { border-color: var(--im-primary); }

.recording-panel-main { display: flex; flex: 1; align-items: center; min-width: 0; gap: 16rpx; }
.recording-pulse {
  width: 12px;
  height: 12px;
  flex: 0 0 12px;
  border-radius: 50%;
  background: #d53d47;
  box-shadow: 0 0 0 6px rgba(213,61,71,.12);
  animation: recording-pulse 1s ease-in-out infinite;
}
.state-requesting .recording-pulse,
.state-sending .recording-pulse { background: var(--im-primary); box-shadow: 0 0 0 6px rgba(0,245,84,.12); }
.state-error .recording-pulse { animation: none; }

.recording-feedback { display: flex; min-width: 110rpx; flex-direction: column; }
.recording-time { font-family: var(--linkx-font-sans); font-size: 30rpx; font-weight: 500; font-variant-numeric: tabular-nums; letter-spacing: .08em; }
.recording-instruction { margin-top: 5rpx; font-size: 20rpx; opacity: .7; }
.recording-wave { display: flex; flex: 1; align-items: center; justify-content: center; gap: 4rpx; height: 38rpx; overflow: hidden; }
.recording-wave-bar { width: 3rpx; height: 9rpx; background: currentColor; animation: recording-wave .8s ease-in-out infinite alternate; }
.recording-wave-bar:nth-child(3n) { height: 25rpx; animation-delay: -.28s; }
.recording-wave-bar:nth-child(3n + 1) { height: 16rpx; animation-delay: -.52s; }

.recording-cancel {
  min-width: 56px;
  min-height: 44px;
  margin: 0;
  padding: 0 20rpx;
  border: 1px solid currentColor;
  border-radius: 0;
  color: inherit;
  background: transparent;
  font-size: 24rpx;
  line-height: 42px;
}

@keyframes recording-pulse { 50% { opacity: .3; transform: scale(.84); } }
@keyframes recording-wave { to { transform: scaleY(1.65); opacity: .45; } }

.quote-input-bar {
  display: flex;
  align-items: center;
  padding: 16rpx 28rpx;
  background: #f0f2f5;
  border-bottom: 1rpx solid #e5e5e5;
}

.quote-input-content { flex: 1; min-width: 0; display: flex; flex-direction: column; }
.quote-input-title { font-size: 24rpx; color: #52617a; }
.quote-input-preview { margin-top: 4rpx; font-size: 22rpx; color: #777; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.quote-close { display: flex; align-items: center; justify-content: center; width: 44px; height: 44px; color: #75849c; font-size: 22px; flex-shrink: 0; }

.action-icon {
  width: 44px;
  height: 44px;
  display: flex;
  align-items: center;
  justify-content: center;
  margin-bottom: 12rpx;
  border-radius: 14px;
  color: var(--im-primary-deep);
  background: var(--im-primary-soft);
}

.action-semantic-icon { width: 26px; height: 26px; display: block; }
.action-at { color: currentColor; font-size: 24px; font-weight: 600; line-height: 1; }

.action-label {
  font-size: 13px;
  color: var(--im-muted);
}

.emoji-panel {
  height: min(320px, 42vh);
  height: min(320px, 42dvh);
  margin-bottom: 12rpx;
  border: 1rpx solid rgba(37,39,53,.06);
  border-radius: 32rpx;
  background: rgba(255,255,255,.97);
  box-shadow: 0 18rpx 52rpx rgba(37,39,53,.07);
  overflow: hidden;
}

.emoji-tabs {
  display: flex;
  min-height: 44px;
  align-items: center;
  border-bottom: 1rpx solid #e2eaff;
}

.emoji-tab {
  position: relative;
  padding: 20rpx 32rpx;
  color: #74829b;
  font-size: 26rpx;
  min-height: 44px;
  display: inline-flex;
  align-items: center;
  box-sizing: border-box;
}

.emoji-tab.active { color: #1747ff; font-weight: 500; }
.emoji-tab.active::after { position: absolute; right: 28rpx; bottom: 0; left: 28rpx; height: 4rpx; border-radius: 2rpx; background: #1747ff; content: ''; }

.emoji-scroll {
  height: calc(100% - 44px);
  padding: 24rpx;
  box-sizing: border-box;
}

.emoji-grid {
  display: flex;
  flex-wrap: wrap;
}

.emoji-item {
  width: 16.666%;
  min-height: 44px;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  text-align: center;
  font-size: 52rpx;
  padding: 16rpx 0;
}

.sticker-grid { display: flex; flex-wrap: wrap; }
.sticker-item { display: flex; width: 25%; padding: 14rpx 0 18rpx; align-items: center; flex-direction: column; box-sizing: border-box; }
.sticker-emoji { font-size: 70rpx; line-height: 1.25; }
.sticker-name { margin-top: 6rpx; color: #74829b; font-size: 20rpx; }

.msg-at-text { display: flex; flex-direction: column; gap: 10rpx; }
.msg-at-text.mentions-me .app-message-text,
.msg-at-text.mentions-me .msg-text { color: #1558ff; font-weight: 600; }
.bubble-self .msg-at-text.mentions-me .app-message-text,
.bubble-self .msg-at-text.mentions-me .msg-text { color: inherit; }
.mention-overlay {
  position: fixed;
  inset: 0;
  z-index: 1200;
  display: flex;
  align-items: flex-end;
  background: rgba(24,26,32,.42);
  backdrop-filter: blur(10rpx);
}
.mention-panel {
  width: 100%;
  max-height: 72vh;
  padding: 24rpx 24rpx calc(24rpx + env(safe-area-inset-bottom));
  border: 1rpx solid rgba(255,255,255,.75);
  border-radius: 44rpx 44rpx 0 0;
  background: #fbfaf8;
  box-shadow: 0 -30rpx 90rpx rgba(24,26,32,.2);
  box-sizing: border-box;
}
.mention-header { display: flex; align-items: center; justify-content: space-between; }
.mention-title { font-size: 34rpx; font-weight: 550; color: #20242c; }
.mention-close { display: flex; align-items: center; justify-content: center; width: 44px; height: 44px; color: #75849c; font-size: 22px; }
.mention-search {
  min-height: 44px;
  height: 44px;
  margin: 20rpx 0 12rpx;
  padding: 0 24rpx;
  border-radius: 36rpx;
  background: #f4f5f7;
  font-size: 28rpx;
}
.mention-list { height: 52vh; }
.mention-member { display: flex; align-items: center; min-height: 104rpx; margin-bottom: 8rpx; padding: 14rpx 16rpx; border: 1rpx solid rgba(37,39,53,.05); border-radius: 24rpx; background: rgba(255,255,255,.82); }
.mention-all { border-color: rgba(21,88,255,.14); background: rgba(21,88,255,.055); }
.mention-all-avatar { display:flex; width:72rpx; height:72rpx; align-items:center; justify-content:center; flex:0 0 72rpx; border-radius:50%; color:#fff; background:#1558ff; font-size:34rpx; font-weight:600; }
.mention-member-info { display: flex; flex: 1; flex-direction: column; margin-left: 18rpx; }
.mention-member-name { color: #222; font-size: 29rpx; }
.mention-member-id { margin-top: 6rpx; color: #999; font-size: 22rpx; }
.mention-empty { padding: 80rpx 0; color: #999; text-align: center; font-size: 27rpx; }

@media (orientation: landscape) and (max-height: 500px) {
  .official-chat-title { max-width: calc(100% - 330px); gap: 5px; }
  .official-chat-name { font-size: 18px; }
  .message-container { padding: 12px 18px 20px; }
  .message-item { margin-bottom: 12px; }
  .message-body { margin: 0 8px; }
  .message-item.is-self .message-body { margin-right: 8px; }
  .sender-identity { margin-bottom: 4px; gap: 4px; }
  .sender-name { font-size: 12px; }
  .bubble { padding: 9px 12px; border-radius: 5px 14px 14px 14px; }
  .bubble-self { border-radius: 14px 5px 14px 14px; }
  .msg-text { font-size: 16px; line-height: 1.5; }
  .chat-footer { padding: 4px 10px calc(4px + env(safe-area-inset-bottom)); }
  .input-bar { min-height: 48px; border-radius: 18px; }
  .chat-input { font-size: 16px; }
  .action-bar { grid-template-columns: repeat(6, minmax(0, 1fr)); margin-bottom: 4px; padding: 8px; border-radius: 20px; }
  .action-item { min-height: 64px; padding: 4px 0; }
  .action-icon { margin-bottom: 4px; }
  .emoji-panel { height: min(210px, 48vh); height: min(210px, 48dvh); margin-bottom: 4px; border-radius: 20px; }
  .emoji-tab { padding: 0 24px; font-size: 14px; }
  .emoji-item { padding: 4px 0; font-size: 28px; }
}

@keyframes message-in {
  from { opacity: 0; transform: translateY(10rpx); }
  to { opacity: 1; transform: translateY(0); }
}

/* #ifdef H5 */
/* LINKX redesign reference chat surface. Keep the existing IM behavior unchanged. */
.chatroom-uikit-h5 {
  --chatroom-primary: #2563eb;
  --chatroom-primary-hover: #1d4ed8;
  --chatroom-surface: #fff;
  --chatroom-canvas: #f8fafc;
  --chatroom-field: #f1f5f9;
  --chatroom-ink: #0f172a;
  --chatroom-copy: #1e293b;
  --chatroom-muted: #94a3b8;
  --chatroom-line: #f1f5f9;
  position: relative;
  isolation: isolate;
  color: var(--chatroom-ink);
  background: var(--chatroom-canvas);
  font-family: var(--linkx-font-sans);
}

.chatroom-uikit-h5::before { display: none; }

.chatroom-uikit-h5 :deep(.nav-bar) {
  position: relative;
  z-index: 30;
  border-bottom: 1px solid var(--chatroom-line)!important;
  color: var(--chatroom-ink)!important;
  background: rgba(255,255,255,.97)!important;
  box-shadow: none!important;
  backdrop-filter: blur(16px);
}

.chatroom-uikit-h5 :deep(.nav-content) { min-height: 56px; padding-right: 12px; padding-left: 12px; }
.chatroom-uikit-h5 :deep(.nav-content:has(.chat-header-actions)) { --nav-title-side-guard: 64px; }
.chatroom-uikit-h5 :deep(.nav-content:has(.chat-header-actions .chat-tool-button:nth-child(3))) { --nav-title-side-guard: 140px; }
.chatroom-uikit-h5 .reference-chat-identity {
  position: absolute;
  top: 0;
  right: 116px;
  bottom: 0;
  left: 48px;
  display: flex;
  min-width: 0;
  align-items: center;
  gap: 10px;
  cursor: pointer;
  transition: opacity .15s ease;
}
.chatroom-uikit-h5 .reference-chat-identity.has-compact-actions { right: 48px; }
.chatroom-uikit-h5 .reference-chat-identity:active { opacity: .76; }
.chatroom-uikit-h5 .reference-chat-avatar { display: flex!important; width: 32px!important; height: 32px!important; flex: 0 0 32px!important; }
.chatroom-uikit-h5 .reference-chat-avatar :deep(.avatar-wrapper),
.chatroom-uikit-h5 .reference-chat-avatar :deep(.avatar-img),
.chatroom-uikit-h5 .reference-chat-avatar :deep(.avatar-default) { width: 32px!important; height: 32px!important; border-radius: 50%!important; box-shadow: 0 1px 2px rgba(15,23,42,.08)!important; }
.chatroom-uikit-h5 .reference-chat-copy { display: flex; min-width: 0; flex: 1; flex-direction: column; justify-content: center; }
.chatroom-uikit-h5 .reference-chat-title-row { display: flex; min-width: 0; align-items: center; gap: 5px; }
.chatroom-uikit-h5 .reference-chat-title { min-width: 0; color: var(--chatroom-ink); font-size: 14px; font-weight: 600; line-height: 18px; letter-spacing: -.015em; }
.chatroom-uikit-h5 .reference-chat-status { display: flex; min-width: 0; align-items: center; gap: 4px; margin-top: 2px; color: #10b981; }
.chatroom-uikit-h5 .reference-chat-status-dot { display: inline-block; width: 6px; height: 6px; flex: 0 0 6px; border-radius: 50%; background: #10b981; animation: reference-presence-pulse 2s cubic-bezier(.4,0,.6,1) infinite; }
.chatroom-uikit-h5 .reference-chat-status-text { min-width: 0; color: inherit; font-size: 11px; font-weight: 500; line-height: 11px; }
.chatroom-uikit-h5 :deep(.nav-title),
.chatroom-uikit-h5 .official-chat-name { color: var(--chatroom-ink)!important; font-size: 15px; font-weight: 600; line-height: 22px; letter-spacing: -.015em; text-shadow: none; }
.chatroom-uikit-h5 :deep(.back-button),
.chatroom-uikit-h5 .chat-tool-button { border-radius: 50%; color: var(--chatroom-ink)!important; }
.chatroom-uikit-h5 :deep(.back-button image),
.chatroom-uikit-h5 .header-tool-icon { filter: none; }
.chatroom-uikit-h5 :deep(.back-button:hover),
.chatroom-uikit-h5 .chat-tool-button { transition: color .2s ease, background-color .2s ease, transform .2s ease; }
.chatroom-uikit-h5 .chat-tool-button:hover { color: var(--chatroom-primary); background: rgba(20,94,255,.07); }
.chatroom-uikit-h5 .chat-tool-button:active { transform: scale(.95); }
.chatroom-uikit-h5 .chat-tool-button { width: 44px; height: 44px; min-width: 44px; min-height: 44px; }
.chatroom-uikit-h5 .header-tool-icon { width: 16px; height: 16px; }

.chatroom-uikit-h5 .message-list { position: relative; z-index: 1; scrollbar-color: #c5cede transparent; scrollbar-width: thin; }
.chatroom-uikit-h5 .message-list::before { display: none; }
.chatroom-uikit-h5 .message-container {
  width: min(100%, 920px);
  min-height: 100%;
  margin: 0 auto;
  padding: 16px 16px 32px;
}

.chatroom-uikit-h5 .loading-more,
.chatroom-uikit-h5 .no-more { padding: 12px 0 16px; }
.chatroom-uikit-h5 .loading-text,
.chatroom-uikit-h5 .no-more-text { color: var(--chatroom-muted); font-size: 12px; line-height: 16px; }
.chatroom-uikit-h5 .time-divider { display: flex; justify-content: center; margin: 4px 0 14px; }
.chatroom-uikit-h5 .time-text { padding: 2px 10px; border-radius: 999px; color: var(--chatroom-muted); background: rgba(226,232,240,.64); font-size: 11px; font-weight: 500; line-height: 16px; }
.chatroom-uikit-h5 .notification-msg { display: flex; align-items: center; justify-content: center; gap: 10px; padding: 8px 12px 14px; }
.chatroom-uikit-h5 .notification-msg::before,
.chatroom-uikit-h5 .notification-msg::after { width: 22px; height: 1px; background: #e2e8f0; content: ''; }
.chatroom-uikit-h5 .notification-text { display: inline-flex; padding: 0; border-radius: 0; color: #8a93a1; background: transparent; font-size: 11px; font-weight: 400; line-height: 16px; }
.chatroom-uikit-h5 .chat-empty-state .state-description,
.chatroom-uikit-h5 .history-load-error .state-description,
.chatroom-uikit-h5 .conversation-context-error .state-description { color: var(--chatroom-muted); }
.chatroom-uikit-h5 .history-load-error .state-title,
.chatroom-uikit-h5 .conversation-context-error .state-title { color: var(--chatroom-ink); }

.chatroom-uikit-h5 .message-item { width: 100%; margin-bottom: 14px; align-items: flex-end; justify-content: flex-start; gap: 8px; }
.chatroom-uikit-h5 .message-item.is-self { justify-content: flex-end; }
.chatroom-uikit-h5 .self-avatar-placeholder { display: none!important; }
.chatroom-uikit-h5 .h5-outer-avatar { display: flex!important; width: 32px!important; height: 32px!important; flex: 0 0 32px!important; margin: 0 0 2px!important; }
.chatroom-uikit-h5 .h5-outer-avatar :deep(.avatar-wrapper),
.chatroom-uikit-h5 .h5-outer-avatar :deep(.avatar-img),
.chatroom-uikit-h5 .h5-outer-avatar :deep(.avatar-default) { width: 32px!important; height: 32px!important; border-radius: 50%!important; box-shadow: 0 2px 7px rgba(37,99,235,.12)!important; }
.chatroom-uikit-h5 .message-body { max-width: 75%; margin: 0; align-items: flex-start; }
.chatroom-uikit-h5 .message-item.is-self .message-body { margin: 0; align-items: flex-end; }

.chatroom-uikit-h5 .bubble {
  display: inline-flex;
  max-width: 100%;
  flex-direction: column;
  align-items: stretch;
  padding: 10px 14px;
  border: 1px solid var(--chatroom-line);
  border-radius: 16px 16px 16px 2px;
  color: var(--chatroom-copy);
  background: var(--chatroom-surface);
  box-shadow: 0 1px 2px rgba(15,23,42,.04);
  box-sizing: border-box;
  transition: border-color .2s ease, background-color .2s ease, transform .2s ease;
}
.chatroom-uikit-h5 .bubble:active { transform: scale(.99); }
.chatroom-uikit-h5 .bubble-self {
  border-color: var(--chatroom-primary);
  border-radius: 16px 16px 2px 16px;
  color: #fff;
  background: var(--chatroom-primary);
  box-shadow: none;
}
.chatroom-uikit-h5 .bubble-self.bubble-self-voice {
  border-color: rgba(21,88,255,.18);
  color: #214579;
  background: #fff;
}
.chatroom-uikit-h5 .bubble-self.bubble-self-voice .msg-voice,
.chatroom-uikit-h5 .bubble-self.bubble-self-voice .voice-duration,
.chatroom-uikit-h5 .bubble-self.bubble-self-voice .voice-waveform,
.chatroom-uikit-h5 .bubble-self.bubble-self-voice .voice-playback-progress,
.chatroom-uikit-h5 .bubble-self.bubble-self-voice .voice-loading-ring,
.chatroom-uikit-h5 .bubble-self.bubble-self-voice .voice-playback-state { color: #214579; }
.chatroom-uikit-h5 .bubble-video-resource {
  padding: 0;
  overflow: hidden;
  border: 0;
  background: transparent;
  box-shadow: none;
}
.chatroom-uikit-h5 .bubble-face,
.chatroom-uikit-h5 .bubble-emoji-only {
  padding: 2px 4px;
  border: 0;
  color: inherit;
  background: transparent;
  box-shadow: none;
}
.chatroom-uikit-h5 .chatroom-message-meta { display: flex; width: 100%; min-width: 0; align-items: center; gap: 7px; margin-bottom: 7px; white-space: nowrap; }
.chatroom-uikit-h5 .chatroom-message-footer { display: flex; min-width: 34px; justify-content: flex-end; margin-top: 3px; }
.chatroom-uikit-h5 .chatroom-message-time { margin-left: auto; color: var(--chatroom-muted); font-size: 10px; font-weight: 400; line-height: 14px; font-variant-numeric: tabular-nums; }
.chatroom-uikit-h5 .bubble-self .chatroom-message-time { color: rgba(255,255,255,.72); }
.chatroom-uikit-h5 .chatroom-message-name { order: 2; min-width: 0; overflow: hidden; color: var(--chatroom-ink); font-size: 13px; font-weight: 600; line-height: 18px; text-overflow: ellipsis; }
.chatroom-uikit-h5 .bubble-self .chatroom-message-name { color: #fff; }
.chatroom-uikit-h5 .chatroom-inline-avatar { order: 1; width: 24px!important; height: 24px!important; flex: 0 0 24px!important; }
.chatroom-uikit-h5 .chatroom-inline-avatar :deep(.avatar-wrapper),
.chatroom-uikit-h5 .chatroom-inline-avatar :deep(.avatar-img),
.chatroom-uikit-h5 .chatroom-inline-avatar :deep(.avatar-default) { width: 24px!important; height: 24px!important; border-radius: 50%!important; box-shadow: 0 0 0 1px #dde3ed; }
.chatroom-uikit-h5 .bubble-self .chatroom-inline-avatar :deep(.avatar-wrapper),
.chatroom-uikit-h5 .bubble-self .chatroom-inline-avatar :deep(.avatar-img),
.chatroom-uikit-h5 .bubble-self .chatroom-inline-avatar :deep(.avatar-default) { box-shadow: 0 0 0 1px rgba(255,255,255,.42); }
.chatroom-uikit-h5 .sender-identity { display: flex!important; min-width: 0; align-items: center; gap: 5px; margin-bottom: 2px; }
.chatroom-uikit-h5 .sender-name { color: var(--chatroom-primary); font-size: 10px; font-weight: 600; line-height: 14px; }
.chatroom-uikit-h5 .msg-text { min-width: 0; padding: 0; border: 0; color: inherit; font-size: 14px; font-weight: 400; line-height: 21px; word-break: break-word; }
.chatroom-uikit-h5 .bubble > .msg-at-text,
.chatroom-uikit-h5 .bubble > .resource-message-shell,
.chatroom-uikit-h5 .bubble > .msg-image-unavailable,
.chatroom-uikit-h5 .bubble > .msg-quote,
.chatroom-uikit-h5 .bubble > .msg-face { flex-basis: 100%; }
.chatroom-uikit-h5 .msg-call-record { min-width: 168px; gap: 9px; padding: 0; border: 0; }
.chatroom-uikit-h5 .call-record-icon { background: #edf2ff; }
.chatroom-uikit-h5 .call-record-icon image { filter: none; opacity: .82; }
.chatroom-uikit-h5 .bubble-self .call-record-icon { background: rgba(255,255,255,.14); }
.chatroom-uikit-h5 .bubble-self .call-record-icon image { filter: brightness(0) invert(1); opacity: .92; }
.chatroom-uikit-h5 .call-record-title { color: var(--chatroom-ink); font-size: 13px; font-weight: 500; }
.chatroom-uikit-h5 .call-record-result { color: var(--chatroom-muted); font-size: 12px; }
.chatroom-uikit-h5 .bubble-self .call-record-title { color: #fff; }
.chatroom-uikit-h5 .bubble-self .call-record-result { color: rgba(255,255,255,.72); }
.chatroom-uikit-h5 .file-size { color: var(--chatroom-muted); }
.chatroom-uikit-h5 .file-open { color: var(--chatroom-primary); }
.chatroom-uikit-h5 .send-state { min-height: 20px; margin-top: 3px; color: var(--chatroom-muted); font-size: 11px; line-height: 14px; }
.chatroom-uikit-h5 .send-state.read { color: var(--chatroom-primary); }
.chatroom-uikit-h5 .send-fail { min-height: 24px; margin-top: 3px; }
.chatroom-uikit-h5 .fail-text { font-size: 11px; line-height: 14px; }
.chatroom-uikit-h5 .bubble-self .quoted-card { border-left-color: hsla(0,0%,100%,.62); background: hsla(0,0%,100%,.14); }
.chatroom-uikit-h5 .bubble-self .quoted-author,
.chatroom-uikit-h5 .bubble-self .quoted-preview { color: hsla(0,0%,100%,.88); }
.chatroom-uikit-h5 .bubble-self .msg-voice,
.chatroom-uikit-h5 .bubble-self .voice-duration,
.chatroom-uikit-h5 .bubble-self .voice-waveform,
.chatroom-uikit-h5 .bubble-self .voice-playback-progress,
.chatroom-uikit-h5 .bubble-self .voice-loading-ring,
.chatroom-uikit-h5 .bubble-self .voice-playback-state { color: #fff; }

.chatroom-uikit-h5 .chat-footer {
  position: relative;
  z-index: 20;
  padding: 10px 10px calc(10px + env(safe-area-inset-bottom));
  border-top: 1px solid var(--chatroom-line);
  background: #fff;
  box-shadow: none;
  backdrop-filter: none;
}
.chatroom-uikit-h5 .chat-footer > .input-bar,
.chatroom-uikit-h5 .chat-footer > .action-bar,
.chatroom-uikit-h5 .chat-footer > .emoji-panel,
.chatroom-uikit-h5 .chat-footer > .recording-panel,
.chatroom-uikit-h5 .chat-footer > .quote-input-bar { width: min(100%, 920px); margin-right: auto; margin-left: auto; box-sizing: border-box; }
.chatroom-uikit-h5 .input-bar {
  min-height: 36px;
  gap: 8px;
  padding: 0;
  border: 0;
  border-radius: 0;
  background: transparent;
  box-shadow: none;
}
.chatroom-uikit-h5 .composer-voice-button,
.chatroom-uikit-h5 .emoji-btn,
.chatroom-uikit-h5 .plus-btn,
.chatroom-uikit-h5 .mention-shortcut { margin: 0; border: 0; border-radius: 50%; color: #94a3b8; background: transparent; box-shadow: none; transition: color .2s ease, background-color .2s ease, transform .2s ease; }
.chatroom-uikit-h5 .composer-voice-button,
.chatroom-uikit-h5 .plus-btn { width: 32px; height: 32px; min-width: 32px!important; min-height: 32px!important; flex-basis: 32px; padding: 6px; }
.chatroom-uikit-h5 .emoji-btn { width: 24px; height: 24px; min-width: 24px!important; min-height: 24px!important; margin: 0 -4px 0 4px; padding: 4px; flex-basis: 24px; box-sizing: border-box; }
.chatroom-uikit-h5 .mention-shortcut { width: 24px; height: 24px; margin-left: 4px; flex-basis: 24px; font-size: 16px; }
.chatroom-uikit-h5 .composer-semantic-icon { width: 20px; height: 20px; }
.chatroom-uikit-h5 .composer-semantic-icon { filter: none; opacity: .82; }
.chatroom-uikit-h5 .emoji-btn .composer-semantic-icon { width: 16px; height: 16px; }
.chatroom-uikit-h5 .composer-voice-button:hover,
.chatroom-uikit-h5 .emoji-btn:hover,
.chatroom-uikit-h5 .plus-btn:hover,
.chatroom-uikit-h5 .mention-shortcut:hover { color: var(--chatroom-primary); background: rgba(20,94,255,.07); }
.chatroom-uikit-h5 .composer-voice-button:active,
.chatroom-uikit-h5 .emoji-btn:active,
.chatroom-uikit-h5 .plus-btn:active,
.chatroom-uikit-h5 .mention-shortcut:active { transform: scale(.96); }
.chatroom-uikit-h5 .composer-field {
  display: flex;
  flex: 1;
  min-width: 0;
  min-height: 36px;
  padding: 6px 14px;
  align-items: flex-end;
  overflow: hidden;
  border: 1px solid transparent;
  border-radius: 18px;
  background: var(--chatroom-field);
  box-shadow: none;
  box-sizing: border-box;
  transition: border-color .2s ease, box-shadow .2s ease;
}
.chatroom-uikit-h5 .composer-field:focus-within {
  border-color: #93c5fd;
  background: #fff;
  box-shadow: 0 0 0 2px rgba(37,99,235,.16);
}
.chatroom-uikit-h5 .chat-input {
  min-height: 22px!important;
  height: auto;
  margin: 0;
  padding: 0;
  border: 0!important;
  border-radius: 0!important;
  color: var(--chatroom-ink);
  background: transparent!important;
  box-shadow: none!important;
  font-family: var(--linkx-font-sans);
  font-size: 14px;
  font-weight: 400;
  line-height: 20px;
  transition: border-color .2s ease, background-color .2s ease, box-shadow .2s ease;
}
.chatroom-uikit-h5 .chat-input::placeholder { color: #9aa3ad; }
.chatroom-uikit-h5 .chat-input:focus { border: 0!important; background: transparent!important; box-shadow: none!important; }
.chatroom-uikit-h5 .chat-input-area { max-height: 88px; overflow-y: auto; resize: none; box-sizing: border-box; }
.chatroom-uikit-h5 .action-bar {
  width: calc(100% + 20px)!important;
  margin: 0 -10px 10px!important;
  padding: 12px;
  grid-template-columns: repeat(4,minmax(0,1fr));
  gap: 8px;
  border: 0;
  border-bottom: 1px solid rgba(203,213,225,.8);
  border-radius: 0;
  color: var(--chatroom-ink);
  background: #fff;
  box-shadow: none;
  animation: reference-action-drawer-in .15s ease-out both;
}
.chatroom-uikit-h5 .emoji-panel {
  margin-bottom: 10px!important;
  border: 1px solid var(--chatroom-line);
  border-radius: 16px;
  color: var(--chatroom-ink);
  background: #fff;
  box-shadow: none;
}
.chatroom-uikit-h5 .action-item { min-height: 68px; padding: 8px; gap: 4px; border-radius: 12px; }
.chatroom-uikit-h5 .action-item:active { background: #f8fafc; }
.chatroom-uikit-h5 .action-icon { width: 40px; height: 40px; margin-bottom: 0; border: 0; border-radius: 16px; color: var(--chatroom-primary); background: #eff6ff; transition: transform .2s ease; }
.chatroom-uikit-h5 .action-semantic-icon { filter: none; }
.chatroom-uikit-h5 .action-label { color: #334155; font-size: 11px; font-weight: 400; line-height: 16px; }
.chatroom-uikit-h5 .emoji-item { border-radius: 8px; }
.chatroom-uikit-h5 .emoji-item:hover { background: #f0f2f5; }
.chatroom-uikit-h5 .mention-overlay { background: hsla(220,8%,10%,.35); backdrop-filter: blur(20px); }
.chatroom-uikit-h5 .mention-panel { border-radius: 16px 16px 0 0; color: var(--chatroom-ink); background: #fff; box-shadow: 0 24px 36px rgba(27,46,77,.15); }

@media (hover: hover) and (pointer: fine) {
  .chatroom-uikit-h5 .chat-tool-button::after {
    position: absolute;
    top: calc(100% + 7px);
    right: 0;
    z-index: 80;
    width: max-content;
    max-width: 180px;
    padding: 5px 8px;
    border-radius: 4px;
    color: #fff;
    background: hsla(220,8%,10%,.94);
    box-shadow: 0 1px 3px hsla(220,8%,30%,.15), 1px 0 2px hsla(220,8%,10%,.10);
    content: attr(aria-label);
    font-size: 12px;
    line-height: 16px;
    opacity: 0;
    pointer-events: none;
    transform: translateY(-3px);
    transition: opacity .15s ease, transform .15s ease;
  }
  .chatroom-uikit-h5 .chat-tool-button:hover::after { opacity: 1; transform: translateY(0); }
}

@media (max-width: 600px) {
  .chatroom-uikit-h5 .message-container { padding: 14px 12px 28px; }
  .chatroom-uikit-h5 .message-body { max-width: 78%; margin: 0; }
  .chatroom-uikit-h5 .message-item.is-self .message-body { margin: 0; }
  .chatroom-uikit-h5 .chat-footer { padding: 10px 10px calc(10px + env(safe-area-inset-bottom)); }
}

@media (orientation: landscape) and (max-height: 500px) {
  .chatroom-uikit-h5 :deep(.nav-content) { min-height: 50px; }
  .chatroom-uikit-h5 .message-container { padding: 10px 18px 18px; }
  .chatroom-uikit-h5 .chat-footer { padding-top: 5px; padding-bottom: calc(5px + env(safe-area-inset-bottom)); }
}

@keyframes chatroom-message-in {
  from { opacity: 0; transform: translateY(6px); }
  to { opacity: 1; transform: translateY(0); }
}
@keyframes reference-presence-pulse {
  50% { opacity: .5; }
}
@keyframes reference-action-drawer-in {
  from { opacity: 0; transform: translateY(100%); }
  to { opacity: 1; transform: translateY(0); }
}
.chatroom-uikit-h5 .bubble.bubble-packet { padding: 0; background: transparent; border: 0; box-shadow: none; }
.chatroom-uikit-h5 .bubble-packet .sender-identity { margin: 0 0 5px 2px; }
/* #endif */
.app-message-bubble.is-ordinary-packet { padding: 0; background: transparent; border: 0; box-shadow: none; }
</style>
