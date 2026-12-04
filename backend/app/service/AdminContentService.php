<?php

namespace app\service;

use think\facade\Db;

class AdminContentService
{
    public static function messages(array $filters, int $page, int $pageSize)
    {
        $query = Db::table('im_message_records')->alias('m');
        if (!empty($filters['keyword'])) {
            $keyword = $filters['keyword'];
            $query->where(function ($q) use ($keyword) {
                $q->where('m.sender_im_user_id', 'like', '%' . $keyword . '%')
                    ->whereOr('m.recv_im_user_id', 'like', '%' . $keyword . '%')
                    ->whereOr('m.group_id', 'like', '%' . $keyword . '%')
                    ->whereOr('m.content', 'like', '%' . $keyword . '%');
            });
        }
        self::dateFilter($query, $filters, 'm.send_time');
        if (!empty($filters['session_type'])) $query->where('m.session_type', (int)$filters['session_type']);
        if (!empty($filters['content_type'])) $query->where('m.content_type', (int)$filters['content_type']);
        if ($filters['status'] !== '' && $filters['status'] !== null) $query->where('m.status', (int)$filters['status']);

        return $query->field('m.*')->order('m.id', 'desc')->paginate($pageSize, false, ['page' => $page]);
    }

    public static function calls(array $filters, int $page, int $pageSize)
    {
        $query = Db::table('call_records');
        if (!empty($filters['keyword'])) {
            $keyword = $filters['keyword'];
            $query->where(function ($q) use ($keyword) {
                $q->where('room_name', 'like', '%' . $keyword . '%')
                    ->whereOr('caller_id', 'like', '%' . $keyword . '%')
                    ->whereOr('receiver_id', 'like', '%' . $keyword . '%')
                    ->whereOr('caller_nickname', 'like', '%' . $keyword . '%')
                    ->whereOr('receiver_nickname', 'like', '%' . $keyword . '%');
            });
        }
        self::dateFilter($query, $filters, 'created_at');
        if (!empty($filters['call_type'])) $query->where('call_type', $filters['call_type']);
        if ($filters['status'] !== '' && $filters['status'] !== null) $query->where('status', (int)$filters['status']);
        if (!empty($filters['end_reason'])) $query->where('end_reason', $filters['end_reason']);
        return $query->order('id', 'desc')->paginate($pageSize, false, ['page' => $page]);
    }

    public static function sensitiveWords(array $filters, int $page, int $pageSize)
    {
        $query = Db::table('sensitive_words');
        if (!empty($filters['keyword'])) $query->where('word', 'like', '%' . $filters['keyword'] . '%');
        if ($filters['status'] !== '' && $filters['status'] !== null) $query->where('status', (int)$filters['status']);
        return $query->order('id', 'desc')->paginate($pageSize, false, ['page' => $page]);
    }

    public static function saveSensitiveWord(array $data, ?int $id, int $adminId): int
    {
        $word = trim((string)($data['word'] ?? ''));
        if ($word === '') throw new \InvalidArgumentException('敏感词不能为空');
        $payload = [
            'word' => $word,
            'match_type' => in_array((int)($data['match_type'] ?? 1), [1, 2], true) ? (int)$data['match_type'] : 1,
            'action' => in_array((int)($data['action'] ?? 1), [1, 2], true) ? (int)$data['action'] : 1,
            'status' => isset($data['status']) ? (int)(bool)$data['status'] : 1,
            'remark' => trim((string)($data['remark'] ?? '')),
            'updated_at' => date('Y-m-d H:i:s'),
        ];
        if ($id) {
            Db::table('sensitive_words')->where('id', $id)->update($payload);
            return $id;
        }
        $payload['created_by'] = $adminId;
        $payload['created_at'] = date('Y-m-d H:i:s');
        return Db::table('sensitive_words')->insertGetId($payload);
    }

    public static function reports(array $filters, int $page, int $pageSize)
    {
        $query = Db::table('user_reports')->alias('r')
            ->join('users u', 'r.reporter_user_id = u.id', 'left')
            ->field('r.*, u.username as reporter_username, u.nickname as reporter_nickname');
        if (!empty($filters['keyword'])) {
            $keyword = $filters['keyword'];
            $query->where(function ($q) use ($keyword) {
                $q->where('r.target_id', 'like', '%' . $keyword . '%')
                    ->whereOr('r.reason', 'like', '%' . $keyword . '%')
                    ->whereOr('r.reporter_im_user_id', 'like', '%' . $keyword . '%');
            });
        }
        if (!empty($filters['target_type'])) $query->where('r.target_type', $filters['target_type']);
        if ($filters['status'] !== '' && $filters['status'] !== null) $query->where('r.status', (int)$filters['status']);
        self::dateFilter($query, $filters, 'r.created_at');
        return $query->order('r.id', 'desc')->paginate($pageSize, false, ['page' => $page]);
    }

    public static function feedback(array $filters, int $page, int $pageSize)
    {
        $query = Db::table('user_feedback')->alias('f')
            ->join('users u', 'f.user_id = u.id', 'left')
            ->field('f.*, u.user_id as im_user_id, u.username, u.nickname');
        if (!empty($filters['keyword'])) {
            $query->where('f.content', 'like', '%' . $filters['keyword'] . '%');
        }
        if ($filters['status'] !== '' && $filters['status'] !== null) $query->where('f.status', (int)$filters['status']);
        self::dateFilter($query, $filters, 'f.created_at');
        return $query->order('f.id', 'desc')->paginate($pageSize, false, ['page' => $page]);
    }

    public static function handleReport(int $id, int $status, string $reply, int $adminId): void
    {
        Db::table('user_reports')->where('id', $id)->update([
            'status' => $status,
            'admin_reply' => $reply,
            'handled_by' => $adminId,
            'handled_at' => date('Y-m-d H:i:s'),
            'updated_at' => date('Y-m-d H:i:s'),
        ]);
    }

    public static function handleFeedback(int $id, int $status, string $reply): void
    {
        Db::table('user_feedback')->where('id', $id)->update([
            'status' => $status,
            'admin_reply' => $reply,
            'updated_at' => date('Y-m-d H:i:s'),
        ]);
    }

    private static function dateFilter($query, array $filters, string $field): void
    {
        if (!empty($filters['start_date'])) $query->where($field, '>=', $filters['start_date'] . ' 00:00:00');
        if (!empty($filters['end_date'])) $query->where($field, '<=', $filters['end_date'] . ' 23:59:59');
    }
}
