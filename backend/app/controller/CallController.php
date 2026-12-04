<?php

namespace app\controller;

use app\model\CallRecord;
use app\model\User;
use app\service\I18nService;
use app\service\LiveKitNodePool;
use app\service\TencentRtcService;
use app\service\VoipPushService;
use app\service\CallStateService;
use app\service\GroupService;
use app\service\ProjectScope;
use app\service\ProjectFeatureService;
use app\util\LiveKitUtil;
use OpenImSdk\Api\Message;
use OpenImSdk\Core\Config as SdkConfig;
use OpenImSdk\Core\Utils as SdkUtils;
use think\Request;
use think\facade\Db;
use think\facade\Cache;
use think\facade\Log;
use think\facade\Config;

class CallController
{
    protected string $apiKey;
    protected string $apiSecret;
    protected LiveKitNodePool $nodePool;
    protected TencentRtcService $tencentRtc;
    protected VoipPushService $voipPush;

    public function __construct()
    {
        $this->apiKey = Config::get('livekit.key') ?: 'CHANGE_ME_LIVEKIT_KEY';
        $this->apiSecret = Config::get('livekit.secret') ?: 'CHANGE_ME_LIVEKIT_SECRET';
        $this->nodePool = new LiveKitNodePool();
        $this->tencentRtc = new TencentRtcService();
        $this->voipPush = new VoipPushService();

        // 初始化 OpenIM SDK 配置
        $openimServer = env('OPENIM_API_URL', 'http://openim-server:10002');
        $openimSecret = env('OPENIM_SECRET', 'CHANGE_ME_OPENIM_SECRET');
        SdkConfig::setConfig([
            'host' => $openimServer,
            'secret' => $openimSecret,
        ]);
    }

    private function shouldVerifySignature(): bool
    {
        return Config::get('livekit.verify_signature', false);
    }

    // ========== 核心通话接口 ==========

    // 单聊房间名前缀
    private const ROOM_PREFIX = 'call_';
    // 群聊房间名前缀
    private const ROOM_GROUP_PREFIX = 'call_group_';
    // Storage retention is distinct from the server-owned 60-second invite deadline.
    private const CALL_STATE_TTL = 1800;

    /**
     * 发起通话（单聊 / 群聊）
     *
     * 请求参数:
     * - userID: string     被呼叫的用户ID（单聊）
     * - groupID: string    群组ID（群聊，优先于 userID）
     * - callType: string   c100=视频 c101=语音
     * - maxParticipants: int 最大参与人数（默认4）
     */
    public function initiate(Request $request)
    {
        $callerId = $request->userId;
        $userID = $request->post('userID', '');
        $groupID = $request->post('groupID', '');
        $callType = $request->post('callType', 'c100'); // c100=视频, c101=语音
        $maxParticipants = intval($request->post('maxParticipants', 4));

        // 必须指定 userID 或 groupID
        if (empty($userID) && empty($groupID)) {
            return I18nService::fail($request, 400, 'call.target_required');
        }

        // 不能同时指定
        if (!empty($userID) && !empty($groupID)) {
            return I18nService::fail($request, 400, 'call.target_conflict');
        }

        // 群聊时限制最大参与人数
        if ($maxParticipants < 2) $maxParticipants = 4;
        if ($maxParticipants > 20) $maxParticipants = 20;

        // 获取呼叫者信息
        $caller = $this->getUserInfo($callerId);
        if (!$caller) {
            return I18nService::fail($request, 404, 'call.caller_not_found');
        }
        // 统一使用 OpenIM user_id
        $callerOpenImID = $caller['user_id'];

        $isGroup = !empty($groupID);
        if ($groupID === '') {
            if ($callerOpenImID === $userID) return I18nService::fail($request, 400, 'call.action_unsupported', ['action' => 'self call']);
            if ($this->isOfficialServiceUser($callerOpenImID) || $this->isOfficialServiceUser($userID)) {
                return I18nService::fail($request, 403, 'call.official_service_disabled');
            }
            if ($this->isBlockedPair($callerOpenImID, $userID)) {
                return I18nService::fail($request, 403, 'call.blocked');
            }
            if (!$this->areFriends($callerOpenImID, $userID)) {
                return I18nService::fail($request, 403, 'call.not_friends');
            }
            $callee = ProjectScope::userByIm($userID);
            if ($callee && !ProjectScope::sameProject($caller, $callee)) {
                return I18nService::fail($request, 403, '不同项目的用户无法互通');
            }
            $this->reconcileUserCall($callerOpenImID);
            $this->reconcileUserCall($userID);
        } elseif (!GroupService::hasImMember($groupID, $callerOpenImID)) {
            return I18nService::fail($request, 403, 'group.not_member');
        }

        if (!ProjectFeatureService::allowsIm($callerOpenImID, ProjectFeatureService::VIDEO_CALL)) {
            return I18nService::fail($request, 403, 'project.video_call_forbidden');
        }
        if ($groupID === '') {
            if (!ProjectFeatureService::allowsIm($userID, ProjectFeatureService::VIDEO_CALL)) {
                return I18nService::fail($request, 403, 'project.video_call_forbidden');
            }
        } else {
            $group = Db::table('groups')->where('group_id', $groupID)->field('project_id')->find();
            if (empty(ProjectFeatureService::flagsForProjectId((int)($group['project_id'] ?? 0))['video_call'])) {
                return I18nService::fail($request, 403, 'project.video_call_forbidden');
            }
        }

        // 生成房间名（区分单聊和群聊，和 Go 实现一致）
        $roomName = $this->generateRoomName($callerOpenImID, $userID ?: $groupID, $isGroup);
        $callUUID = $this->generateCallUUID();

        // The business call exists before any CN2 fallback room is created.
        if (!$this->tencentRtc->isAvailable()) {
            Log::error('Tencent RTC primary provider is not configured');
            return I18nService::fail($request, 503, 'call.create_room_failed', ['reason' => 'primary media unavailable']);
        }
        $trtcRoomID = $this->tencentRtc->roomID($roomName);
        $credentials = $this->tencentRtc->credentials($roomName, $callerOpenImID, $trtcRoomID);

        // Primary media credentials are generated server-side and expire quickly.

        // 存储通话状态到 Redis
        $reserved = $this->storeCallState($roomName, $callerOpenImID, $userID, $groupID, $callType, $caller['nickname'] ?? '', '', 'tencent', $trtcRoomID, 1, $maxParticipants, $callUUID);
        if ($reserved !== 'created') {
            return I18nService::fail($request, 409, $reserved === 'target_busy' ? 'call.target_busy' : 'call.caller_busy');
        }

        // PushKit is iOS-only. Android and iOS clients without a bound VoIP
        // token continue through the existing OpenIM offline-push path.
        $voipSent = 0;
        if (!$isGroup && $userID !== '') {
            $nowMS = (int)round(microtime(true) * 1000);
            $ttl = max(15, (int)Config::get('apns_voip.call_ttl_seconds', 60));
            try {
                $voipSent = $this->voipPush->sendIncomingCall([$userID], [
                    'type' => 'incoming_call',
                    'action' => 'invite',
                    'callID' => $roomName,
                    'roomName' => $roomName,
                    'callUUID' => $callUUID,
                    'callType' => $callType,
                    'callerID' => $callerOpenImID,
                    'callerNickname' => $caller['nickname'] ?? '',
                    'callerFaceURL' => $caller['face_url'] ?? '',
                    'sentAt' => $nowMS,
                    'expiresAt' => $nowMS + $ttl * 1000,
                ]);
            } catch (\Throwable $e) {
                Log::warning('VoIP incoming-call push failed; using APNs fallback: ' . $e->getMessage());
            }
        }

        // 向被叫方/群组成员发送 OpenIM 通知
        $this->sendCallNotification(
            $callerOpenImID,
            $caller['nickname'] ?? '',
            $caller['face_url'] ?? '',
            $userID,
            $groupID,
            $roomName,
            $callType,
            'invite',
            ['callUUID' => $callUUID, 'voipDelivered' => $voipSent > 0]
        );

        return I18nService::ok($request, [
            'roomName' => $roomName,
            'callUUID' => $callUUID,
            'callType' => $callType,
        ] + $credentials + $this->callStates()->timing($this->getCallRoomState($roomName)));
    }

