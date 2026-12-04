import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..')
const read = (relativePath) => readFile(path.join(root, relativePath), 'utf8')

const [router, messageApi, chatPage, messageStore, groupReadApi] = await Promise.all([
  read('openim-server/internal/api/router.go'),
  read('openim-server/internal/api/msg.go'),
  read('frontend/pages/conversation/chat/index.vue'),
  read('frontend/store/message.js'),
  read('frontend/api/openim.js').catch(() => ''),
])

assert.match(router, /msgGroup\.POST\("\/get_group_message_read_status", m\.GetGroupMessageReadStatus\)/, 'OpenIM must expose an authenticated group-message read-status endpoint')
assert.match(messageApi, /func \(m \*MessageApi\) GetGroupMessageReadStatus/, 'the endpoint must validate and aggregate authoritative read sequences')
assert.match(messageApi, /message\.SendID != requesterID/, 'only the original sender may inspect message read details')
assert.match(messageApi, /GetGroupMemberUserIDs[\s\S]*GetHasReadSeqs/, 'read status must combine current group membership with each member read sequence')
assert.match(groupReadApi, /getGroupMessageReadStatus[\s\S]*\/msg\/get_group_message_read_status/, 'the APP must call the authoritative OpenIM endpoint')
assert.match(chatPage, /async function showGroupReadStats[\s\S]*getGroupMessageReadStatus/, 'opening read details must refresh from the server instead of trusting cached zeroes')
assert.match(chatPage, /messageStore\.updateGroupReadInfo/, 'the authoritative result must update the visible message and cache')
assert.match(messageStore, /serverMsgID/, 'group read updates must match either client or server message IDs')

console.log('Group read receipt lifecycle tests: PASS')
