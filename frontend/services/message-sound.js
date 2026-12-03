const MESSAGE_SOUND_SRC = '_www/static/audio/message-notification.wav'
const MESSAGE_SOUND_WEB_SRC = '/static/audio/message-notification.wav'
const PLAY_THROTTLE_MS = 800

let lastPlayedAt = 0
let plusPlayer = null
let innerAudio = null

function disposePlusPlayer() {
  if (!plusPlayer) return
  try { plusPlayer.stop() } catch {}
  try { plusPlayer.close() } catch {}
  plusPlayer = null
}

function disposeInnerAudio() {
  if (!innerAudio) return
  try { innerAudio.stop() } catch {}
  try { innerAudio.destroy() } catch {}
  innerAudio = null
}

/**
 * Play one short foreground notification sound. Calls are throttled so a
 * synced batch or a busy group cannot create overlapping players.
 */
export function playMessageNotificationSound() {
  const now = Date.now()
  if (now - lastPlayedAt < PLAY_THROTTLE_MS) return false
  lastPlayedAt = now

  disposePlusPlayer()
  disposeInnerAudio()

  try {
    if (typeof plus !== 'undefined' && plus.audio?.createPlayer) {
      plusPlayer = plus.audio.createPlayer({ src: MESSAGE_SOUND_SRC })
      plusPlayer.play(
        () => disposePlusPlayer(),
        (error) => {
          console.warn('[MessageSound] native playback failed:', error)
          disposePlusPlayer()
        },
      )
      return true
    }
  } catch (error) {
    console.warn('[MessageSound] native player unavailable:', error)
    disposePlusPlayer()
  }

  // H5 playback is best-effort because browsers may block audio until the
  // user has interacted with the page. App-Plus is the primary runtime.
  try {
    if (typeof uni !== 'undefined' && typeof uni.createInnerAudioContext === 'function') {
      innerAudio = uni.createInnerAudioContext()
      innerAudio.src = MESSAGE_SOUND_WEB_SRC
      innerAudio.loop = false
      innerAudio.volume = 1
      innerAudio.onEnded?.(() => disposeInnerAudio())
      innerAudio.onError?.((error) => {
        console.warn('[MessageSound] fallback playback failed:', error)
        disposeInnerAudio()
      })
      innerAudio.play()
      return true
    }
  } catch (error) {
    console.warn('[MessageSound] fallback player unavailable:', error)
    disposeInnerAudio()
  }

  return false
}

export function findMessageConversation(message, conversations = []) {
  const conversationID = String(message?.conversationID || '')
  if (conversationID) {
    const exact = conversations.find((item) => item?.conversationID === conversationID)
    if (exact) return exact
  }

  const groupID = String(message?.groupID || '')
  if (groupID) {
    return conversations.find((item) => String(item?.groupID || '') === groupID) || null
  }

  const peerIDs = [message?.sendID, message?.recvID].filter(Boolean).map(String)
  return conversations.find((item) => peerIDs.includes(String(item?.userID || ''))) || null
}

export function shouldPlayMessageSound(message, conversations, loginUserID) {
  if (!message || String(message.sendID || '') === String(loginUserID || '')) return false
  const contentType = Number(message.contentType)
  if (contentType === 1403 || contentType === 1201 || contentType >= 1000) return false
  const conversation = findMessageConversation(message, conversations)
  return Number(conversation?.recvMsgOpt || 0) !== 2
}
