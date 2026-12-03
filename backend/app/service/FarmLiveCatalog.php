<?php

namespace app\service;

use think\facade\Db;

/** Room list and playback address for the farm live page. The farm user never logs in here. */
class FarmLiveCatalog
{
    public const VIEWER_WINDOW_SECONDS = 70;

    /** ASCII only. The farm reader cuts a chunk by bytes, then by Java characters. */
    public static function farmJson(array $payload): string
    {
        $body = json_encode($payload, JSON_UNESCAPED_SLASHES);
        if (!is_string($body) || preg_match('/[^\x09\x0a\x0d\x20-\x7e]/', $body)) {
            return '{"code":500,"msg":"unavailable"}';
        }
        return $body;
    }

    public static function validStreamId(string $id): bool
    {
        return (bool)preg_match('/^live_[A-Za-z0-9_-]{6,64}$/', $id);
    }

    public static function viewerId(string $farmUserId): string
    {
        return preg_match('/^[0-9]{1,32}$/', $farmUserId) ? 'farm:' . $farmUserId : '';
    }

    /** Fast-live pull address. The farm page plays webrtc://, not HLS. */
    public static function playbackUrl(string $url): string
    {
        $url = trim($url);
        if ($url === '' || preg_match('/[\s@]/', $url)) return '';
        $parts = parse_url($url);
        if (!is_array($parts)) return '';
        $scheme = strtolower((string)($parts['scheme'] ?? ''));
        $host = (string)($parts['host'] ?? '');
        $path = (string)($parts['path'] ?? '');
        if ($scheme !== 'webrtc' || $host === '' || isset($parts['user']) || isset($parts['pass'])) return '';
        if (!preg_match('#\A/[A-Za-z0-9_-]+/live_[A-Za-z0-9_-]{6,64}\z#', $path)) return '';
        $query = [];
        if (isset($parts['query'])) parse_str((string)$parts['query'], $query);
        $extra = array_diff_key($query, ['txSecret' => true, 'txTime' => true]);
        if ($extra) return '';
        if (isset($query['txSecret']) && !preg_match('/\A[a-f0-9]{32}\z/i', (string)$query['txSecret'])) return '';
        if (isset($query['txTime']) && !preg_match('/\A[A-F0-9]{1,16}\z/', (string)$query['txTime'])) return '';
        return $url;
    }

    public static function rooms(array $rows, array $counts): array
    {
        $result = [];
        foreach ($rows as $row) {
            if (!is_array($row)) continue;
            $id = (string)($row['stream_id'] ?? '');
            if (!self::validStreamId($id)) continue;
            $result[] = [
                'streamId' => $id,
                'title' => self::label($row['title'] ?? '', '直播'),
                'creatorName' => self::label($row['creator_name'] ?? '', '主播'),
                'viewerCount' => max(0, (int)($counts[$id] ?? 0)),
                'startedAt' => self::clock($row['started_at'] ?? ''),
            ];
        }
        return $result;
    }

    public static function watch(array $row, int $viewers, string $playbackUrl, int $sdkAppId = 0): array
    {
        $active = (string)($row['status'] ?? '') === 'live';
        $data = [
            'streamId' => (string)($row['stream_id'] ?? ''),
            'title' => self::label($row['title'] ?? '', '直播'),
            'creatorName' => self::label($row['creator_name'] ?? '', '主播'),
            'status' => $active ? 'live' : 'ended',
            'viewerCount' => max(0, $viewers),
        ];
        $url = $active ? self::playbackUrl($playbackUrl) : '';
        if ($url !== '') {
            $data['playbackUrl'] = $url;
            if ($sdkAppId > 0) $data['sdkAppId'] = $sdkAppId;
        }
        return $data;
    }

    public static function listRooms(): array
    {
        $rows = Db::query(
            "SELECT s.stream_id, s.title, s.started_at,
                    COALESCE(NULLIF(u.nickname, ''), NULLIF(u.username, ''), '主播') AS creator_name
             FROM live_streams s
             LEFT JOIN users u ON u.user_id = s.creator_id
             WHERE s.status = 'live' AND s.push_farm = 1
             ORDER BY s.started_at DESC, s.id DESC
             LIMIT 50"
        );
        $counts = [];
        if ($rows) {
            $ids = [];
            foreach ($rows as $row) {
                $id = (string)($row['stream_id'] ?? '');
                if (self::validStreamId($id)) $ids[] = $id;
            }
            if ($ids) {
                $virtual = LiveAudience::virtual();
                foreach ($ids as $id) $counts[$id] = $virtual;
                $marks = implode(',', array_fill(0, count($ids), '?'));
                $cutoff = date('Y-m-d H:i:s', time() - self::VIEWER_WINDOW_SECONDS);
                $counted = Db::query(
                    "SELECT stream_id, COUNT(*) AS viewers FROM live_viewers
                     WHERE stream_id IN ($marks) AND last_seen_at >= ? GROUP BY stream_id",
                    array_merge($ids, [$cutoff])
                );
                foreach ($counted as $item) {
                    $id = (string)$item['stream_id'];
                    $counts[$id] = LiveAudience::shown((int)$item['viewers'], $virtual);
                }
            }
        }
        return self::rooms($rows ?: [], $counts);
    }

    public static function load(string $streamId): ?array
    {
        $rows = Db::query(
            "SELECT s.stream_id, s.title, s.status,
                    COALESCE(NULLIF(u.nickname, ''), NULLIF(u.username, ''), '主播') AS creator_name
             FROM live_streams s
             LEFT JOIN users u ON u.user_id = s.creator_id
             WHERE s.stream_id = ? AND s.push_farm = 1 LIMIT 1",
            [$streamId]
        );
        return $rows[0] ?? null;
    }

    public static function touch(string $streamId, string $viewerId): void
    {
        LiveViewerStats::record($streamId, $viewerId);
    }

    public static function leave(string $streamId, string $viewerId): void
    {
        LiveViewerStats::markLeft($streamId, $viewerId);
    }

    public static function viewerCount(string $streamId): int
    {
        $cutoff = date('Y-m-d H:i:s', time() - self::VIEWER_WINDOW_SECONDS);
        $rows = Db::query(
            "SELECT COUNT(*) AS viewers FROM live_viewers WHERE stream_id = ? AND last_seen_at >= ?",
            [$streamId, $cutoff]
        );
        return LiveAudience::shown((int)($rows[0]['viewers'] ?? 0), LiveAudience::virtual());
    }

    private static function label($value, string $fallback): string
    {
        $text = trim((string)$value);
        return $text === '' ? $fallback : $text;
    }

    private static function clock($value): string
    {
        if ($value instanceof \DateTimeInterface) return $value->format('H:i');
        $text = trim((string)$value);
        return preg_match('/(\d{2}:\d{2})/', $text, $match) ? $match[1] : '';
    }
}
