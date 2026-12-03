<?php

namespace app\controller;

use app\service\ChatSettingService;
use app\service\I18nService;
use app\service\OpenImService;
use think\Request;
use think\facade\Log;
use think\facade\Db;

class ChatSettingController
{
    public function setMute(Request $request)
    {
        try {
            $userId = $request->uid;
            $chatId = $request->post('chat_id');
            $chatType = $request->post('chat_type', 1); // 1:单聊 2:群聊
            $isMuted = $request->post('is_muted');
            $isMutedValue = filter_var($isMuted, FILTER_VALIDATE_BOOLEAN, FILTER_NULL_ON_FAILURE);

            if (!$chatId || $isMutedValue === null || !in_array((int)$chatType, [1, 2], true)) {
                return I18nService::fail($request, 1001, 'common.missing_params');
            }

            ChatSettingService::setMute($userId, $chatId, (int)$chatType, $isMutedValue);
            return I18nService::ok($request, null, 'chat.mute_updated');
        } catch (\Exception $e) {
            Log::error('Set mute error: ' . $e->getMessage());
            return I18nService::fail($request, 500, $e->getMessage());
        }
    }

    public function setPinned(Request $request)
    {
        try {
            $userId = $request->uid;
            $chatId = $request->post('chat_id');
            $chatType = $request->post('chat_type', 1);
            $isPinned = $request->post('is_pinned');
            $isPinnedValue = filter_var($isPinned, FILTER_VALIDATE_BOOLEAN, FILTER_NULL_ON_FAILURE);

            if (!$chatId || $isPinnedValue === null || !in_array((int)$chatType, [1, 2], true)) {
                return I18nService::fail($request, 1001, 'common.missing_params');
            }

            ChatSettingService::setPinned($userId, $chatId, (int)$chatType, $isPinnedValue);
            return I18nService::ok($request, null, 'chat.pin_updated');
        } catch (\Exception $e) {
            Log::error('Set pinned error: ' . $e->getMessage());
            return I18nService::fail($request, 500, $e->getMessage());
        }
    }

    public function setBackground(Request $request)
    {
        try {
            $userId = $request->uid;
            $chatId = $request->post('chat_id');
            $chatType = $request->post('chat_type', 1);
            $backgroundUrl = $request->post('background_url');

            if (!$chatId || !$backgroundUrl) {
                return I18nService::fail($request, 1001, 'common.missing_params');
            }

            ChatSettingService::setBackground($userId, $chatId, $chatType, $backgroundUrl);
            return I18nService::ok($request, null, 'chat.background_updated');
        } catch (\Exception $e) {
            Log::error('Set background error: ' . $e->getMessage());
            return I18nService::fail($request, 500, $e->getMessage());
        }
    }

    public function clearHistory(Request $request)
    {
        try {
            $userId = $request->uid;
            $chatId = $request->post('chat_id');
            $chatType = $request->post('chat_type', 1);

            if (!$chatId) {
                return I18nService::fail($request, 1001, 'common.missing_params');
            }

            ChatSettingService::clearHistory($userId, $chatId, $chatType);
            return I18nService::ok($request, null, 'chat.history_cleared');
        } catch (\Exception $e) {
            Log::error('Clear history error: ' . $e->getMessage());
            return I18nService::fail($request, 500, $e->getMessage());
        }
    }

    public function deleteConversation(Request $request)
    {
        try {
            $userData = Db::table('users')->where('id', $request->uid)->find();
            $conversationID = $request->post('conversation_id');

            $conversationIDs = [$conversationID];

            if (!is_array($conversationIDs) || empty($conversationIDs)) {
                return I18nService::fail($request, 1001, 'chat.missing_conversation_id');
            }

            OpenImService::deleteConversations($userData['user_id'], $conversationIDs);
            return I18nService::ok($request, null, 'chat.conversation_deleted');
        } catch (\Exception $e) {
            Log::error('Delete conversation error: ' . $e->getMessage());
            return I18nService::fail($request, 500, $e->getMessage());
        }
    }
}
