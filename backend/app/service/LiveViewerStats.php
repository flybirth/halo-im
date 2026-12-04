<?php

namespace app\service;

use think\facade\Db;

/** Per-room audience. Online is the recent window. UV is people. PV is entries. */
class LiveViewerStats
{
    public const WINDOW_SECONDS = 70;

    /** A heartbeat inside the online window is the same visit. */
    public static function isNewVisit(?string $lastSeen, int $now, int $window = self::WINDOW_SECONDS): bool
    {
        if ($lastSeen === null || trim($lastSeen) === '') return true;
        $then = strtotime($lastSeen);
        return $then === false || $now - $then > $window;
    }

    public static function record(string $streamId, string $userId, ?int $now = null): void
    {
        $streamId = trim($streamId);
        $userId = trim($userId);
        if ($streamId === '' || $userId === '') return;
        $now = $now ?? time();
        $stamp = date('Y-m-d H:i:s', $now);
        $cutoff = date('Y-m-d H:i:s', $now - self::WINDOW_SECONDS);
        try {
            Db::execute(
                "INSERT INTO live_viewers (stream_id, user_id, last_seen_at, first_seen_at, visits)
                 VALUES (?, ?, ?, ?, 1)
                 ON DUPLICATE KEY UPDATE
                   visits = visits + IF(last_seen_at < ?, 1, 0),
                   first_seen_at = IFNULL(first_seen_at, VALUES(first_seen_at)),
                   last_seen_at = VALUES(last_seen_at)",
                [$streamId, $userId, $stamp, $stamp, $cutoff]
            );
        } catch (\Throwable $e) {
            self::recordPresenceOnly($streamId, $userId, $stamp);
        }
    }

    /** Drop out of the online window without forgetting that this person came. */
    public static function markLeft(string $streamId, string $userId, ?int $now = null): void
    {
        $streamId = trim($streamId);
        $userId = trim($userId);
        if ($streamId === '' || $userId === '') return;
        $gone = date('Y-m-d H:i:s', ($now ?? time()) - self::WINDOW_SECONDS - 1);
        try {
            Db::table('live_viewers')->where(['stream_id' => $streamId, 'user_id' => $userId])->update(['last_seen_at' => $gone]);
        } catch (\Throwable $e) {
        }
    }

    /** @return array<string, array{online:int, uv:int, pv:int}> */
    public static function summarize(array $streamIds, ?int $now = null): array
    {
        $ids = [];
        foreach ($streamIds as $id) {
            $id = trim((string)$id);
            if ($id !== '') $ids[$id] = true;
        }
        $ids = array_keys($ids);
        $stats = [];
        foreach ($ids as $id) $stats[$id] = ['online' => 0, 'uv' => 0, 'pv' => 0];
        if (!$ids) return $stats;
        $cutoff = date('Y-m-d H:i:s', ($now ?? time()) - self::WINDOW_SECONDS);
        $marks = implode(',', array_fill(0, count($ids), '?'));
        $params = array_merge([$cutoff], $ids);
        $sql = "SELECT stream_id, COUNT(*) AS uv, COALESCE(SUM(visits), 0) AS pv,
                       SUM(CASE WHEN last_seen_at >= ? THEN 1 ELSE 0 END) AS online
                FROM live_viewers WHERE stream_id IN ($marks) GROUP BY stream_id";
        try {
            $rows = Db::query($sql, $params);
        } catch (\Throwable $e) {
            try {
                $rows = Db::query(
                    "SELECT stream_id, COUNT(*) AS uv, COUNT(*) AS pv,
                            SUM(CASE WHEN last_seen_at >= ? THEN 1 ELSE 0 END) AS online
                     FROM live_viewers WHERE stream_id IN ($marks) GROUP BY stream_id",
                    $params
                );
            } catch (\Throwable $ignored) {
                return $stats;
            }
        }
        foreach ($rows as $row) {
            $id = (string)($row['stream_id'] ?? '');
            if (!isset($stats[$id])) continue;
            $stats[$id] = [
                'online' => max(0, (int)($row['online'] ?? 0)),
                'uv' => max(0, (int)($row['uv'] ?? 0)),
                'pv' => max(0, (int)($row['pv'] ?? 0)),
            ];
        }
        return $stats;
    }

    private static function recordPresenceOnly(string $streamId, string $userId, string $stamp): void
    {
        try {
            $existing = Db::table('live_viewers')->where(['stream_id' => $streamId, 'user_id' => $userId])->find();
            if ($existing) {
                Db::table('live_viewers')->where('id', $existing['id'])->update(['last_seen_at' => $stamp]);
                return;
            }
            Db::table('live_viewers')->insert(['stream_id' => $streamId, 'user_id' => $userId, 'last_seen_at' => $stamp]);
        } catch (\Throwable $e) {
            try {
                Db::table('live_viewers')->where(['stream_id' => $streamId, 'user_id' => $userId])->update(['last_seen_at' => $stamp]);
            } catch (\Throwable $ignored) {
            }
        }
    }
}