    /**
     * 响应通话（接受 / 拒绝）
     *
     * 请求参数:
     * - roomName: string  房间名
     * - action: string     accept=接受, reject=拒绝
     */
    public function respond(Request $request)
    {
        $userID = $request->userId;
        $roomName = $request->post('roomName', '');
        $action = $request->post('action', 'accept'); // accept | reject

        if (empty($roomName)) {
            return I18nService::fail($request, 400, 'call.room_required');
        }

        $transitionToken = bin2hex(random_bytes(16));
        if (!$this->acquireCallTransitionLock($roomName, $transitionToken)) {
            return I18nService::fail($request, 409, 'call.action_unsupported', ['action' => 'call state transition in progress']);
        }

        try {

        // 验证用户确实在这个通话中
        $userState = $this->getUserCallState($userID);
        if (!$userState || ($userState['roomName'] !== $roomName && $userState['roomName'] !== $roomName)) {
            Log::info("respond: user $userID not in room $roomName, userState=" . json_encode($userState));
        }

        $user = $this->getUserInfo($userID);
        if (!$user) {
            return I18nService::fail($request, 404, 'call.user_not_found');
        }
        // 统一使用 OpenIM user_id
        $userOpenImID = $user['user_id'];

        $roomState = $this->getCallRoomState($roomName);
        $callerID = $roomState['callerID'] ?? '';
        $groupID = $roomState['groupID'] ?? '';
        $isGroup = !empty($groupID);
        if (!$roomState || !$this->userBelongsToCall($roomState, $userOpenImID)) {
            return I18nService::fail($request, 403, 'call.room_not_found');
        }

        if (!$isGroup) {
            if ($action === 'reject') return $this->finishSingleCall($request, $roomName, $userOpenImID, 'reject');
            if ($action !== 'accept') return I18nService::fail($request, 400, 'call.action_unsupported', ['action' => $action]);
            // Prepare credentials first. The subsequent atomic commit rechecks the
            // deadline, participants and both mappings after any provider latency.
            $credentials = $this->mediaCredentials($request, $roomName, $userOpenImID, $user['nickname'] ?? '', $roomState);
            $result = $this->callStates()->accept($roomName, $userOpenImID);
            if (!in_array($result['status'], ['accepted', 'already_accepted'], true)) {
                $this->flushCallTerminal($roomName);
                return I18nService::fail($request, $result['status'] === 'forbidden' ? 403 : 409, 'call.room_not_found');
            }
            $roomState = $result['room'];
            $this->persistCallStarted($roomName, $roomState);
            if ($result['status'] === 'accepted') {
                $this->sendCallNotification($userOpenImID, $user['nickname'] ?? '', $user['face_url'] ?? '',
                    $callerID, '', $roomName, $roomState['callType'] ?? 'c100', 'accept');
            }
            return I18nService::ok($request, ['roomName' => $roomName] + $credentials + $this->callStates()->timing($roomState));
        }

        if ($action === 'reject') {
            // 拒绝：发送拒绝通知，清理状态
            $this->sendCallNotification(
                $userOpenImID, $user['nickname'] ?? '', $user['face_url'] ?? '',
                $isGroup ? '' : $callerID, $groupID, $roomName, $roomState['callType'] ?? 'c100', 'reject'
            );
            if (!$isGroup && $callerID !== '') {
                $this->sendVoipCallEvent([$callerID], $roomState, $roomName, $roomState['callType'] ?? 'c100', 'reject');
            }
            $this->sendCallHistoryMessage(
                $userOpenImID, $user['nickname'] ?? '', $user['face_url'] ?? '',
                $isGroup ? '' : $callerID, $groupID, $roomName, $roomState['callType'] ?? 'c100', 'reject'
            );

            if (!$isGroup) {
                $this->markUnconnectedCallEnded($roomName, $roomState, 2);
            }

            $this->clearUserCallState($userOpenImID, $roomName);
            $this->clearCallRoomState($roomName);
            $this->clearUserCallState($callerID, $roomName);

            return I18nService::ok($request);
        }

        // 接受：生成用户 token，发送接受通知
        $credentials = $this->mediaCredentials($request, $roomName, $userOpenImID, $user['nickname'] ?? '', $roomState);

        // 更新用户状态
        $this->storeUserCallState($userOpenImID, $roomName, 'in_call', $isGroup ? $groupID : $callerID);
        if (!$isGroup && $callerID !== '') {
            // Keep the caller durable state aligned with the accept signal so
            // status polling can recover when the real-time event is missed.
            $this->storeUserCallState($callerID, $roomName, 'in_call', $userOpenImID);
        }
        $this->markCallStarted($roomName, $roomState);
        $roomState['acceptedAt'] = time();
        $this->saveCallRoomState($roomName, $roomState);

        // 通知其他参与者
        $this->sendCallNotification(
            $userOpenImID, $user['nickname'] ?? '', $user['face_url'] ?? '',
            $isGroup ? '' : $callerID, $groupID, $roomName, $roomState['callType'] ?? 'c100', 'accept'
        );

        return I18nService::ok($request, ['roomName' => $roomName] + $credentials);
        } finally {
            $this->releaseCallTransitionLock($roomName, $transitionToken);
        }
    }

    /**
     * 获取 LiveKit Token（用于刷新 token 或主动加入）
     *
     * 请求参数:
     * - roomName: string 房间名
     */
    public function getToken(Request $request)
    {
        $userID = $request->userId;
        $roomName = $request->post('roomName', '');

        if (empty($roomName)) {
            return I18nService::fail($request, 400, 'call.room_required');
        }

        // 验证房间存在
        $roomState = $this->getCallRoomState($roomName);
        $user = $this->getUserInfo($userID);
        $userOpenImID = $user['user_id'] ?? $userID;
        if (!$roomState || !$this->userBelongsToCall($roomState, $userOpenImID)) {
            return I18nService::fail($request, 404, 'call.room_not_found');
        }
        if (empty($roomState['groupID'])) {
            $fresh = $this->callStates()->refresh($roomName, $userOpenImID);
            if ($fresh['status'] !== 'active') {
                $this->flushCallTerminal($roomName);
                return I18nService::fail($request, 404, 'call.room_not_found');
            }
            $credentials = $this->mediaCredentials($request, $roomName, $userOpenImID, $user['nickname'] ?? '', $fresh['room']);
            $fresh = $this->callStates()->refresh($roomName, $userOpenImID);
            if ($fresh['status'] !== 'active') {
                $this->flushCallTerminal($roomName);
                return I18nService::fail($request, 404, 'call.room_not_found');
            }
            return I18nService::ok($request, $credentials + $this->callStates()->timing($fresh['room']));
        }
        $credentials = $this->mediaCredentials($request, $roomName, $userOpenImID, $user['nickname'] ?? '', $roomState);

        // 更新用户状态
        $this->storeUserCallState($userOpenImID, $roomName, 'in_call', '');

        return I18nService::ok($request, $credentials);
    }

    /**
     * 结束通话
     *
     * 请求参数:
     * - roomName: string 房间名
     */
    public function end(Request $request)
    {
        $userID = $request->userId;
        $roomName = $request->post('roomName', '');

        if (empty($roomName)) {
            return I18nService::fail($request, 400, 'call.room_required');
        }

        $transitionToken = bin2hex(random_bytes(16));
        if (!$this->acquireCallTransitionLock($roomName, $transitionToken)) {
            return I18nService::fail($request, 409, 'call.action_unsupported', ['action' => 'call state transition in progress']);
        }

        try {

        // 删除 LiveKit 房间
        $roomState = $this->getCallRoomState($roomName);
        if (!$roomState && $this->callStates()->terminal($roomName)) {
            $this->flushCallTerminal($roomName);
            return I18nService::ok($request, null, 'call.ended');
        }
        $user = $this->getUserInfo($userID);
        $userOpenImID = $user['user_id'] ?? $userID;
        if ($roomState && !$this->userBelongsToCall($roomState, $userOpenImID)) {
            return I18nService::fail($request, 403, 'call.room_not_found');
        }
        if ($roomState && empty($roomState['groupID'])) {
            return $this->finishSingleCall($request, $roomName, (string)$userOpenImID, 'end');
        }
        if (($roomState['mediaProvider'] ?? 'tencent') === 'cn2' && !empty($roomState['nodeID'])) {
            try {
                $node = $this->nodePool->nodeForRoom($roomName, (string) $roomState['nodeID']);
                (new LiveKitUtil($node))->forceEndRoom($roomName);
            } catch (\Throwable $e) {
                Log::warning('Unable to end CN2 media room ' . $roomName . ': ' . $e->getMessage());
            }
        }

        $this->clearUserCallState($userOpenImID, $roomName);

        // 获取房间状态确定通话类型和通知对象
        $isGroup = str_contains($roomName, 'call_group_');
        $callType = $roomState['callType'] ?? 'c100';
        $record = $this->markCallEnded($roomName, $roomState);
        $wasConnected = !empty($roomState['acceptedAt']) || ($record && !empty($record->start_time));
        $terminalAction = $wasConnected ? 'hangup' : 'cancel';
        if (!$wasConnected && !$isGroup) {
            $record = $this->markUnconnectedCallEnded($roomName, $roomState, 3);
        }
        $duration = $record ? intval($record->duration ?? 0) : 0;

        if ($isGroup) {
            // 群通话：群主挂断时通知所有成员
            $groupID = str_replace('call_group_', '', $roomName);
            $groupID = preg_replace('/_user_[a-f0-9]+_[0-9]+$/', '', $groupID);
            $this->sendCallNotification(
                $userOpenImID, $user['nickname'] ?? '', $user['face_url'] ?? '',
                '', $groupID, $roomName, $callType, $terminalAction
            );
            $this->sendCallHistoryMessage(
                $userOpenImID, $user['nickname'] ?? '', $user['face_url'] ?? '',
                '', $groupID, $roomName, $callType, $terminalAction, $duration
            );
        } else {
            // 单聊：通知对方
            $callerID = $roomState['callerID'] ?? '';
            $recvID = $roomState['userID'] ?? '';
            $peerID = $callerID === $userOpenImID
                ? $recvID
                : $callerID;
            if (!empty($peerID)) {
                $this->sendCallNotification(
                    $userOpenImID, $user['nickname'] ?? '', $user['face_url'] ?? '',
                    $peerID, '', $roomName, $callType, $terminalAction
                );
                $this->sendVoipCallEvent([$peerID], $roomState, $roomName, $callType, $terminalAction);
                $this->sendCallHistoryMessage(
                    $userOpenImID, $user['nickname'] ?? '', $user['face_url'] ?? '',
                    $peerID, '', $roomName, $callType, $terminalAction, $duration
                );
            }
        }

        // 清理房间状态
        $this->clearCallRoomState($roomName);
        $callerID = (string) ($roomState['callerID'] ?? '');
        $receiverID = (string) ($roomState['userID'] ?? '');
        if ($callerID !== '') $this->clearUserCallState($callerID, $roomName);
        if ($receiverID !== '') $this->clearUserCallState($receiverID, $roomName);

        return I18nService::ok($request, null, 'call.ended');
        } finally {
            $this->releaseCallTransitionLock($roomName, $transitionToken);
        }
    }

