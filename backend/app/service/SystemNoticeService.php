<?php

namespace app\service;

use think\facade\Db;

/** One pinned inbox notice for every logged-in user. Rows stay; the text follows the live. */
class SystemNoticeService
{
    public static function previewOpened(array $reservation): void
    {
        try {
            self::saveReservation($reservation, 'scheduled');
        } catch (\Throwable $e) {
        }
    }

    public static function previewClosed(array $reservation, string $phase): void
    {
        try {
            self::saveReservation($reservation, $phase === 'cancelled' ? 'cancelled' : 'expired');
        } catch (\Throwable $e) {
        }
    }

    public static function liveStarted(array $stream): void
    {
        try {
            $streamId = trim((string)($stream['stream_id'] ?? ''));
            if ($streamId === '') return;
            $reservationId = self::reservationIdForStream($streamId);
            $notice = self::findNotice($reservationId, $streamId);
            $body = self::sentence($stream, 'live');
            $title = self::titleOf($stream);
            $now = date('Y-m-d H:i:s');
            if ($notice) {
                Db::table('system_notices')->where('id', $notice['id'])->update([
                    'title' => $title,
                    'body' => $body,
                    'stream_id' => $streamId,
                    'reservation_id' => $reservationId ?: ($notice['reservation_id'] ?? null),
                    'phase' => 'live',
                    'status' => 'active',
                    'updated_at' => $now,
                ]);
            } else {
                Db::table('system_notices')->insert([
                    'kind' => 'live',
                    'title' => $title,
                    'body' => $body,
                    'stream_id' => $streamId,
                    'reservation_id' => $reservationId ?: null,
                    'phase' => 'live',
                    'status' => 'active',
                    'created_at' => $now,
                    'updated_at' => $now,
                ]);
            }
            self::broadcast($streamId, 'live', $body);
        } catch (\Throwable $e) {
        }
    }

    public static function liveEnded(string $streamId): void
    {
        try {
            $streamId = trim($streamId);
            if ($streamId === '') return;
            $notice = Db::table('system_notices')->where('stream_id', $streamId)->order('id', 'desc')->find();
            if (!$notice || (string)($notice['phase'] ?? '') === 'ended') return;
            $stream = Db::table('live_streams')->where('stream_id', $streamId)->find() ?: ['stream_id' => $streamId, 'title' => $notice['title'] ?? '', 'creator_id' => ''];
            $body = self::sentence($stream, 'ended');
            Db::table('system_notices')->where('id', $notice['id'])->update([
                'body' => $body,
                'phase' => 'ended',
                'status' => 'active',
                'updated_at' => date('Y-m-d H:i:s'),
            ]);
            self::broadcast($streamId, 'ended', $body);
        } catch (\Throwable $e) {
        }
    }

    /** Bring notice text in line with the live and the preview. Notices stay in the list. */
    public static function reconcile(): int
    {
        try {
            $rows = Db::table('system_notices')->whereIn('phase', ['live', 'scheduled'])->order('id', 'desc')->limit(100)->select()->toArray();
        } catch (\Throwable $e) {
            return 0;
        }
        $changed = 0;
        foreach ($rows as $row) {
            try {
                if (self::syncRow($row)) ++$changed;
            } catch (\Throwable $e) {
            }
        }
        if ($changed) self::broadcast('', 'sync', '');
        return $changed;
    }

    public static function current(): array
    {
        $empty = ['title' => '系统通知', 'body' => '暂无新通知', 'phase' => '', 'notice_id' => 0, 'stream_id' => '', 'active_count' => 0, 'items' => []];
        try {
            self::reconcile();
            $rows = Db::table('system_notices')->where('status', 'active')->order('id', 'desc')->limit(20)->select()->toArray();
            $items = [];
            foreach ($rows as $row) {
                $items[] = [
                    'id' => (int)$row['id'],
                    'kind' => (string)$row['kind'],
                    'phase' => (string)($row['phase'] ?? ''),
                    'title' => (string)$row['title'],
                    'body' => (string)$row['body'],
                    'stream_id' => (string)($row['stream_id'] ?? ''),
                ];
            }
            $first = self::primary($items);
            $ongoing = 0;
            foreach ($items as $item) {
                if ($item['phase'] === 'live' || $item['phase'] === 'scheduled') ++$ongoing;
            }
            return [
                'title' => '系统通知',
                'body' => $first ? (string)$first['body'] : '暂无新通知',
                'phase' => $first['phase'] ?? '',
                'notice_id' => $first['id'] ?? 0,
                'stream_id' => $first['stream_id'] ?? '',
                'active_count' => $ongoing,
                'items' => $items,
            ];
        } catch (\Throwable $e) {
            return $empty;
        }
    }

