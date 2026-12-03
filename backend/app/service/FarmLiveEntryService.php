<?php

namespace app\service;

use think\facade\Db;

/** The farm entrance stays up from the preview until that live ends. Reaching the reserved time means it is on air. */
class FarmLiveEntryService
{
    public static function token(): string
    {
        $path = dirname(__DIR__, 2) . '/runtime/farm-live-token';
        if (!is_file($path)) return '';
        $token = trim((string)file_get_contents($path));
        return preg_match('/^[a-f0-9]{64}$/', $token) ? $token : '';
    }

    public static function window(int $now): array
    {
        return self::decide(self::liveRow() ?: self::pushedStream(), self::scheduledRow(), $now);
    }

    public static function decide(?array $live, ?array $scheduled, int $now): array
    {
        $row = $live ?: $scheduled;
        if (!$row) return ['active' => false];
        $start = strtotime((string)($row['starts_at'] ?? '')) ?: $now;
        $created = strtotime((string)($row['created_at'] ?? '')) ?: $now;
        $title = self::clip(trim((string)($row['title'] ?? '')));
        if ($title === '') $title = 'RST直播';
        // A picture that is already on air must not keep counting down to a later reservation.
        $liveStart = $live ? min($start, $now) : $start;
        return [
            'active' => true,
            'title' => $title,
            'subtitle' => date('n月j日 H:i', $start) . ' 开播',
            'displayStart' => date('Y-m-d H:i:s', min($created, $now)),
            'liveStart' => date('Y-m-d H:i:s', $liveStart),
        ];
    }

    private static function clip(string $title): string
    {
        if (function_exists('mb_substr')) return mb_substr($title, 0, 64);
        if (preg_match_all('/./u', $title, $chars)) return implode('', array_slice($chars[0], 0, 64));
        return substr($title, 0, 64);
    }

    private static function liveRow(): ?array
    {
        $row = Db::table('live_reservations')->alias('r')
            ->join('live_streams s', 's.stream_id = r.stream_id')
            ->where('r.status', 'live')->where('r.push_farm', 1)->where('s.status', 'live')
            ->field('r.title,r.starts_at,r.created_at')
            ->order('r.starts_at')->order('r.id')->find();
        return $row ?: null;
    }

    /** A checked preview stays on the farm after the clock. Cancel or the end of the live removes it. */
    private static function scheduledRow(): ?array
    {
        $row = Db::table('live_reservations')->where('status', 'scheduled')->where('push_farm', 1)
            ->field('title,starts_at,created_at')->order('starts_at')->order('id')->find();
        return $row ?: null;
    }

    /** A broadcast started without a preview still opens the farm when the host checked it. */
    private static function pushedStream(): ?array
    {
        $row = Db::table('live_streams')->where('push_farm', 1)->where('status', 'live')
            ->field('title,started_at,created_at')->order('started_at')->order('id')->find();
        if (!$row) return null;
        $start = (string)($row['started_at'] ?: $row['created_at']);
        return ['title' => $row['title'], 'starts_at' => $start, 'created_at' => $row['created_at']];
    }
}