    /** Atomically move the whole call from Tencent TRTC to a pinned CN2 room. */
    public function fallback(Request $request)
    {
        // CN2 is an operator-controlled emergency path. A client-side error,
        // retry exhaustion, or a malformed request must never enable it while
        // the primary Tencent route is still the product default.
        if (Config::get('livekit.fallback_enabled', false) !== true) {
            Log::notice('CN2 fallback request rejected while emergency gate is closed');
            return I18nService::fail($request, 503, 'call.create_room_failed', [
                'reason' => 'CN2 fallback is operator-disabled',
            ]);
        }
        $requestedUserID = $request->userId;
        $roomName = (string) $request->post('roomName', '');
        $failedProvider = strtolower(trim((string) $request->post('failedProvider', '')));
        $reasonCode = strtolower(trim((string) $request->post('reasonCode', '')));
        $reason = substr((string) $request->post('reason', ''), 0, 200);
        if ($roomName === '') return I18nService::fail($request, 400, 'call.room_required');
        // Do not let a generic client/network error open CN2. This endpoint
        // accepts only the one SDK error class that is known to mean that the
        // Tencent service is unavailable in the current region.
        if ($failedProvider !== 'tencent' || $reasonCode !== 'tencent-region-unavailable') {
            return I18nService::fail($request, 400, 'call.action_unsupported', ['action' => 'fallback']);
        }

        $user = $this->getUserInfo($requestedUserID);
        if (!$user) return I18nService::fail($request, 404, 'call.user_not_found');
        $userOpenImID = $user['user_id'];
        $roomState = $this->getCallRoomState($roomName);
        if (!$roomState || !$this->userBelongsToCall($roomState, $userOpenImID)) {
            return I18nService::fail($request, 403, 'call.room_not_found');
        }

        $currentProvider = strtolower(trim((string) ($roomState['mediaProvider'] ?? '')));
        if ($currentProvider === 'cn2') {
            // A duplicate request is safe only after the guarded transaction
            // has fully committed its approval marker.
            if (($roomState['cn2FallbackApproved'] ?? false) !== true) {
                return I18nService::fail($request, 409, 'call.create_room_failed', [
                    'reason' => 'CN2 room state is not emergency-approved',
                ]);
            }
            try {
                return I18nService::ok($request, $this->mediaCredentials($request, $roomName, $userOpenImID, $user['nickname'] ?? '', $roomState));
            } catch (\Throwable $e) {
                Log::warning('Approved CN2 room credentials unavailable for ' . $roomName . ': ' . $e->getMessage());
                return I18nService::fail($request, 503, 'call.create_room_failed', ['reason' => $e->getMessage()]);
            }
        }
        if ($currentProvider !== 'tencent' || ($roomState['cn2FallbackApproved'] ?? false) === true) {
            return I18nService::fail($request, 409, 'call.create_room_failed', [
                'reason' => 'call is not on the Tencent primary route',
            ]);
        }

        $lockToken = bin2hex(random_bytes(16));
        if (!$this->acquireFallbackLock($roomName, $lockToken)) {
            for ($attempt = 0; $attempt < 8; $attempt++) {
                usleep(250000);
                $roomState = $this->getCallRoomState($roomName);
                if (($roomState['mediaProvider'] ?? '') === 'cn2') break;
            }
            if (($roomState['mediaProvider'] ?? '') !== 'cn2' || ($roomState['cn2FallbackApproved'] ?? false) !== true) {
                return I18nService::fail($request, 409, 'call.create_room_failed', ['reason' => 'fallback in progress']);
            }
            try {
                return I18nService::ok($request, $this->mediaCredentials($request, $roomName, $userOpenImID, $user['nickname'] ?? '', $roomState));
            } catch (\Throwable $e) {
                Log::warning('CN2 fallback race completed without usable credentials for ' . $roomName . ': ' . $e->getMessage());
                return I18nService::fail($request, 503, 'call.create_room_failed', ['reason' => $e->getMessage()]);
            }
        }

        try {
            $roomState = $this->getCallRoomState($roomName);
            $currentProvider = strtolower(trim((string) ($roomState['mediaProvider'] ?? '')));
            if ($currentProvider === 'cn2') {
                if (($roomState['cn2FallbackApproved'] ?? false) !== true) {
                    throw new \RuntimeException('CN2 room state is not emergency-approved');
                }
            } elseif ($currentProvider !== 'tencent' || ($roomState['cn2FallbackApproved'] ?? false) === true) {
                throw new \RuntimeException('call is no longer on the Tencent primary route');
            } else {
                $node = $this->nodePool->selectFallbackNode();
                $metadata = json_encode([
                    'caller' => $roomState['callerID'] ?? '',
                    'receiver' => $roomState['userID'] ?? '',
                    'callType' => $roomState['callType'] ?? 'c101',
                    'groupID' => $roomState['groupID'] ?? '',
                    'mediaEpoch' => 2,
                ], JSON_UNESCAPED_UNICODE);
                $livekit = new LiveKitUtil($node);
                $created = $livekit->createRoom($roomName, intval($roomState['maxParticipants'] ?? 4), $metadata);
                if (($created['errCode'] ?? 1) !== 0) {
                    $this->nodePool->markFailure($node, $created['errMsg'] ?? 'create room failed');
                    throw new \RuntimeException($created['errMsg'] ?? 'CN2 media room creation failed');
                }
                $this->nodePool->bindRoom($roomName, $node);
                $roomState['mediaProvider'] = 'cn2';
                $roomState['mediaEpoch'] = max(2, intval($roomState['mediaEpoch'] ?? 1) + 1);
                $roomState['nodeID'] = $node['id'];
                $roomState['cn2FallbackApproved'] = true;
                $roomState['fallbackReason'] = $reason;
                $roomState['fallbackReasonCode'] = $reasonCode;
                $roomState['fallbackAt'] = time();
                $this->saveCallRoomState($roomName, $roomState);

                $groupID = (string) ($roomState['groupID'] ?? '');
                $peerID = ($roomState['callerID'] ?? '') === $userOpenImID
                    ? (string) ($roomState['userID'] ?? '')
                    : (string) ($roomState['callerID'] ?? '');
                $this->sendCallNotification(
                    $userOpenImID, $user['nickname'] ?? '', $user['face_url'] ?? '',
                    $groupID ? '' : $peerID, $groupID, $roomName, $roomState['callType'] ?? 'c101', 'media_switch',
                    [
                        'mediaProvider' => 'cn2',
                        'mediaEpoch' => $roomState['mediaEpoch'],
                        'cn2FallbackApproved' => true,
                    ]
                );
            }
            return I18nService::ok($request, $this->mediaCredentials($request, $roomName, $userOpenImID, $user['nickname'] ?? '', $roomState));
        } catch (\Throwable $e) {
            Log::error('CN2 fallback failed for ' . $roomName . ': ' . $e->getMessage());
            return I18nService::fail($request, 503, 'call.create_room_failed', ['reason' => $e->getMessage()]);
        } finally {
            $this->releaseFallbackLock($roomName, $lockToken);
        }
    }

    /**
     * 查询当前通话状态
     * 支持查询单聊状态和群聊状态（通过可选的 groupID 参数）
     */
    public function status(Request $request)
    {
        $userID = $request->userId;
        $groupID = $request->get('groupID', '');

        // 如果指定了 groupID，查询该群的通话状态
        if (!empty($groupID)) {
            return $this->getGroupCallStatus($request, $groupID);
        }

        // 查询单聊状态：直接从 Redis 用户状态获取
        $state = $this->reconcileUserCall((string)$userID);

        if (!$state || !isset($state['roomName'])) {
            return I18nService::ok($request, [
                'status' => 'idle',
                'roomName' => '',
                'peerID' => '',
                'callType' => '',
            ]);
        }

        // 验证 LiveKit 房间确实存在，并获取房间 metadata
        $roomState = $this->getCallRoomState($state['roomName']);
        if (!$roomState) {
            // 房间已不存在，只清理本次查询到的房间状态。上一通的延迟
            // 响应不能删除用户刚刚建立的新通话映射。
            $this->clearUserCallState($userID, (string) $state['roomName']);
            return I18nService::ok($request, [
                'status' => 'idle',
                'roomName' => '',
                'peerID' => '',
                'callType' => '',
            ]);
        }

        // 从房间 metadata 获取 callType
        return I18nService::ok($request, [
            'status' => $state['status'],
            'roomName' => $state['roomName'],
            'peerID' => $state['peerID'],
            'callType' => $roomState['callType'] ?? '',
            'callUUID' => $roomState['callUUID'] ?? '',
            'mediaProvider' => $roomState['mediaProvider'] ?? 'tencent',
            'mediaEpoch' => intval($roomState['mediaEpoch'] ?? 1),
            'cn2FallbackApproved' => ($roomState['cn2FallbackApproved'] ?? false) === true,
        ] + $this->callStates()->timing($roomState));
    }