    private static function saveReservation(array $reservation, string $phase): void
    {
        $id = (int)($reservation['id'] ?? 0);
        if ($id <= 0) return;
        $body = self::sentence($reservation, $phase);
        $title = self::titleOf($reservation);
        $now = date('Y-m-d H:i:s');
        $existing = Db::table('system_notices')->where('reservation_id', $id)->order('id', 'desc')->find();
        $streamId = trim((string)($reservation['stream_id'] ?? ''));
        if ($existing) {
            Db::table('system_notices')->where('id', $existing['id'])->update([
                'title' => $title,
                'body' => $body,
                'stream_id' => $streamId !== '' ? $streamId : ($existing['stream_id'] ?? null),
                'phase' => $phase,
                'status' => 'active',
                'updated_at' => $now,
            ]);
        } else {
            Db::table('system_notices')->insert([
                'kind' => 'live',
                'title' => $title,
                'body' => $body,
                'stream_id' => $streamId !== '' ? $streamId : null,
                'reservation_id' => $id,
                'phase' => $phase,
                'status' => 'active',
                'created_at' => $now,
                'updated_at' => $now,
            ]);
        }
        self::broadcast($streamId, $phase, $body);
    }

    private static function syncRow(array $row): bool
    {
        $phase = (string)($row['phase'] ?? '');
        $streamId = trim((string)($row['stream_id'] ?? ''));
        if ($phase === 'live') {
            $live = $streamId !== '' && Db::table('live_streams')->where('stream_id', $streamId)->where('status', 'live')->find();
            if ($live) return false;
            $stream = $streamId !== '' ? Db::table('live_streams')->where('stream_id', $streamId)->find() : null;
            $source = $stream ?: ['stream_id' => $streamId, 'title' => $row['title'] ?? '', 'creator_id' => ''];
            Db::table('system_notices')->where('id', $row['id'])->where('phase', 'live')->update([
                'body' => self::sentence($source, 'ended'),
                'phase' => 'ended',
                'status' => 'active',
                'updated_at' => date('Y-m-d H:i:s'),
            ]);
            return true;
        }
        $reservationId = (int)($row['reservation_id'] ?? 0);
        $reservation = $reservationId > 0 ? Db::table('live_reservations')->where('id', $reservationId)->find() : null;
        if (!$reservation) {
            Db::table('system_notices')->where('id', $row['id'])->where('phase', 'scheduled')->update([
                'body' => self::sentence(['title' => $row['title'] ?? '', 'creator_id' => '', 'starts_at' => ''], 'expired'),
                'phase' => 'expired',
                'status' => 'active',
                'updated_at' => date('Y-m-d H:i:s'),
            ]);
            return true;
        }
        $status = (string)$reservation['status'];
        if ($status === 'scheduled') return false;
        if ($status === 'live') {
            $liveId = trim((string)($reservation['stream_id'] ?? ''));
            $stream = $liveId !== '' ? Db::table('live_streams')->where('stream_id', $liveId)->find() : null;
            $streamStatus = (string)($stream['status'] ?? '');
            if ($streamStatus === 'starting') return false;
            $source = $stream ?: $reservation;
            $nextPhase = $streamStatus === 'live' ? 'live' : 'ended';
            Db::table('system_notices')->where('id', $row['id'])->where('phase', 'scheduled')->update([
                'title' => self::titleOf($source),
                'body' => self::sentence($source, $nextPhase),
                'stream_id' => $liveId !== '' ? $liveId : ($row['stream_id'] ?? null),
                'phase' => $nextPhase,
                'status' => 'active',
                'updated_at' => date('Y-m-d H:i:s'),
            ]);
            return true;
        }
        $next = $status === 'cancelled' ? 'cancelled' : 'expired';
        Db::table('system_notices')->where('id', $row['id'])->where('phase', 'scheduled')->update([
            'body' => self::sentence($reservation, $next),
            'phase' => $next,
            'status' => 'active',
            'updated_at' => date('Y-m-d H:i:s'),
        ]);
        return true;
    }

