<?php

namespace app\service;

use think\facade\Db;
use think\Request;

class ProjectScope
{
    public static function fromAdmin(Request $request): ?int
    {
        if (!property_exists($request, 'admin_project_id')) {
            return null;
        }
        return $request->admin_project_id;
    }

    public static function restrict($query, ?int $projectId, string $column = 'project_id')
    {
        if ($projectId === null) {
            return $query;
        }
        if ($projectId < 1) {
            return $query->whereRaw('1=0');
        }
        return $query->where($column, $projectId);
    }

    public static function assertUserVisible(array $user, ?int $projectId): void
    {
        if ($projectId === null) {
            return;
        }
        if ($projectId < 1 || (int)($user['project_id'] ?? 0) !== $projectId) {
            throw new \Exception('用户不存在');
        }
    }

    public static function assertGroupVisible(array $group, ?int $projectId): void
    {
        if ($projectId === null) {
            return;
        }
        if ($projectId < 1 || (int)($group['project_id'] ?? 0) !== $projectId) {
            throw new \Exception('群组不存在');
        }
    }

    public static function sameProject($left, $right): bool
    {
        $a = (int)(is_array($left) ? ($left['project_id'] ?? 0) : $left);
        $b = (int)(is_array($right) ? ($right['project_id'] ?? 0) : $right);
        return $a > 0 && $a === $b;
    }

    public static function userByIm(string $imUserId): ?array
    {
        if ($imUserId === '') {
            return null;
        }
        $row = Db::table('users')->where('user_id', $imUserId)->find();
        return $row ?: null;
    }

    public static function deny(string $message, int $code = 9004): array
    {
        return [
            'actionCode' => 0,
            'errCode' => $code,
            'errMsg' => $message,
            'nextCode' => 1,
        ];
    }
}