    /**
     * 查询群通话状态
     * 直接查询 LiveKit 房间列表，匹配该群相关的房间
     */
    private function getGroupCallStatus(Request $request, string $groupID)
    {
        try {
            $redis = $this->redis();
            $activeRoomName = $redis ? (string) $redis->get('call:group:' . $groupID) : '';
            $activeRoomState = $activeRoomName !== '' ? $this->getCallRoomState($activeRoomName) : [];
            if ($activeRoomState && ($activeRoomState['groupID'] ?? '') === $groupID) {
                return I18nService::ok($request, [
                    'status' => 'group_call',
                    'roomName' => $activeRoomName,
                    'peerID' => $groupID,
                    'groupID' => $groupID,
                    'callType' => $activeRoomState['callType'] ?? 'c100',
                    'callUUID' => $activeRoomState['callUUID'] ?? '',
                    'callerID' => $activeRoomState['callerID'] ?? '',
                    'callerNickname' => $activeRoomState['callerNickname'] ?? '',
                    'mediaProvider' => $activeRoomState['mediaProvider'] ?? 'tencent',
                    'mediaEpoch' => intval($activeRoomState['mediaEpoch'] ?? 1),
                    'cn2FallbackApproved' => ($activeRoomState['cn2FallbackApproved'] ?? false) === true,
                    'mediaNode' => $activeRoomState['nodeID'] ?? '',
                ]);
            }
            $rooms = [];
            foreach ($this->nodePool->allNodes() as $node) {
                $result = (new LiveKitUtil($node))->listRooms();
                if ($result['errCode'] !== 0) continue;
                foreach ($result['data']['rooms'] ?? [] as $room) {
                    $room['_nodeID'] = $node['id'];
                    $rooms[] = $room;
                }
            }

            $prefix = 'call_group_' . $groupID;

            foreach ($rooms as $room) {
                if (str_starts_with($room['name'], $prefix)) {
                    // 解析房间 metadata 获取通话信息
                    $metadata = [];
                    if (!empty($room['metadata'])) {
                        $metadata = json_decode($room['metadata'], true) ?: [];
                    }

                    return I18nService::ok($request, [
                        'status' => 'group_call',
                        'roomName' => $room['name'],
                        'peerID' => $groupID,
                        'groupID' => $groupID,
                        'callType' => $metadata['callType'] ?? 'c100',
                        'callerID' => $metadata['caller'] ?? '',
                        'callerNickname' => $metadata['callerNickname'] ?? '',
                        'numParticipants' => $room['numParticipants'] ?? 0,
                        'mediaNode' => $room['_nodeID'] ?? '',
                    ]);
                }
            }

            // 没找到该群的通话
            return I18nService::ok($request, [
                'status' => 'idle',
                'roomName' => '',
                'peerID' => '',
                'groupID' => $groupID,
            ]);
        } catch (\Exception $e) {
            Log::warning('getGroupCallStatus error: ' . $e->getMessage());
            return I18nService::ok($request, [
                'status' => 'idle',
                'roomName' => '',
                'peerID' => '',
                'groupID' => $groupID,
            ]);
        }
    }

    /**
     * 发送通话实时信令（busy / no_reply）
     * 通过 1403 SignalInfoUpdated 发送，不存入聊天列表
     *
     * 请求参数:
     * - action: string   busy=忙线, no_reply=未接听
     * - roomName: string 房间名
     * - groupID: string  群组 ID（群通话时选填）
     * - recvID: string   接收者 ID（单聊时选填，不填时从房间状态获取）
     */
    public function signal(Request $request)
    {
        $userID = $request->userId;
        $action = $request->post('action', '');
        $roomName = $request->post('roomName', '');
        $groupID = $request->post('groupID', '');
        $recvID = $request->post('recvID', '');

        if (empty($action)) {
            return I18nService::fail($request, 400, 'call.action_required');
        }
        if (empty($roomName)) {
            return I18nService::fail($request, 400, 'call.room_required');
        }

        // 只允许实时信令动作
        $allowedActions = ['busy', 'no_reply'];
        if (!in_array($action, $allowedActions)) {
            return I18nService::fail($request, 400, 'call.action_unsupported', ['action' => $action]);
        }

        // 获取房间状态
        $roomState = $this->getCallRoomState($roomName);
        if (!$roomState) {
            Log::info("signal: room not found, roomName=$roomName, action=$action");
            return I18nService::ok($request); // 房间已清理也返回成功
        }

        $user = $this->getUserInfo($userID);
        if (!$user) {
            return I18nService::fail($request, 404, 'call.user_not_found');
        }
        $userOpenImID = $user['user_id'];
        if (!$this->userBelongsToCall($roomState, $userOpenImID)) {
            return I18nService::fail($request, 403, 'call.room_not_found');
        }
        $callType = $roomState['callType'] ?? 'c100';

        if (empty($roomState['groupID'])) {
            return $this->finishSingleCall($request, $roomName, $userOpenImID, $action);
        }

        if (!empty($groupID)) {
            // 群通话：通知群内所有成员
            $this->sendCallNotification(
                $userOpenImID, $user['nickname'] ?? '', $user['face_url'] ?? '',
                '', $groupID, $roomName, $callType, $action
            );
            $this->sendCallHistoryMessage(
                $userOpenImID, $user['nickname'] ?? '', $user['face_url'] ?? '',
                '', $groupID, $roomName, $callType, $action
            );
        } else {
            // 单聊：确定通知对象
            $peerID = $recvID;
            if (empty($peerID)) {
                $peerID = ($roomState['callerID'] ?? '') === $userOpenImID
                    ? ($roomState['userID'] ?? '')
                    : ($roomState['callerID'] ?? '');
            }

            if (empty($peerID)) {
                Log::warning("signal: peer not found, roomName=$roomName, userID=$userID");
                return I18nService::ok($request);
            }

            $this->sendCallNotification(
                $userOpenImID, $user['nickname'] ?? '', $user['face_url'] ?? '',
                $peerID, '', $roomName, $callType, $action
            );
            $this->sendVoipCallEvent([$peerID], $roomState, $roomName, $callType, $action);
            $this->sendCallHistoryMessage(
                $userOpenImID, $user['nickname'] ?? '', $user['face_url'] ?? '',
                $peerID, '', $roomName, $callType, $action
            );
            $this->markUnconnectedCallEnded($roomName, $roomState, 0);
        }

        // 忙线或无人接听后通话已经结束，清理双方状态。
        if (in_array($action, ['busy', 'no_reply'], true)) {
            $this->clearCallRoomState($roomName);
            $callerID = $roomState['callerID'] ?? '';
            $recvID = $roomState['userID'] ?? '';
            if ($callerID) $this->clearUserCallState($callerID, $roomName);
            if ($recvID) $this->clearUserCallState($recvID, $roomName);
        }

        return I18nService::ok($request);
    }

    // ========== LiveKit Webhook ==========

    /**
     * LiveKit Webhook 回调处理
     */
    public function webhook(Request $request)
    {
        try {
            if ($this->shouldVerifySignature()) {
                $signature = $request->header('Authorization') ?: $request->header('Livekit-Signature');
                if ($signature && !$this->verifySignature($signature, $request->getContent())) {
                    Log::warning('LiveKit webhook signature verification failed');
                    return json(['error' => 'unauthorized'], 401);
                }
            }

            $body = $request->getContent();
            $event = json_decode($body, true);

            if (!$event || !isset($event['event'])) {
                return json(['error' => 'invalid payload']);
            }

            Log::info('LiveKit webhook: ' . json_encode($event));

            switch ($event['event']) {
                case 'room_finished':
                    if (isset($event['room']['name'])) {
                        $this->handleRoomFinished($event['room']['name'], $event['room']['metadata'] ?? '');
                    }
                    break;

                case 'participant_joined':
                    if (isset($event['room']['name'], $event['participant']['identity'])) {
                        $this->handleParticipantJoined(
                            $event['room']['name'],
                            $event['participant']['identity'],
                            $event['participant']['name'] ?? '',
                            $event['room']['metadata'] ?? ''
                        );
                    }
                    break;

                case 'participant_left':
                    if (isset($event['participant']['identity'])) {
                        $this->handleParticipantLeft(
                            $event['room']['name'] ?? '',
                            $event['participant']['identity'],
                            $event['participant']['join_time'] ?? 0
                        );
                    }
                    break;

                default:
                    Log::info('Unhandled event type: ' . $event['event']);
                    break;
            }

            return json(['status' => 'ok']);
        } catch (\Exception $e) {
            Log::error('Call webhook error: ' . $e->getMessage());
            return json(['error' => $e->getMessage()], 500);
        }
    }

