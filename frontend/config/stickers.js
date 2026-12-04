export const STICKER_PROTOCOL = 'linkx.sticker.v1'
export const STICKER_PACK_ID = 'linkx-classic'
export const STICKER_PACK_VERSION = 1

const definitions = [
  ['happy', '😊', '开心'], ['laugh', '😂', '笑哭'], ['joy', '🤣', '大笑'],
  ['love', '😍', '喜欢'], ['kiss', '😘', '亲亲'], ['cool', '😎', '酷'],
  ['think', '🤔', '思考'], ['speechless', '🙄', '无语'], ['sleep', '😴', '睡觉'],
  ['cry', '😭', '大哭'], ['angry', '😡', '生气'], ['shock', '😱', '震惊'],
  ['hug', '🤗', '抱抱'], ['like', '👍', '点赞'], ['clap', '👏', '鼓掌'],
  ['please', '🙏', '拜托'], ['cheer', '💪', '加油'], ['heart', '❤️', '爱心'],
  ['perfect', '💯', '满分'], ['party', '🎉', '庆祝'], ['flower', '🌹', '鲜花'],
  ['wink', '😉', '眨眼'], ['confused', '😕', '疑惑'], ['shy', '☺️', '害羞'],
]

export const stickerList = definitions.map(([id, emoji, name]) => ({
  id,
  emoji,
  name,
  packID: STICKER_PACK_ID,
  version: STICKER_PACK_VERSION,
}))

const stickerMap = new Map(stickerList.map((sticker) => [sticker.id, sticker]))

export function getStickerByID(id) {
  return stickerMap.get(String(id || '')) || null
}

export function createStickerPayload(sticker) {
  return {
    customType: 210,
    protocol: STICKER_PROTOCOL,
    pack_id: sticker.packID,
    sticker_id: sticker.id,
    version: sticker.version,
    emoji: sticker.emoji,
    name: sticker.name,
  }
}
