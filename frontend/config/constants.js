// 自定义消息类型
export const CustomType = {
  CallRecord: 200,      // 持久化通话结果
  Sticker: 210,         // LINKX 版本化大表情
  MeetingInvite: 220,   // 会议邀请卡片
  LiveInvite: 230,      // 直播分享卡片
}

// 会话类型
export const SessionType = {
  Single: 1,   // 单聊
  Group: 3,    // 群聊
  Notification: 4, // 通知
}

// 消息类型
export const MessageType = {
  Text: 101,
  Picture: 102,
  Sound: 103,
  Video: 104,
  File: 105,
  AtText: 106,
  Location: 109,
  Custom: 110,
  Revoke: 111,
  Typing: 113,
  Quote: 114,
  Face: 115,
}

// 平台 ID
export const Platform = {
  iOS: 1,
  Android: 2,
  Windows: 3,
  MacOS: 4,
  Web: 5,
  MiniProgram: 6,
  Linux: 7,
}

// 页面事件
export const PageEvents = {
  ScrollToBottom: 'scrollToBottom',
  RefreshConversation: 'refreshConversation',
}