    /**
     * 获取用户通话记录列表
     */
    public function records(Request $request)
    {
        $userId = $request->userId;
        $page = $request->get('page', 1);
        $pageSize = $request->get('pageSize', 20);

        $query = CallRecord::where(function($q) use ($userId) {
            $q->where('caller_id', $userId)->whereOr('receiver_id', $userId);
        })->where('caller_id', '<>', '')->order('created_at', 'desc');

        $total = $query->count();
        $records = $query->page($page, $pageSize)->select();

        return I18nService::ok($request, [
            'total' => $total,
            'records' => $records,
        ]);
    }

    // ========== Webhook 处理方法 ==========

    private function handleRoomFinished(string $roomName, string $metadata)
    {
        if (strpos($roomName, self::ROOM_GROUP_PREFIX) !== 0) {
            $room = $this->getCallRoomState($roomName);
            if ($room) $this->callStates()->terminate($roomName, (string)($room['callerID'] ?? ''), 'end');
            $this->flushCallTerminal($roomName);
            return;
        }
        $caller = '';
        $receiver = '';
        $callType = 'c100';

        if ($metadata) {
            $meta = json_decode($metadata, true);
            if ($meta) {
                $caller = $meta['caller'] ?? '';
                $receiver = $meta['receiver'] ?? '';
                $callType = $meta['callType'] ?? 'c100';
            }
        }

        if (!$caller || !$receiver) {
            $parts = explode('_', $roomName);
            if (count($parts) >= 3) {
                $caller = $caller ?: ($parts[1] ?? '');
                $receiver = $receiver ?: ($parts[2] ?? '');
            }
        }

        if (!$caller || !$receiver) {
            Log::warning("handleRoomFinished: missing caller/receiver, room=$roomName");
            return;
        }

        $record = CallRecord::where('room_name', $roomName)->find();
        if (!$record) {
            CallRecord::create([
                'room_name' => $roomName,
                'caller_id' => $caller,
                'receiver_id' => $receiver,
                'call_type' => $callType,
                'status' => 4,
                'end_time' => date('Y-m-d H:i:s'),
            ]);
        }

        // 清理 Redis
        $this->clearCallRoomState($roomName);
    }

    private function handleParticipantJoined(string $roomName, string $identity, string $displayName = '', string $metadata = '')
    {
        if (strpos($roomName, self::ROOM_GROUP_PREFIX) !== 0) {
            // Media transport joins are not acceptance. Late webhooks cannot
            // revive a terminal room or overwrite a newer user-to-room mapping.
            $room = $this->getCallRoomState($roomName);
            if (!$room) return;
            $result = $this->callStates()->refresh($roomName, $identity);
            if ($result['status'] === 'active' && !empty($result['room']['acceptedAt'])) {
                $this->persistCallStarted($roomName, $result['room']);
            }
            $this->flushCallTerminal($roomName);
            return;
        }
        $record = CallRecord::where('room_name', $roomName)->find();

        if (!$record) {
            $caller = '';
            $receiver = '';
            $callType = 'c101';

            if ($metadata) {
                $meta = json_decode($metadata, true);
                if ($meta) {
                    $caller = $meta['caller'] ?? '';
                    $receiver = $meta['receiver'] ?? '';
                    $callType = $meta['callType'] ?? 'c101';
                }
            }

            if (!$caller || !$receiver) {
                $parts = explode('_', $roomName);
                if (count($parts) >= 3) {
                    $caller = $parts[1] ?? '';
                    $receiver = $parts[2] ?? '';
                }
            }

            Log::info("Create call record from participant_joined: room=$roomName, identity=$identity");

            CallRecord::create([
                'room_name' => $roomName,
                'caller_id' => $caller,
                'receiver_id' => $receiver,
                'call_type' => $callType,
                'status' => 1,
                'start_time' => date('Y-m-d H:i:s'),
            ]);
        } elseif ($record->status == 0) {
            $record->status = 1;
            $record->start_time = date('Y-m-d H:i:s');
            $record->save();
        }

        // 更新 Redis 用户状态
        $this->storeUserCallState($identity, $roomName, 'in_call', '');
    }

    private function handleParticipantLeft(string $roomName, string $identity, $joinTime)
    {
        if (strpos($roomName, self::ROOM_GROUP_PREFIX) !== 0) {
            // A browser reconnect can emit a late leave for its previous media
            // participant. This is not an authenticated business hangup. Keep
            // the recovery window; pending calls still expire independently.
            return;
        }
        $record = CallRecord::where('room_name', $roomName)->find();
        if (!$record) return;

        if ($record->status == 1) {
            $startTime = strtotime($record->start_time);
            $duration = time() - $startTime;
            $record->duration = max(0, $duration);
            $record->status = 4;
            $record->end_time = date('Y-m-d H:i:s');
            $record->save();
        } elseif ($record->status == 0) {
            $record->status = 0;
            $record->end_time = date('Y-m-d H:i:s');
            $record->save();
        }

        $this->clearUserCallState($identity, $roomName);
    }

    // ========== 验证签名 ==========

    private function verifySignature(string $signature, string $body): bool
    {
        if (str_starts_with($signature, 'Bearer ')) {
            $token = substr($signature, 7);
            return $token === $this->apiSecret;
        }

        $parts = explode(',', $signature);
        $expectedSignature = '';
        foreach ($parts as $part) {
            $kv = explode('=', trim($part));
            if ($kv[0] === 'v') {
                $expectedSignature = $kv[1] ?? '';
                break;
            }
        }

        $expected = hash_hmac('sha256', $body, $this->apiSecret);
        return hash_equals($expectedSignature, $expected);
    }

    // ========== 辅助方法 ==========

    /**
     * 获取 Redis 客户端
     */
    private function redis()
    {
        try {
            return Cache::store('redis')->handler();
        } catch (\Exception $e) {
            Log::warning('Redis unavailable: ' . $e->getMessage());
            return null;
        }
    }

    private function callStates(): CallStateService
    {
        return new CallStateService($this->redis());
    }

    private function reconcileUserCall(string $userID): ?array
    {
        $states = $this->callStates();
        $user = $states->getUser($userID);
        $roomName = (string)($user['roomName'] ?? $user['room'] ?? '');
        if ($roomName === '') return $user;
        $states->expire($roomName);
        if (!$states->getRoom($roomName)) $states->clearUser($userID, $roomName);
        $this->flushCallTerminal($roomName);
        return $states->getUser($userID);
    }

    private function finishSingleCall(Request $request, string $roomName, string $actor, string $action)
    {
        $result = $this->callStates()->terminate($roomName, $actor, $action);
        if ($result['status'] === 'forbidden') return I18nService::fail($request, 403, 'call.room_not_found');
        if (!in_array($result['status'], ['ended', 'expired', 'missing', 'connected'], true)) {
            return I18nService::fail($request, 409, 'call.room_not_found');
        }
        if ($result['status'] === 'connected') {
            return I18nService::ok($request, ['status' => 'in_call', 'roomName' => $roomName]
                + $this->callStates()->timing($result['room']));
        }
        $this->flushCallTerminal($roomName);
        return I18nService::ok($request, ['status' => 'idle', 'roomName' => ''] + $this->callStates()->timing([]));
    }

    /** No API route: invoked by the independent call:expire CLI worker. */
    public function expireUnansweredCalls(): array
    {
        $states = $this->callStates();
        $indexed = $states->indexLegacyBatch();
        $expired = $states->expireDue();
        $delivered = $states->drainTerminals(function (array $event): void { $this->applyCallTerminal($event); });
        return ['indexed' => $indexed, 'expired' => $expired, 'records' => $delivered, 'failed' => $states->drainFailures];
    }

    private function flushCallTerminal(string $roomName): void
    {
        try {
            $this->callStates()->drainTerminal($roomName, function (array $event): void { $this->applyCallTerminal($event); });
        } catch (\Throwable $error) {
            // The durable Redis outbox remains queued for the worker. A DB or
            // notification failure must never restore a terminal call to busy.
            Log::warning('Call terminal processing deferred', ['code' => 'CALL_TERMINAL_RETRY']);
        }
    }

    private function withCallRecordLock(string $roomName, callable $work)
    {
        // room_name is indexed, not unique, in the existing schema. Serialize
        // record creation in MySQL as well as Redis, including worker retries.
        $key = 'call-record:' . substr(hash('sha256', $roomName), 0, 48);
        $row = Db::query('SELECT GET_LOCK(?, 5) AS acquired', [$key]);
        if ((int)($row[0]['acquired'] ?? 0) !== 1) throw new \RuntimeException('Call record lock unavailable');
        try { return Db::transaction($work); }
        finally { Db::query('SELECT RELEASE_LOCK(?) AS released', [$key]); }
    }

    private function persistCallStarted(string $roomName, array $room): void
    {
        $this->withCallRecordLock($roomName, function () use ($roomName, $room): void {
            $record = CallRecord::where('room_name', $roomName)->find();
            // A terminal worker may win before this request reaches MySQL.
            if ($record) return;
            CallRecord::create([
                'room_name' => $roomName, 'caller_id' => $room['callerID'], 'receiver_id' => $room['userID'],
                'caller_nickname' => $room['callerNickname'] ?? null,
                'call_type' => $room['callType'] ?? 'c101', 'status' => 1,
                'start_time' => date('Y-m-d H:i:s', (int)$room['acceptedAt']),
            ]);
        });
    }

