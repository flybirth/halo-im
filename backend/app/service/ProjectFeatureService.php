<?php

namespace app\service;

use think\facade\Db;

class ProjectFeatureService
{
    public const VIDEO_CALL = 'video_call';
    public const MEETING = 'meeting';
    public const LIVE = 'live';

    public static function flagsFromRow(?array $row): array
    {
        return [
            self::VIDEO_CALL => (int)($row['allow_video_call'] ?? 0) === 1,
            self::MEETING => (int)($row['allow_meeting'] ?? 0) === 1,
            self::LIVE => (int)($row['allow_live'] ?? 0) === 1,
        ];
    }

    public static function flagsForProjectId(int $projectId): array
    {
        if ($projectId < 1) {
            return self::flagsFromRow(null);
        }
        try {
            $row = Db::table('projects')->where('id', $projectId)
                ->field('allow_video_call,allow_meeting,allow_live')
                ->find();
        } catch (\Throwable $e) {
            return self::flagsFromRow(null);
        }
        return self::flagsFromRow($row ?: null);
    }

    public static function flagsForIm(string $imUserId): array
    {
        $user = ProjectScope::userByIm($imUserId);
        return self::flagsForProjectId((int)($user['project_id'] ?? 0));
    }

    public static function allowsIm(string $imUserId, string $feature): bool
    {
        return !empty(self::flagsForIm($imUserId)[$feature]);
    }
}
