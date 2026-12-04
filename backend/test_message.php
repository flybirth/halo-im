<?php
require_once __DIR__ . '/vendor/autoload.php';

use OpenImSdk\Client;
use OpenImSdk\Api\Message;
use OpenImSdk\Core\Utils;

$client = new Client([
    'host' => 'http://openim-server:10002',
    'secret' => 'CHANGE_ME_OPENIM_SECRET',
]);

$token = Utils::getAdminToken();
if (!$token) die("获取管理员 Token 失败\n");
echo "Token: " . substr($token, 0, 20) . "...\n\n";

$msg = new Message();
$pass = 0;
$fail = 0;

function test($name, $result) {
    global $pass, $fail;
    $ok = isset($result['errCode']) && $result['errCode'] === 0;
    echo "=== $name === " . ($ok ? "PASS" : "FAIL") . "\n";
    echo json_encode($result, JSON_UNESCAPED_UNICODE | JSON_PRETTY_PRINT) . "\n\n";
    if ($ok) $pass++; else $fail++;
}

// 1. sendMsg
test('sendMsg', $msg->sendMsg(
    $token, 'imAdmin', 'imAdmin', '', 'Test', '', 1,
    ['content' => 'Hello from SDK!'], 101, 1
));

// 2. getAllConversations
test('getAllConversations', $msg->getAllConversations($token, 'imAdmin'));

// 3. getConversation
$convID = 'si_imAdmin_imAdmin';
test('getConversation', $msg->getConversation($token, 'imAdmin', $convID));

// 4. getConversations
test('getConversations', $msg->getConversations($token, 'imAdmin', [$convID]));

// 5. sendBusinessNotification
test('sendBusinessNotification', $msg->sendBusinessNotification(
    $token, 'imAdmin', 'imAdmin', 'Test', 'Notification test'
));

// 6. sendSignalNotification
test('sendSignalNotification', $msg->sendSignalNotification(
    $token, 'imAdmin', 'imAdmin', '', 'Test', '',
    ['customType' => 1, 'status' => 0, 'room' => ['id' => 'test_room']]
));

// 7. batchSendMsg
test('batchSendMsg', $msg->batchSendMsg(
    $token, 'imAdmin', ['imAdmin'], 'Test', '', 1, 101, 'Batch test'
));

echo "结果: $pass 通过, $fail 失败\n";