    private static function primary(array $items): ?array
    {
        $best = null;
        $bestRank = 9;
        foreach ($items as $item) {
            $rank = $item['phase'] === 'live' ? 0 : ($item['phase'] === 'scheduled' ? 1 : 2);
            if ($best === null || $rank < $bestRank || ($rank === $bestRank && (int)$item['id'] > (int)$best['id'])) {
                $best = $item;
                $bestRank = $rank;
            }
        }
        return $best;
    }

    private static function findNotice(int $reservationId, string $streamId): ?array
    {
        if ($reservationId > 0) {
            $row = Db::table('system_notices')->where('reservation_id', $reservationId)->order('id', 'desc')->find();
            if ($row) return $row;
        }
        if ($streamId === '') return null;
        $row = Db::table('system_notices')->where('stream_id', $streamId)->order('id', 'desc')->find();
        return $row ?: null;
    }

    private static function reservationIdForStream(string $streamId): int
    {
        try {
            $row = Db::table('live_reservations')->where('stream_id', $streamId)->order('id', 'desc')->find();
        } catch (\Throwable $e) {
            return 0;
        }
        return (int)($row['id'] ?? 0);
    }

    private static function broadcast(string $streamId, string $phase, string $body): void
    {
        try {
            RealtimeEventService::publish('live.notice', 'system', [
                'stream_id' => $streamId,
                'phase' => $phase,
                'active' => $phase === 'live' || $phase === 'scheduled',
                'body' => $body,
            ]);
        } catch (\Throwable $e) {
        }
    }

    private static function sentence(array $source, string $phase): string
    {
        $title = self::titleOf($source);
        $name = self::name((string)($source['creator_id'] ?? ''));
        if ($phase === 'live') {
            $text = $name !== '' ? $name . ' 正在直播：' . $title : $title . ' 正在直播';
        } elseif ($phase === 'ended') {
            $text = $name !== '' ? $name . ' 的直播已结束：' . $title : $title . ' 已结束';
        } elseif ($phase === 'cancelled') {
            $text = $name !== '' ? $name . ' 取消了预告：' . $title : '预告已取消：' . $title;
        } elseif ($phase === 'expired') {
            $text = $name !== '' ? $name . ' 的预告已过期：' . $title : '预告已过期：' . $title;
        } else {
            $when = self::when((string)($source['starts_at'] ?? ''));
            $text = $name !== '' ? $name . ' 即将在 ' . $when . ' 开播：' . $title : $when . ' 开播：' . $title;
        }
        return self::clip($text, 200);
    }

    private static function titleOf(array $source): string
    {
        $title = self::clip((string)($source['title'] ?? ''), 120);
        return $title !== '' ? $title : 'LINKX 直播';
    }

    private static function when(string $startsAt): string
    {
        $stamp = strtotime($startsAt);
        if (!$stamp) return '待定时间';
        return date('n月j日 H:i', $stamp);
    }

    private static function name(string $userId): string
    {
        if ($userId === '') return '';
        try {
            $user = Db::table('users')->where('user_id', $userId)->field('nickname,username')->find();
        } catch (\Throwable $e) {
            return '';
        }
        $nick = trim((string)($user['nickname'] ?? ''));
        if ($nick !== '') return self::clip($nick, 40);
        return self::clip((string)($user['username'] ?? ''), 40);
    }

    private static function clip(string $value, int $limit): string
    {
        $value = trim($value);
        return function_exists('mb_substr') ? mb_substr($value, 0, $limit) : substr($value, 0, $limit);
    }
}