    private function persistCallTerminalRecord(array $event): void
    {
        $roomName = (string)$event['roomName'];
        $status = (int)$event['terminalRecordStatus'];
        $endedAt = (int)$event['endedAt'];
        $acceptedAt = (int)($event['acceptedAt'] ?? 0);
        $duration = $acceptedAt > 0 ? max(0, $endedAt - $acceptedAt) : 0;
        $this->withCallRecordLock($roomName, function () use ($roomName, $event, $status, $endedAt, $acceptedAt, $duration): void {
            $record = CallRecord::where('room_name', $roomName)->find();
            $values = [
                'room_name' => $roomName, 'caller_id' => $event['callerID'], 'receiver_id' => $event['userID'],
                'caller_nickname' => $event['callerNickname'] ?? null, 'call_type' => $event['callType'] ?? 'c101',
                'status' => $status, 'duration' => $duration,
                'start_time' => $acceptedAt > 0 ? date('Y-m-d H:i:s', $acceptedAt) : null,
                'end_time' => date('Y-m-d H:i:s', $endedAt),
            ];
            if (!$record) CallRecord::create($values);
            elseif ((int)$record->status === 1) $record->save($values);
        });
    }

    private function applyCallTerminal(array $event): void
    {
        $this->persistCallTerminalRecord($event);
        $roomName = (string)$event['roomName'];
        $acceptedAt = (int)($event['acceptedAt'] ?? 0);
        $duration = $acceptedAt > 0 ? max(0, (int)$event['endedAt'] - $acceptedAt) : 0;
        $this->nodePool->releaseRoom($roomName);
        if (($event['mediaProvider'] ?? '') === 'cn2' && !empty($event['nodeID'])) {
            try {
                $node = $this->nodePool->nodeForRoom($roomName, (string)$event['nodeID']);
                (new LiveKitUtil($node))->forceEndRoom($roomName);
            } catch (\Throwable $error) { Log::warning('Terminal media cleanup deferred', ['code' => 'CALL_MEDIA_CLEANUP']); }
        }
        $actor = (string)($event['endedBy'] ?? $event['callerID']);
        $peer = $actor === $event['callerID'] ? $event['userID'] : $event['callerID'];
        $identity = $this->getUserInfo($actor) ?: [];
        $kind = $event['callType'] ?? 'c101';
        $action = $event['terminalAction'];
        $this->sendCallNotification($actor, $identity['nickname'] ?? '', $identity['face_url'] ?? '',
            $peer, '', $roomName, $kind, $action, ['callUUID' => $event['callUUID'] ?? '']);
        $this->sendVoipCallEvent([$event['callerID'], $event['userID']], $event, $roomName, $kind, $action);
        $this->sendCallHistoryMessage($actor, $identity['nickname'] ?? '', $identity['face_url'] ?? '',
            $peer, '', $roomName, $kind, $action, $duration, true);
    }

    /**
     * 存储房间通话状态
     * 单聊：caller=calling, callee=ringing
     * 群聊：caller=group_call
     */
    private function storeCallState(string $roomName, string $callerID, string $userID, string $groupID, string $callType, string $callerNickname, string $nodeID = '', string $mediaProvider = 'tencent', int $trtcRoomID = 0, int $mediaEpoch = 1, int $maxParticipants = 4, string $callUUID = ''): string
    {
        $redis = $this->redis();
        if (!$redis) throw new \RuntimeException('Call state storage unavailable');

        $key = 'call:room:' . $roomName;
        $state = [
            'roomName' => $roomName,
            'callerID' => $callerID,
            'callerNickname' => $callerNickname,
            'userID' => $userID,
            'groupID' => $groupID,
            'callType' => $callType,
            'callUUID' => $callUUID,
            'nodeID' => $nodeID,
            'mediaProvider' => $mediaProvider,
            'mediaEpoch' => $mediaEpoch,
            // Only the guarded fallback transaction may set this to true.
            'cn2FallbackApproved' => false,
            'trtcRoomID' => $trtcRoomID,
            'maxParticipants' => $maxParticipants,
            'createdAt' => time(),
        ];
        if ($groupID === '') return $this->callStates()->create($state);
        $data = json_encode($state, JSON_UNESCAPED_UNICODE);

        // Existing group retention is unchanged.
        $redis->setex($key, self::CALL_STATE_TTL, $data);
        if ($groupID !== '') {
            $redis->setex('call:group:' . $groupID, self::CALL_STATE_TTL, $roomName);
        }
        // 用户状态 - 区分单聊和群聊（和 Go 实现一致）
        if (!empty($groupID)) {
            // 群通话：存储群主的 group_call 状态
            $this->storeUserCallState($callerID, $roomName, 'group_call', $groupID);
        } else {
            // 单聊：caller=calling, callee=ringing
            $this->storeUserCallState($callerID, $roomName, 'calling', $userID);
            if (!empty($userID)) {
                $this->storeUserCallState($userID, $roomName, 'ringing', $callerID);
            }
        }
        return 'created';
    }

    /**
     * 存储用户通话状态
     */
    private function storeUserCallState(string $userID, string $roomName, string $status, string $peerID)
    {
        $redis = $this->redis();
        if (!$redis) return;

        $key = 'call:user:' . $userID;
        $data = json_encode([
            'roomName' => $roomName,
            'status' => $status,
            'peerID' => $peerID,
            'updatedAt' => time(),
            // 兼容 Go 实现的 JSON 格式（CallState 结构）
            'room' => $roomName,
        ], JSON_UNESCAPED_UNICODE);

        $redis->setex($key, self::CALL_STATE_TTL, $data);
    }

    /**
     * 获取房间通话状态
     */
    private function getCallRoomState(string $roomName): array
    {
        $redis = $this->redis();
        if (!$redis) return [];

        $key = 'call:room:' . $roomName;
        $data = $redis->get($key);
        if ($data) {
            return json_decode($data, true) ?: [];
        }
        return [];
    }

    private function saveCallRoomState(string $roomName, array $roomState): void
    {
        if (empty($roomState['groupID'])) {
            if (!$this->callStates()->saveMediaState($roomName, $roomState)) throw new \RuntimeException('Call state changed during media setup');
            return;
        }
        $redis = $this->redis();
        if (!$redis) throw new \RuntimeException('Call state storage unavailable');
        $redis->setex('call:room:' . $roomName, self::CALL_STATE_TTL, json_encode($roomState, JSON_UNESCAPED_UNICODE));
    }

    private function userBelongsToCall(array $roomState, string $userID): bool
    {
        if ($userID === (string) ($roomState['callerID'] ?? '')) return true;
        if ($userID === (string) ($roomState['userID'] ?? '')) return true;
        $groupID = (string) ($roomState['groupID'] ?? '');
        return $groupID !== '' && GroupService::hasImMember($groupID, $userID);
    }

    private function areFriends(string $left, string $right): bool
    {
        if ($left === '' || $right === '') return false;
        return (bool) Db::table('user_friends')
            ->where('status', 1)
            ->where(function ($query) use ($left, $right) {
                $query->where(function ($inner) use ($left, $right) {
                    $inner->where('owner_im_user_id', $left)->where('friend_im_user_id', $right);
                })->whereOr(function ($inner) use ($left, $right) {
                    $inner->where('owner_im_user_id', $right)->where('friend_im_user_id', $left);
                });
            })
            ->find();
    }

    private function isBlockedPair(string $left, string $right): bool
    {
        if ($left === '' || $right === '') return false;
        return (bool) Db::table('user_blacklist')
            ->where('status', 1)
            ->where(function ($query) use ($left, $right) {
                $query->where(function ($inner) use ($left, $right) {
                    $inner->where('owner_im_user_id', $left)->where('black_im_user_id', $right);
                })->whereOr(function ($inner) use ($left, $right) {
                    $inner->where('owner_im_user_id', $right)->where('black_im_user_id', $left);
                });
            })
            ->find();
    }

    private function isOfficialServiceUser(string $userID): bool
    {
        if ($userID === '') return false;
        foreach ($this->officialServiceIds() as $id) {
            if ($id === $userID) return true;
        }
        return false;
    }

    private function officialServiceIds(): array
    {
        static $ids = null;
        if ($ids !== null) return $ids;
        $ids = [];
        try {
            $rows = Db::table('system_configs')
                ->whereIn('key', ['openim_friend_uid', 'openim_retired_service_uids'])
                ->column('value', 'key');
            $current = trim((string)(explode(',', (string)($rows['openim_friend_uid'] ?? ''))[0] ?? ''));
            $retired = array_filter(array_map('trim', explode(',', (string)($rows['openim_retired_service_uids'] ?? ''))));
            $ids = array_values(array_unique(array_filter(array_merge([$current], $retired))));
        } catch (\Throwable $e) {
            $ids = [];
        }
        return $ids;
    }

