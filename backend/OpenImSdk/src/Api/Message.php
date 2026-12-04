<?php

namespace OpenImSdk\Api;

use OpenImSdk\Core\Url;
use OpenImSdk\Core\Utils;

class Message
{
    /**
     * 发送消息
     * @param string $token 管理员token
     * @param string $sendID 发送者ID
     * @param string $recvID 接收者ID，单聊时必填
     * @param string $groupID 群组ID，群聊时必填
     * @param string $senderNickname 发送者昵称
     * @param string $senderFaceURL 发送者头像
     * @param int $senderPlatformID 发送者平台ID
     * @param array $content 消息内容
     * @param int $contentType 消息类型
     * @param int $sessionType 会话类型，1单聊，2群聊
     * @param bool $isOnlineOnly 是否仅在线用户接收
     * @param bool $notOfflinePush 是否不离线推送
     * @param int $sendTime 发送时间，毫秒
     * @param array $offlinePushInfo 离线推送信息
     * @param string $ex 扩展字段
     * @return array
     */
    public function sendMsg(string $token, string $sendID, string $recvID = '', string $groupID = '', string $senderNickname = '', string $senderFaceURL = '', int $senderPlatformID = 1, array $content = [], int $contentType = 101, int $sessionType = 1, bool $isOnlineOnly = false, bool $notOfflinePush = false, int $sendTime = 0, array $offlinePushInfo = [], string $ex = ''): array
    {
        $data = [
            'sendID' => $sendID,
            'senderNickname' => $senderNickname,
            'senderFaceURL' => $senderFaceURL,
            'senderPlatformID' => $senderPlatformID,
            'contentType' => $contentType,
            'sessionType' => $sessionType,
            'isOnlineOnly' => $isOnlineOnly,
            'notOfflinePush' => $notOfflinePush,
            'ex' => $ex
        ];

        // 根据会话类型设置recvID或groupID
        // OpenIM v3 uses 3 (ReadGroupChatType) for normal group chat sending.
        if ($sessionType == 1 && !empty($recvID)) {
            $data['recvID'] = $recvID;
        } elseif (in_array($sessionType, [2, 3], true) && !empty($groupID)) {
            $data['groupID'] = $groupID;
        }

        // 设置消息内容（OpenIM 文本消息格式: {"content": "文本"}）
        if (empty($content)) {
            $data['content'] = ['content' => ''];
        } else {
            $data['content'] = $content;
        }

        // 设置发送时间，如果有的话
        if ($sendTime > 0) {
            $data['sendTime'] = $sendTime;
        }

        // 设置离线推送信息，如果有的话
        if (!empty($offlinePushInfo)) {
            $data['offlinePushInfo'] = $offlinePushInfo;
        }

        return Utils::send(Url::$sendMsg, $data, '发送消息失败', $token);
    }

    /**
     * 批量发送消息
     * @param string $token 管理员token
     * @param string $sendID 发送者ID
     * @param array $recvIDs 接收者ID列表
     * @param string $senderNickname 发送者昵称
     * @param string $senderFaceURL 发送者头像
     * @param int $sessionType 会话类型
     * @param int $contentType 消息类型
     * @param string $content 消息内容文本
     * @return array
     */
    public function batchSendMsg(string $token, string $sendID, array $recvIDs, string $senderNickname = '', string $senderFaceURL = '', int $sessionType = 1, int $contentType = 101, string $content = ''): array
    {
        $data = [
            'sendID' => $sendID,
            'recvIDs' => $recvIDs,
            'senderNickname' => $senderNickname,
            'senderFaceURL' => $senderFaceURL,
            'senderPlatformID' => 0,
            'sessionType' => $sessionType,
            'contentType' => $contentType,
            'content' => ['content' => $content]
        ];
        return Utils::send(Url::$batchSendMsg, $data, '批量发送消息失败', $token);
    }

    /**
     * 清空用户消息
     * @param string $token 管理员token
     * @param string $userID 用户ID
     * @return array
     */
    public function clearMsg(string $token, string $userID): array
    {
        return Utils::send(Url::$clearMsg, ['userID' => $userID], '清空用户消息失败', $token);
    }

