<?php

namespace app\service;

use think\facade\Db;

class ChatSettingService
{
    /**
     * 获取或创建聊天设置记录
     */
    private static function getOrCreate($userId, $chatId, $chatType, $defaults = [])
    {
        $setting = Db::table('chat_settings')
            ->where('user_id', $userId)
            ->where('chat_id', $chatId)
            ->find();

        if (!$setting) {
            $data = array_merge([
                'user_id' => $userId,
                'chat_id' => $chatId,
                'chat_type' => $chatType,
            ], $defaults);
            Db::table('chat_settings')->insert($data);
            return Db::table('chat_settings')
                ->where('user_id', $userId)
                ->where('chat_id', $chatId)
                ->find();
        }

        return $setting;
    }

    public static function getMute($userId, $chatId)
    {
        $setting = Db::table('chat_settings')
            ->where('user_id', $userId)
            ->where('chat_id', $chatId)
            ->find();
        return $setting ? $setting['is_muted'] : 0;
    }

    public static function setMute($userId, $chatId, $chatType, $isMuted)
    {
        $exists = Db::table('chat_settings')
            ->where('user_id', $userId)
            ->where('chat_id', $chatId)
            ->find();

        if ($exists) {
            Db::table('chat_settings')
                ->where('user_id', $userId)
                ->where('chat_id', $chatId)
                ->update(['is_muted' => $isMuted ? 1 : 0]);
        } else {
            Db::table('chat_settings')->insert([
                'user_id' => $userId,
                'chat_id' => $chatId,
                'chat_type' => $chatType,
                'is_muted' => $isMuted ? 1 : 0,
            ]);
        }
    }

    public static function setPinned($userId, $chatId, $chatType, $isPinned)
    {
        $exists = Db::table('chat_settings')
            ->where('user_id', $userId)
            ->where('chat_id', $chatId)
            ->find();

        if ($exists) {
            Db::table('chat_settings')
                ->where('user_id', $userId)
                ->where('chat_id', $chatId)
                ->update(['is_pinned' => $isPinned ? 1 : 0]);
        } else {
            Db::table('chat_settings')->insert([
                'user_id' => $userId,
                'chat_id' => $chatId,
                'chat_type' => $chatType,
                'is_pinned' => $isPinned ? 1 : 0,
            ]);
        }
    }

    public static function setBackground($userId, $chatId, $chatType, $backgroundUrl)
    {
        $exists = Db::table('chat_settings')
            ->where('user_id', $userId)
            ->where('chat_id', $chatId)
            ->find();

        if ($exists) {
            Db::table('chat_settings')
                ->where('user_id', $userId)
                ->where('chat_id', $chatId)
                ->update(['background_url' => $backgroundUrl]);
        } else {
            Db::table('chat_settings')->insert([
                'user_id' => $userId,
                'chat_id' => $chatId,
                'chat_type' => $chatType,
                'background_url' => $backgroundUrl,
            ]);
        }
    }

    public static function clearHistory($userId, $chatId, $chatType)
    {
        // OpenIM performs a user-scoped clear. Shared business and moderation
        // message records must remain intact for other members and admins.
        self::getOrCreate($userId, $chatId, $chatType);
        return true;
    }
}