    private function mediaCredentials(Request $request, string $roomName, string $userID, string $nickname, array $roomState): array
    {
        $provider = strtolower(trim((string) ($roomState['mediaProvider'] ?? 'tencent')));
        $epoch = max(1, intval($roomState['mediaEpoch'] ?? 1));
        if ($provider === 'cn2') {
            if (($roomState['cn2FallbackApproved'] ?? false) !== true) {
                throw new \RuntimeException('CN2 media route is not emergency-approved');
            }
            $node = $this->nodePool->nodeForRoom($roomName, (string) ($roomState['nodeID'] ?? ''));
            if (($node['fallback'] ?? false) !== true || ($node['enabled'] ?? false) !== true) {
                throw new \RuntimeException('Selected media node is not an approved CN2 fallback node');
            }
            $livekit = new LiveKitUtil($node);
            if (!$livekit->roomExists($roomName)) throw new \RuntimeException('CN2 media room is unavailable');
            return [
                'mediaProvider' => 'cn2',
                'mediaEpoch' => $epoch,
                'cn2FallbackApproved' => true,
                'serverURL' => $this->clientURLForNode($request, $node),
                'mediaNode' => $node['id'],
                'token' => $livekit->getToken($roomName, $userID, $nickname),
            ];
        }

        $credentials = $this->tencentRtc->credentials($roomName, $userID, intval($roomState['trtcRoomID'] ?? 0));
        $credentials['mediaEpoch'] = $epoch;
        $credentials['cn2FallbackApproved'] = false;
        return $credentials;
    }

    private function acquireCallTransitionLock(string $roomName, string $token): bool
    {
        $redis = $this->redis();
        if (!$redis) return false;
        $key = 'call:transition-lock:' . $roomName;
        $deadline = microtime(true) + 5.0;
        do {
            if ($redis->set($key, $token, ['NX', 'EX' => 20])) return true;
            usleep(50000);
        } while (microtime(true) < $deadline);
        return false;
    }

    private function releaseCallTransitionLock(string $roomName, string $token): void
    {
        $redis = $this->redis();
        if (!$redis) return;
        $key = 'call:transition-lock:' . $roomName;
        $script = "if redis.call('get', KEYS[1]) == ARGV[1] then return redis.call('del', KEYS[1]) else return 0 end";
        try { $redis->eval($script, [$key, $token], 1); } catch (\Throwable $e) {
            Log::warning('Call transition lock release failed: ' . $e->getMessage());
        }
    }

    private function acquireFallbackLock(string $roomName, string $token): bool
    {
        $redis = $this->redis();
        if (!$redis) return false;
        return (bool) $redis->set('call:fallback-lock:' . $roomName, $token, ['NX', 'EX' => 15]);
    }

    private function releaseFallbackLock(string $roomName, string $token): void
    {
        $redis = $this->redis();
        if (!$redis) return;
        $key = 'call:fallback-lock:' . $roomName;
        $script = "if redis.call('get', KEYS[1]) == ARGV[1] then return redis.call('del', KEYS[1]) else return 0 end";
        try { $redis->eval($script, [$key, $token], 1); } catch (\Throwable $e) {
            Log::warning('Fallback lock release failed: ' . $e->getMessage());
        }
    }

    private function markCallStarted(string $roomName, array $roomState): void
    {
        $record = CallRecord::where('room_name', $roomName)->find();
        if (!$record) {
            CallRecord::create([
                'room_name' => $roomName,
                'caller_id' => $roomState['callerID'] ?? '',
                'receiver_id' => $roomState['userID'] ?? '',
                'call_type' => $roomState['callType'] ?? 'c101',
                'status' => 1,
                'start_time' => date('Y-m-d H:i:s'),
            ]);
        }
    }

    private function markCallEnded(string $roomName, array $roomState): ?CallRecord
    {
        $record = CallRecord::where('room_name', $roomName)->find();
        if (!$record) return null;
        if ((int)$record->status !== 1 || !$record->start_time) return $record;
        $record->duration = max(0, time() - strtotime((string) $record->start_time));
        $record->status = 4;
        $record->end_time = date('Y-m-d H:i:s');
        $record->save();
        return $record;
    }

    private function markUnconnectedCallEnded(string $roomName, array $roomState, int $status): ?CallRecord
    {
        $callerID = (string)($roomState['callerID'] ?? '');
        $receiverID = (string)($roomState['userID'] ?? '');
        if ($roomName === '' || $callerID === '' || $receiverID === '') return null;

        $record = CallRecord::where('room_name', $roomName)->find();
        if (!$record) {
            return CallRecord::create([
                'room_name' => $roomName,
                'caller_id' => $callerID,
                'caller_nickname' => $roomState['callerNickname'] ?? null,
                'receiver_id' => $receiverID,
                'call_type' => $roomState['callType'] ?? 'c101',
                'status' => $status,
                'duration' => 0,
                'end_time' => date('Y-m-d H:i:s'),
            ]);
        }

        if ((int)$record->status !== 1 && (int)$record->status !== 4) {
            $record->status = $status;
            $record->duration = 0;
            $record->end_time = date('Y-m-d H:i:s');
            $record->save();
        }
        return $record;
    }

    /**
     * 获取用户通话状态
     */
    private function getUserCallState(string $userID): ?array
    {
        $redis = $this->redis();
        if (!$redis) return null;

        $key = 'call:user:' . $userID;
        $data = $redis->get($key);
        if ($data) {
            return json_decode($data, true) ?: null;
        }
        return null;
    }

    /**
     * 清理房间通话状态
     */
    private function clearCallRoomState(string $roomName)
    {
        $this->nodePool->releaseRoom($roomName);
        $redis = $this->redis();
        if (!$redis) return;

        $key = 'call:room:' . $roomName;
        $state = $this->getCallRoomState($roomName);
        $groupID = (string) ($state['groupID'] ?? '');
        if ($groupID !== '') {
            $groupKey = 'call:group:' . $groupID;
            if ((string) $redis->get($groupKey) === $roomName) $redis->del($groupKey);
        }
        $redis->del($key);
    }

    /**
     * Build the signaling URL on the domain currently used by the client.
     * The path identifies the selected media node; WebRTC media itself goes
     * directly to the IP advertised by that LiveKit node.
     */
    private function clientURLForNode(Request $request, array $node): string
    {
        $explicit = trim((string) ($node['client_url'] ?? ''));
        if (preg_match('#^wss?://#i', $explicit)) return rtrim($explicit, '/');

        $path = trim((string) ($node['client_path'] ?? ''));
        if ($path === '') $path = '/livekit/' . rawurlencode((string) ($node['id'] ?? 'fallback'));
        if ($path[0] !== '/') $path = '/' . $path;

        $host = strtolower((string) $request->host());
        $host = preg_replace('/[^a-z0-9.:-]/', '', $host);
        if ($host === '') $host = 'app.linkx.buzz';
        return 'wss://' . $host . rtrim($path, '/');
    }

    /**
     * 清理用户通话状态
     */
    private function clearUserCallState(string $userID, string $expectedRoomName = '')
    {
        if ($expectedRoomName !== '') {
            $this->callStates()->clearUser($userID, $expectedRoomName);
            return;
        }
        $redis = $this->redis();
        if (!$redis) return;

        $key = 'call:user:' . $userID;
        if ($expectedRoomName !== '') {
            $current = $redis->get($key);
            if (!$current) return;
            $state = json_decode($current, true) ?: [];
            $currentRoomName = (string) ($state['roomName'] ?? $state['room'] ?? '');
            if ($currentRoomName !== $expectedRoomName) {
                Log::info("Skip stale call state cleanup: user=$userID expectedRoom=$expectedRoomName currentRoom=$currentRoomName");
                return;
            }
        }
        $redis->del($key);
    }

    /**
     * 生成房间名
     * 与 Go 实现保持一致：单聊 call_{callerID}_{receiverID}_{timestamp}
     * 群聊 call_group_{groupID}_{callerID}_{timestamp}
     */
    private function generateRoomName(string $callerID, string $targetID, bool $isGroup = false): string
    {
        $prefix = $isGroup ? self::ROOM_GROUP_PREFIX : self::ROOM_PREFIX;
        $ts = intval(microtime(true) * 1000);
        return sprintf('%s%s_%s_%d', $prefix, $isGroup ? $targetID : $callerID, $isGroup ? $callerID : $targetID, $ts);
    }

    private function generateCallUUID(): string
    {
        $bytes = random_bytes(16);
        $bytes[6] = chr((ord($bytes[6]) & 0x0f) | 0x40);
        $bytes[8] = chr((ord($bytes[8]) & 0x3f) | 0x80);
        $hex = bin2hex($bytes);
        return sprintf('%s-%s-%s-%s-%s',
            substr($hex, 0, 8),
            substr($hex, 8, 4),
            substr($hex, 12, 4),
            substr($hex, 16, 4),
            substr($hex, 20, 12)
        );
    }

    /**
     * 获取用户信息
     * $userID 可能是 OpenIM user_id (user_xxx) 或数据库自增 ID（来自 JWT token）
     */
    private function getUserInfo(string $userID): ?array
    {
        // JWT token 中 user_id 可能是 OpenIM user_id 或数据库自增 ID
        $user = User::where('user_id', $userID)->find();
        if (!$user) {
            // 尝试按数据库 ID 查询
            $user = User::where('id', $userID)->find();
        }
        if (!$user) return null;
        return [
            'user_id' => $user->user_id,
            'project_id' => (int)$user->project_id,
            'nickname' => $user->nickname,
            'face_url' => $user->face_url,
        ];
    }

