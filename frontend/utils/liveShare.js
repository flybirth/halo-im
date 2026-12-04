import { createCustomMessage, getOneConversation, sendMessage as sdkSendMessage } from '@/composables/useIMSDK.js'
import { SessionType, CustomType } from '@/config/constants.js'

export function liveInviteText(payload) {
  return `Halo 直播：${payload.title || '直播'}\n直播 ID：${payload.stream_id}\n在 Halo 内打开直播`
}

/**
 * Open the existing contact picker and send a live invitation as a normal IM
 * custom message. Keeping this flow in one place makes the live center and
 * viewer page behave the same.
 */
export function shareLiveSession(session) {
  if (!session?.stream_id) return Promise.resolve(0)

  return new Promise((resolve) => {
    uni.navigateTo({
      url: '/pages/common/contactChoose/index?mode=forward',
      events: {
        onChoose: async ({ selected = [] } = {}) => {
          if (!selected.length) {
            resolve(0)
            return
          }

          uni.showLoading({ title: '正在分享', mask: true })
          let sent = 0
          const payload = {
            protocol: 'linkx.live.invite.v1',
            customType: CustomType.LiveInvite,
            stream_id: String(session.stream_id),
            title: String(session.title || 'Halo 直播'),
          }

          try {
            for (const target of selected) {
              const targetID = target.targetID || target.groupID || target.friendUserID || target.userID
              if (!targetID) continue
              const isGroup = target.targetType === 'group' || Boolean(target.groupID)

              try {
                const sessionType = isGroup ? SessionType.Group : SessionType.Single
                await getOneConversation({ sourceID: targetID, sessionType })
                const message = await createCustomMessage(JSON.stringify(payload), payload.protocol, liveInviteText(payload))
                await sdkSendMessage({
                  recvID: isGroup ? '' : targetID,
                  groupID: isGroup ? targetID : '',
                  message,
                  offlinePushInfo: {
                    title: '直播分享',
                    desc: liveInviteText(payload),
                    iOSPushSound: 'linkx-message.wav',
                    ex: JSON.stringify({ stream_id: payload.stream_id, conversationType: sessionType }),
                  },
                })
                sent += 1
              } catch {
                // One inaccessible target should not prevent the other shares.
              }
            }
          } finally {
            uni.hideLoading()
          }

          uni.showToast({ title: sent ? `已分享给 ${sent} 个会话` : '分享失败', icon: sent ? 'success' : 'none' })
          resolve(sent)
        },
      },
      fail: () => resolve(0),
    })
  })
}
