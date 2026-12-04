<?php

namespace app\service;

use think\facade\Db;

class ProjectService
{
    public static function normalizeInviteCode(string $code): string
    {
        $code = trim($code);
        if (!preg_match('/^\d{6}$/', $code)) {
            throw new \InvalidArgumentException('请输入6位数字邀请码');
        }
        return $code;
    }

    public static function resolveActive(string $code): array
    {
        $code = self::normalizeInviteCode($code);
        $project = Db::table('projects')->where('invite_code', $code)->find();
        if (!$project || (int)$project['status'] !== 1) {
            throw new \InvalidArgumentException('邀请码无效');
        }
        return $project;
    }

    public static function generateInviteCode(): string
    {
        for ($i = 0; $i < 30; $i++) {
            $code = str_pad((string)random_int(0, 999999), 6, '0', STR_PAD_LEFT);
            if (!Db::table('projects')->where('invite_code', $code)->find()) {
                return $code;
            }
        }
        throw new \RuntimeException('无法生成邀请码');
    }

    public static function list(?int $projectId): array
    {
        $query = Db::table('projects')->order('id', 'asc');
        ProjectScope::restrict($query, $projectId, 'id');
        $rows = $query->select()->toArray();
        foreach ($rows as &$row) {
            $row['user_count'] = (int)Db::table('users')->where('project_id', $row['id'])->count();
            $row['admin_count'] = (int)Db::table('admins')->where('project_id', $row['id'])->count();
        }
        return $rows;
    }

    public static function create(array $data): array
    {
        $name = trim((string)($data['name'] ?? ''));
        if ($name === '' || mb_strlen($name) > 80) {
            throw new \InvalidArgumentException('请填写项目名称');
        }
        $code = trim((string)($data['invite_code'] ?? ''));
        $code = $code === '' ? self::generateInviteCode() : self::normalizeInviteCode($code);
        if (Db::table('projects')->where('invite_code', $code)->find()) {
            throw new \InvalidArgumentException('邀请码已被使用');
        }
        $id = Db::table('projects')->insertGetId([
            'name' => $name,
            'invite_code' => $code,
            'status' => 1,
            'allow_video_call' => self::flag($data, 'allow_video_call'),
            'allow_meeting' => self::flag($data, 'allow_meeting'),
            'allow_live' => self::flag($data, 'allow_live'),
            'created_at' => date('Y-m-d H:i:s'),
            'updated_at' => date('Y-m-d H:i:s'),
        ]);
        return Db::table('projects')->where('id', $id)->find();
    }

    public static function update(int $id, array $data): array
    {
        $project = Db::table('projects')->where('id', $id)->find();
        if (!$project) {
            throw new \InvalidArgumentException('项目不存在');
        }
        $updates = ['updated_at' => date('Y-m-d H:i:s')];
        if (array_key_exists('name', $data)) {
            $name = trim((string)$data['name']);
            if ($name === '' || mb_strlen($name) > 80) {
                throw new \InvalidArgumentException('请填写项目名称');
            }
            $updates['name'] = $name;
        }
        if (array_key_exists('invite_code', $data) && trim((string)$data['invite_code']) !== '') {
            $code = self::normalizeInviteCode((string)$data['invite_code']);
            $exists = Db::table('projects')->where('invite_code', $code)->where('id', '<>', $id)->find();
            if ($exists) {
                throw new \InvalidArgumentException('邀请码已被使用');
            }
            $updates['invite_code'] = $code;
        }
        if (array_key_exists('status', $data) && $data['status'] !== '' && $data['status'] !== null) {
            $updates['status'] = (int)$data['status'] === 1 ? 1 : 0;
        }
        foreach (['allow_video_call', 'allow_meeting', 'allow_live'] as $flag) {
            if (array_key_exists($flag, $data) && $data[$flag] !== '' && $data[$flag] !== null) {
                $updates[$flag] = self::flag($data, $flag);
            }
        }
        Db::table('projects')->where('id', $id)->update($updates);
        return Db::table('projects')->where('id', $id)->find();
    }

    public static function summary(?int $id): ?array
    {
        if (!$id) {
            return null;
        }
        $project = Db::table('projects')->where('id', $id)->find();
        return $project ?: null;
    }

    private static function flag(array $data, string $key): int
    {
        if (!array_key_exists($key, $data) || $data[$key] === '' || $data[$key] === null) {
            return 0;
        }
        return (int)$data[$key] === 1 ? 1 : 0;
    }
}