    private function sendVoipCallEvent(array $userIDs, array $roomState, string $roomName, string $callType, string $action): void
    {
        $userIDs = array_values(array_filter(array_map('strval', $userIDs)));
        if ($userIDs === [] || $roomName === '') return;
        $nowMS = (int)round(microtime(true) * 1000);
        try {
            $this->voipPush->sendCallEvent($userIDs, [
                'type' => 'call_event',
                'action' => $action,
                'callID' => $roomName,
                'roomName' => $roomName,
                'callUUID' => (string)($roomState['callUUID'] ?? ''),
                'callType' => $callType,
                'callerID' => (string)($roomState['callerID'] ?? ''),
                'callerNickname' => (string)($roomState['callerNickname'] ?? ''),
                'sentAt' => $nowMS,
                'expiresAt' => $nowMS + 15000,
            ]);
        } catch (\Throwable $e) {
            Log::warning('VoIP terminal call event failed: ' . $e->getMessage(), [
                'action' => $action,
                'room' => $roomName,
            ]);
        }
    }

    /**
     * 发送 OpenIM 通话通知（ContentType=1403）
     */
    private function sendCallNotification(string $sendID, string $sendNickname, string $sendFaceURL, string $recvID, string $groupID, string $roomName, string $callType, string $action, array $extensions = [])
    {
        Log::info("sendCallNotification START: sendID=$sendID, recvID=$recvID, groupID=$groupID, room=$roomName, action=$action");
        try {
            $token = $this->getAdminToken();
            if (!$token) {
                Log::error("sendCallNotification: getAdminToken failed, action={$action}, room={$roomName}");
                return;
            }

            $msg = new Message();

            // OpenIM 信令要求: room 必须是对象, callType/customType/action 必须是整数
            $callTypeInt = $callType === 'c100' ? 100 : 101;
            $actionMap = ['invite' => 1, 'accept' => 2, 'reject' => 3, 'cancel' => 4, 'hangup' => 5, 'update' => 6, 'busy' => 7, 'no_reply' => 8, 'media_switch' => 9];
            $actionInt = $actionMap[$action] ?? 1;
            $roomState = $this->getCallRoomState($roomName);
            if (empty($extensions['callUUID']) && !empty($roomState['callUUID'])) {
                $extensions['callUUID'] = (string)$roomState['callUUID'];
            }
            $signalData = [
                'customType' => 1,
                'action' => $actionInt,
                'room' => ['id' => $roomName],
                'callType' => $callTypeInt,
                'inviterInfo' => [
                    'userID' => $sendID,
                    'nickname' => $sendNickname,
                    'faceURL' => $sendFaceURL,
                ],
            ];
            if ($extensions) $signalData = array_merge($signalData, $extensions);

            // Invite uses PushKit. Cancel/hangup/reject also send a VoIP event
            // so a locked CallKit incoming screen can be ended immediately.

            // 群通话通知需包含 groupID，供前端识别是群通话
            if (!empty($groupID)) {
                $signalData['groupID'] = $groupID;
            }

            $result = $this->doSendSignal($msg, $token, $sendID, $recvID, $groupID, $sendNickname, $sendFaceURL, $signalData);

            if ($result && isset($result['errCode']) && $result['errCode'] !== 0) {
                Log::error("sendCallNotification API failed: " . json_encode($result) . ", action={$action}, room={$roomName}");
            }
        } catch (\Exception $e) {
            Log::error('sendCallNotification failed: ' . $e->getMessage());
        }
    }

    /**
     * 通话控制仍使用 1403 在线信令；终态另发一条 110 自定义消息，
     * 让双方聊天历史、离线同步和会话摘要都能保留通话结果。
     */
    private function sendCallHistoryMessage(string $sendID, string $sendNickname, string $sendFaceURL, string $recvID, string $groupID, string $roomName, string $callType, string $result, int $duration = 0, bool $strict = false): void
    {
        if (!in_array($result, ['hangup', 'reject', 'cancel', 'busy', 'no_reply', 'connection_lost'], true)) return;

        $redis = $this->redis();
        $markerKey = 'call:history-message:' . hash('sha256', $roomName);
        $marker = $strict ? 'pending:' . bin2hex(random_bytes(16)) : $result;
        if ($redis && !$redis->set($markerKey, $marker, ['NX', 'EX' => 604800])) {
            $existing = (string)$redis->get($markerKey);
            if ($strict && (strpos($existing, 'pending:') === 0 || strpos($existing, 'unknown:') === 0)) {
                throw new \RuntimeException('Call history delivery requires acknowledgement reconciliation');
            }
            return;
        }
        $attempted = false;
        $rejected = false;

        try {
            $token = $this->getAdminToken();
            if (!$token) throw new \RuntimeException('admin token unavailable');

            $kind = $callType === 'c100' ? '视频通话' : '语音通话';
            $content = [
                'type' => 200,
                'data' => json_encode([
                    'customType' => 200,
                    'roomName' => $roomName,
                    'callType' => $callType === 'c100' ? 'c100' : 'c101',
                    'result' => $result,
                    'duration' => max(0, $duration),
                ], JSON_UNESCAPED_UNICODE),
            ];
            $sessionType = $groupID !== '' ? 3 : 1;
            if ($groupID !== '') {
                $pushRoute = [
                    'conversationID' => 'sg_' . $groupID,
                    'conversationType' => 3,
                    'groupID' => $groupID,
                ];
            } else {
                $participants = [$sendID, $recvID];
                sort($participants, SORT_STRING);
                $pushRoute = [
                    'conversationID' => 'si_' . implode('_', $participants),
                    'conversationType' => 1,
                    'userID' => $sendID,
                ];
            }
            $attempted = true;
            $response = (new Message())->sendMsg(
                $token, $sendID, $recvID, $groupID, $sendNickname, $sendFaceURL,
                1, $content, 110, $sessionType, false, false, 0,
                [
                    'title' => $kind,
                    'desc' => '查看通话记录',
                    'iOSBadgeCount' => true,
                    'iOSPushSound' => 'linkx-message.wav',
                    'ex' => json_encode($pushRoute, JSON_UNESCAPED_UNICODE),
                ]
            );
            $rejected = isset($response['errCode']) && (int)$response['errCode'] !== 0 && !isset($response['errDlt']);
            if (!array_key_exists('errCode', $response) || intval($response['errCode']) !== 0
                || ($strict && (!empty($response['errDlt']) || !is_array($response['data'] ?? null)
                    || empty($response['data']['serverMsgID'])))) {
                throw new \RuntimeException(json_encode($response, JSON_UNESCAPED_UNICODE));
            }
            if ($strict && $redis) {
                $redis->eval("if redis.call('GET', KEYS[1]) == ARGV[1] then return redis.call('SET', KEYS[1], ARGV[2], 'EX', 604800) end; return 0",
                    [$markerKey, $marker, $result], 1);
            }
            Log::info("sendCallHistoryMessage success: room={$roomName}, result={$result}, duration={$duration}");
        } catch (\Throwable $e) {
            if ($strict) {
                if ($redis) {
                    // Missing/transport ACK after submitting is not proof of
                    // rejection. Preserve an unknown marker instead of blindly
                    // sending duplicate history on every worker iteration.
                    $replacement = $attempted && !$rejected ? 'unknown:' . $roomName : '';
                    $redis->eval("if redis.call('GET', KEYS[1]) ~= ARGV[1] then return 0 end; if ARGV[2] == '' then return redis.call('DEL', KEYS[1]) end; return redis.call('SET', KEYS[1], ARGV[2], 'EX', 604800)",
                        [$markerKey, $marker, $replacement], 1);
                }
                Log::warning('Call history delivery pending', ['code' => $attempted && !$rejected ? 'CALL_HISTORY_ACK_UNKNOWN' : 'CALL_HISTORY_RETRY']);
                throw new \RuntimeException('Call history delivery pending');
            }
            if ($redis) $redis->del($markerKey);
            Log::error("sendCallHistoryMessage failed: room={$roomName}, result={$result}, error=" . $e->getMessage());
        }
    }

    /**
     * 实际发送信令（提取出来支持重试）
     */
    private function doSendSignal($msg, string $token, string $sendID, string $recvID, string $groupID, string $sendNickname, string $sendFaceURL, array $signalData)
    {
        if (!empty($groupID)) {
            $result = $msg->sendGroupCallNotification($token, $sendID, $groupID, $sendNickname, $sendFaceURL, $signalData);
            Log::info("sendCallNotification group result: " . json_encode($result));
        } else {
            $result = $msg->sendSignalNotification($token, $sendID, $recvID, '', $sendNickname, $sendFaceURL, $signalData);
            Log::info("sendCallNotification signal result: sendID=$sendID, recvID=$recvID, result=" . json_encode($result));
        }
        return $result;
    }

    /**
     * 获取 OpenIM 管理员 Token（使用 SDK，自带缓存和过期管理）
     */
    private function getAdminToken(): ?string
    {
        return SdkUtils::getAdminToken();
    }
}