    /**
     * 根据seq列表删除消息
     * @param string $token 管理员token
     * @param string $userID 用户ID
     * @param string $conversationID 会话ID
     * @param array $seqs seq列表
     * @return array
     */
    public function delMsg(string $token, string $userID, string $conversationID, array $seqs): array
    {
        $data = [
            'userID' => $userID,
            'conversationID' => $conversationID,
            'seqs' => $seqs
        ];
        return Utils::send(Url::$delMsg, $data, '删除消息失败', $token);
    }

    /**
     * 撤回消息
     * @param string $token 管理员token
     * @param string $conversationID 会话ID
     * @param string $seq 消息seq
     * @param string $userID 用户ID
     * @return array
     */
    public function revokeMessage(string $token, string $conversationID, string $seq, string $userID): array
    {
        $data = [
            'conversationID' => $conversationID,
            'seq' => intval($seq),
            'userID' => $userID
        ];
        return Utils::send(Url::$revokeMessage, $data, '撤回消息失败', $token);
    }

    /**
     * 发送业务通知
     * @param string $token 管理员token
     * @param string $sendID 发送者ID
     * @param string $recvID 接收者ID
     * @param string $title 通知标题
     * @param string $content 通知内容
     * @param string $notificationUrl 通知点击跳转链接
     * @param string $ex 扩展字段
     * @return array
     */
    public function sendBusinessNotification(string $token, string $sendUserID, string $recvUserID, string $title, string $content, string $notificationUrl = '', string $ex = ''): array
    {
        $data = [
            'sendUserID' => $sendUserID,
            'recvUserID' => $recvUserID,
            'title' => $title,
            'content' => $content,
            'notificationUrl' => $notificationUrl,
            'ex' => $ex
        ];
        return Utils::send(Url::$sendBusinessNotification, $data, '发送业务通知失败', $token);
    }

    /**
     * 发送通话信令通知（不存入历史消息）
     * ContentType=1403 (SignalInfoUpdated) 属于 Notification 范围，会被 defaultDeniedTypes 过滤
     * @param string $token          管理员 token
     * @param string $sendID         发送者 ID
     * @param string $recvID         接收者 ID（单聊）
     * @param string $groupID        群组 ID（群聊，优先于 recvID）
     * @param string $senderNickname 发送者昵称
     * @param string $senderFaceURL  发送者头像
     * @param array  $signal         信令数据 { customType, status, room, inviterInfo }
     * @param int    $action         信令动作：1=invite, 2=accept, 3=reject, 4=cancel, 5=hangup, 6=update
     * @return array
     */
    public function sendSignalNotification(string $token, string $sendID, string $recvID = '', string $groupID = '', string $senderNickname = '', string $senderFaceURL = '', array $signal = [], int $action = 1): array
    {
        // action 是 OpenIM SignalInfoUpdatedElem 必填字段
        // 如果 signal 中已设置 action 则不覆盖（CallController 会自行设置）
        if (!isset($signal['action'])) {
            $signal['action'] = $action;
        }

        // 根据 action 动态设置离线推送标题
        $pushTitle = '通话通知';
        $pushDesc = '通话状态更新';
        $isOnlineOnly = true;
        // Keep call signaling out of history, but allow the initial incoming
        // call invitation to reach the offline push provider. Follow-up state
        // changes (accept/reject/hangup, etc.) should remain online-only and
        // must not create additional system notifications.
        $notOfflinePush = ((int)($signal['action'] ?? $action)) !== 1;
        $room = is_array($signal['room'] ?? null) ? $signal['room'] : [];
        $roomName = (string)($room['id'] ?? $room['roomName'] ?? '');
        $callPayload = [
            'type' => 'incoming_call',
            'action' => (int)($signal['action'] ?? $action),
            'callID' => $roomName,
            'roomName' => $roomName,
            'callUUID' => (string)($signal['callUUID'] ?? ''),
            'callType' => (string)($signal['callType'] ?? ''),
            'callerID' => $sendID,
            'callerNickname' => $senderNickname,
            'callerFaceURL' => $senderFaceURL,
            'groupID' => (string)($signal['groupID'] ?? $groupID),
            // Consumed only by the direct iOS APNs provider. Android push
            // still receives the OpenIM offline invitation.
            'voipDelivered' => ($signal['voipDelivered'] ?? false) === true,
        ];
        switch ($signal['action']) {
            case 1: $pushTitle = '来电'; $pushDesc = '有人邀请你加入通话'; break;
            case 2: $pushTitle = '已接听'; $pushDesc = '对方已接听'; break;
            case 3: $pushTitle = '已拒绝'; $pushDesc = '对方已拒绝'; break;
            case 4: $pushTitle = '已取消'; $pushDesc = '通话已取消'; break;
            case 5: $pushTitle = '通话结束'; $pushDesc = '通话已结束'; break;
            case 7: $pushTitle = '忙线中'; $pushDesc = '对方正在通话中'; break;
            case 8: $pushTitle = '未接听'; $pushDesc = '对方未接听'; break;
        }

        $data = [
            'sendID' => $sendID,
            'senderNickname' => $senderNickname,
            'senderFaceURL' => $senderFaceURL,
            'senderPlatformID' => 1,
            'contentType' => 1403,  // SignalInfoUpdated，信令消息不存历史
            'content' => $signal,   // 数组，内部 Utils::send 会 json_encode
            'isOnlineOnly' => $isOnlineOnly,  // true = 不存历史、不存 MongoDB，只实时推送
            'notOfflinePush' => $notOfflinePush,
            'offlinePushInfo' => [
                'title' => $pushTitle,
                'desc' => $pushDesc,
                'iOSBadgeCount' => true,
                'iOSPushSound' => 'linkx-call.wav',
                'ex' => json_encode($callPayload, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES),
            ],
        ];

        // 群聊优先
        if (!empty($groupID)) {
            $data['groupID'] = $groupID;
            $data['sessionType'] = 2;
        } else {
            $data['recvID'] = $recvID;
            $data['sessionType'] = 1;
        }

        return Utils::send(Url::$sendMsg, $data, '发送通话通知失败', $token);
    }

