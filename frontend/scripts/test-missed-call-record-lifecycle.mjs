import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

const controller = readFileSync(new URL('../../backend/app/controller/CallController.php', import.meta.url), 'utf8')
const signal = controller.match(/public function signal\(Request \$request\)[\s\S]*?(?=\n\s*\/\/ ========== LiveKit Webhook)/)?.[0] || ''

assert.match(signal, /sendCallHistoryMessage[\s\S]*?markUnconnectedCallEnded\(\$roomName, \$roomState, 0\)[\s\S]*?clearCallRoomState/, 'no-reply and busy signals must persist a missed record before room cleanup')
assert.match(controller, /action === 'reject'[\s\S]*?markUnconnectedCallEnded\(\$roomName, \$roomState, 2\)/, 'rejected calls must persist their terminal record')
assert.match(controller, /!\$wasConnected[\s\S]*?markUnconnectedCallEnded\(\$roomName, \$roomState, 3\)/, 'caller cancellation before connection must persist its terminal record')
assert.match(controller, /private function markUnconnectedCallEnded[\s\S]*?CallRecord::where\('room_name', \$roomName\)->find\(\)[\s\S]*?if \(!\$record\)[\s\S]*?CallRecord::create/, 'terminal call recording must be idempotent by room name')
assert.match(controller, /private function markUnconnectedCallEnded[\s\S]*?'caller_id' => \$callerID[\s\S]*?'receiver_id' => \$receiverID/, 'missed records must remain visible to both call participants')
assert.match(controller, /private function markCallEnded[\s\S]*?status !== 1 \|\| !\$record->start_time\) return \$record/, 'only connected calls may be promoted to completed status')

console.log('Missed call record lifecycle tests: PASS')