    /**
     * 批量发送通话信令通知（群组通话，向群内每个成员单独发送）
     * @param string $token          管理员 token
     * @param string $sendID         发送者 ID
     * @param string $groupID        群组 ID
     * @param string $senderNickname 发送者昵称
     * @param string $senderFaceURL  发送者头像
     * @param array  $signal         信令数据
     * @param int    $action         信令动作
     * @param array  $excludeUserIDs 排除的用户 ID（不发通知的对象）
     * @return array
     */
    public function sendGroupCallNotification(string $token, string $sendID, string $groupID, string $senderNickname = '', string $senderFaceURL = '', array $signal = [], int $action = 1, array $excludeUserIDs = []): array
    {
        // 获取群组成员
        $group = new \OpenImSdk\Api\Group();
        $members = $group->getGroupMemberList($token, $groupID);
        $memberIDs = array_column($members['data']['members'] ?? [], 'userID');

        // 排除发起者和指定用户
        $excludeUserIDs[] = $sendID;
        $targetIDs = array_filter($memberIDs, fn($id) => !in_array($id, $excludeUserIDs));

        $results = [];
        foreach ($targetIDs as $userID) {
            $results[$userID] = $this->sendSignalNotification($token, $sendID, $userID, '', $senderNickname, $senderFaceURL, $signal, $action);
        }

        return $results;
    }

    /**
     * 获取用户所有会话
     * @param string $token 管理员token
     * @param string $userID 用户ID
     * @return array
     */
    public function getAllConversations(string $token, string $userID): array
    {
        return Utils::send(Url::$getAllConversations, ['ownerUserID' => $userID], '获取用户所有会话失败', $token);
    }

    /**
     * 根据会话ID获取会话
     * @param string $token 管理员token
     * @param string $userID 用户ID
     * @param string $conversationID 会话ID
     * @return array
     */
    public function getConversation(string $token, string $userID, string $conversationID): array
    {
        $data = [
            'ownerUserID' => $userID,
            'conversationID' => $conversationID
        ];
        return Utils::send(Url::$getConversation, $data, '获取会话失败', $token);
    }

    /**
     * 根据会话ID列表获取会话
     * @param string $token 管理员token
     * @param string $userID 用户ID
     * @param array $conversationIDs 会话ID列表
     * @return array
     */
    public function getConversations(string $token, string $userID, array $conversationIDs): array
    {
        $data = [
            'ownerUserID' => $userID,
            'conversationIDs' => $conversationIDs
        ];
        return Utils::send(Url::$getConversations, $data, '获取会话列表失败', $token);
    }
}
