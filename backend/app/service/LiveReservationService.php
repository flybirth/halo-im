<?php

namespace app\service;

use think\facade\Db;

/** Preview rows only. Opening the broadcast still goes through live start. */
class LiveReservationService
{
    public static function create(string $userId, string $title, string $startsRaw, bool $pushFarm = false): array
    {
        $start = LiveReservationPolicy::parseStart($startsRaw, time());
        $title = LiveReservationPolicy::title($title);
        $now = date('Y-m-d H:i:s');
        $row = Db::transaction(function () use ($userId, $title, $start, $now, $pushFarm) {
            Db::table('users')->where('user_id', $userId)->lock(true)->find();
            $existing = Db::table('live_reservations')->where('creator_id', $userId)->where('status', 'scheduled')->find();
            if ($existing) throw new \InvalidArgumentException('live.reservation_exists');
            $id = Db::table('live_reservations')->insertGetId([
                'creator_id' => $userId,
                'title' => $title,
                'starts_at' => date('Y-m-d H:i:s', $start),
                'status' => 'scheduled',
                'push_farm' => $pushFarm ? 1 : 0,
                'created_at' => $now,
                'updated_at' => $now,
            ]);
            return Db::table('live_reservations')->where('id', $id)->find();
        });
        SystemNoticeService::previewOpened($row);
        return self::present($row, $userId, false);
    }

    public static function cancel(string $userId, int $id): array
    {
        $row = Db::table('live_reservations')->where(['id' => $id, 'creator_id' => $userId, 'status' => 'scheduled'])->find();
        if (!$row) throw new \InvalidArgumentException('live.reservation_not_found');
        Db::table('live_reservations')->where('id', $row['id'])->update([
            'status' => 'cancelled', 'updated_at' => date('Y-m-d H:i:s'),
        ]);
        $row['status'] = 'cancelled';
        SystemNoticeService::previewClosed($row, 'cancelled');
        return self::present($row, $userId, false);
    }

    /** The host can turn farm push on or off after the preview is saved. */
    public static function setPushFarm(string $userId, int $id, bool $pushFarm): array
    {
        $row = Db::table('live_reservations')->where([
            'id' => $id,
            'creator_id' => $userId,
            'status' => 'scheduled',
        ])->find();
        if (!$row) {
            throw new \InvalidArgumentException('live.reservation_not_found');
        }
        $flag = $pushFarm ? 1 : 0;
        Db::table('live_reservations')->where('id', $row['id'])->where('creator_id', $userId)->where('status', 'scheduled')->update([
            'push_farm' => $flag,
            'updated_at' => date('Y-m-d H:i:s'),
        ]);
        $row['push_farm'] = $flag;
        return self::present($row, $userId, false);
    }

    public static function subscribe(string $userId, int $id, bool $on): array
    {
        $row = self::openRow($id);
        if ((string)$row['creator_id'] === $userId) throw new \InvalidArgumentException('live.reservation_self');
        if ($on) {
            $exists = Db::table('live_reservation_subscribers')->where(['reservation_id' => $row['id'], 'user_id' => $userId])->find();
            if (!$exists) {
                try {
                    Db::table('live_reservation_subscribers')->insert([
                        'reservation_id' => $row['id'], 'user_id' => $userId, 'created_at' => date('Y-m-d H:i:s'),
                    ]);
                } catch (\Throwable $e) {
                    // A duplicate insert from a double tap is already subscribed.
                }
            }
        } else {
            Db::table('live_reservation_subscribers')->where(['reservation_id' => $row['id'], 'user_id' => $userId])->delete();
        }
        return self::present($row, $userId, $on);
    }

    public static function listFor(string $userId): array
    {
        try {
            $now = time();
            $visibleAfter = date('Y-m-d H:i:s', $now - LiveReservationPolicy::EXPIRE_AFTER_SECONDS);
            $rows = Db::table('live_reservations')->where('status', 'scheduled')
                ->whereRaw('(starts_at >= ? OR creator_id = ?)', [$visibleAfter, $userId])
                ->order('starts_at')->order('id')->limit(50)->select()->toArray();
            $ids = array_map(static fn (array $row) => (int)$row['id'], $rows);
            $mine = self::subscribedIds($userId, $ids);
            $names = self::names(array_column($rows, 'creator_id'));
            $upcoming = [];
            foreach ($rows as $row) {
                $item = self::present($row, $userId, isset($mine[(int)$row['id']]), $names);
                $item['soon'] = LiveReservationPolicy::shouldShowSoon(strtotime((string)$row['starts_at']) ?: 0, $now);
                $upcoming[] = $item;
            }
            $started = self::startedNotices($userId, $now, $names);
            return ['upcoming' => $upcoming, 'started' => $started];
        } catch (\Throwable $e) {
            return ['upcoming' => [], 'started' => []];
        }
    }

    /** A scheduled preview still in the future. Empty once viewers are allowed in. */
    public static function audienceOpensAt(string $userId, string $streamId, ?int $now = null): string
    {
        if ($userId === '' || $streamId === '') return '';
        $now = $now ?? time();
        try {
            $row = Db::table('live_reservations')->where([
                'creator_id' => $userId,
                'stream_id' => $streamId,
                'status' => 'scheduled',
            ])->find();
        } catch (\Throwable $e) {
            return '';
        }
        if (!$row) return '';
        $start = strtotime((string)($row['starts_at'] ?? ''));
        if (!$start || $start <= $now) return '';
        return date('Y-m-d H:i:s', $start);
    }

    /** Point the host's preview at a newly created stream. Do not tell viewers yet. */
    public static function claim(string $userId, string $streamId): void
    {
        if ($streamId === '') return;
        $expired = null;
        Db::transaction(function () use ($userId, $streamId, &$expired) {
            Db::table('users')->where('user_id', $userId)->lock(true)->find();
            $row = Db::table('live_reservations')->where('creator_id', $userId)->where('status', 'scheduled')->order('starts_at')->order('id')->find();
            if (!$row) return;
            if ((int)($row['push_farm'] ?? 0) !== 1 && !LiveReservationPolicy::stillAttachable(strtotime((string)$row['starts_at']) ?: 0, time())) {
                Db::table('live_reservations')->where('id', $row['id'])->where('status', 'scheduled')->update([
                    'status' => 'expired', 'updated_at' => date('Y-m-d H:i:s'),
                ]);
                $row['status'] = 'expired';
                $expired = $row;
                return;
            }
            Db::table('live_reservations')->where('id', $row['id'])->where('status', 'scheduled')->update([
                'stream_id' => $streamId, 'updated_at' => date('Y-m-d H:i:s'),
            ]);
        });
        if ($expired) SystemNoticeService::previewClosed($expired, 'expired');
    }

    /** Tell subscribers only after this claimed stream is actually live. */
    public static function attach(string $userId, string $streamId): void
    {
        if ($streamId === '') return;
        $notice = null;
        $expired = null;
        Db::transaction(function () use ($userId, $streamId, &$notice, &$expired) {
            Db::table('users')->where('user_id', $userId)->lock(true)->find();
            $live = Db::table('live_streams')->where('stream_id', $streamId)->where('creator_id', $userId)->where('status', 'live')->find();
            if (!$live) return;
            $row = Db::table('live_reservations')->where('creator_id', $userId)->where('status', 'scheduled')->where('stream_id', $streamId)->find();
            if (!$row) return;
            if ((int)($row['push_farm'] ?? 0) !== 1 && !LiveReservationPolicy::stillAttachable(strtotime((string)$row['starts_at']) ?: 0, time())) {
                Db::table('live_reservations')->where('id', $row['id'])->where('status', 'scheduled')->update([
                    'status' => 'expired', 'updated_at' => date('Y-m-d H:i:s'),
                ]);
                $row['status'] = 'expired';
                $expired = $row;
                return;
            }
            $now = date('Y-m-d H:i:s');
            $updated = Db::table('live_reservations')->where('id', $row['id'])->where('status', 'scheduled')->where('stream_id', $streamId)->update([
                'status' => 'live', 'started_notified_at' => $now, 'updated_at' => $now,
            ]);
            if (!$updated) return;
            $row['status'] = 'live';
            $notice = $row;
        });
        if ($expired) SystemNoticeService::previewClosed($expired, 'expired');
        if ($notice) self::notify($notice, 'live.reservation.started');
    }

    public static function tick(): array
    {
        $counts = ['reminded' => 0, 'expired' => 0];
        $now = time();
        $stamp = date('Y-m-d H:i:s', $now);
        $expireBefore = date('Y-m-d H:i:s', $now - LiveReservationPolicy::EXPIRE_AFTER_SECONDS);
        $expiredRows = Db::table('live_reservations')->where('status', 'scheduled')->where('push_farm', 0)
            ->where('starts_at', '<', $expireBefore)->order('id')->limit(100)->select()->toArray();
        foreach ($expiredRows as $row) {
            $updated = Db::table('live_reservations')->where('id', $row['id'])->where('status', 'scheduled')->update([
                'status' => 'expired', 'updated_at' => $stamp,
            ]);
            if (!$updated) continue;
            $row['status'] = 'expired';
            SystemNoticeService::previewClosed($row, 'expired');
            ++$counts['expired'];
        }
        $remindBefore = date('Y-m-d H:i:s', $now + LiveReservationPolicy::REMIND_BEFORE_SECONDS);
        $rows = Db::table('live_reservations')->where('status', 'scheduled')->whereNull('reminded_at')
            ->where('starts_at', '<=', $remindBefore)->where('starts_at', '>=', $expireBefore)->order('id')->limit(100)->select()->toArray();
        foreach ($rows as $row) {
            $updated = Db::table('live_reservations')->where('id', $row['id'])->where('status', 'scheduled')->whereNull('reminded_at')->update([
                'reminded_at' => $stamp, 'updated_at' => $stamp,
            ]);
            if (!$updated) continue;
            self::notify($row, 'live.reservation.reminder');
            ++$counts['reminded'];
        }
        return $counts;
    }

    private static function openRow(int $id): array
    {
        $row = $id > 0 ? Db::table('live_reservations')->where('id', $id)->where('status', 'scheduled')->find() : null;
        if (!$row || LiveReservationPolicy::shouldExpire(strtotime((string)$row['starts_at']) ?: 0, time())) {
            throw new \InvalidArgumentException('live.reservation_not_found');
        }
        return $row;
    }

    private static function subscribedIds(string $userId, array $ids): array
    {
        if (!$ids) return [];
        $found = [];
        foreach (Db::table('live_reservation_subscribers')->where('user_id', $userId)->whereIn('reservation_id', $ids)->select()->toArray() as $row) {
            $found[(int)$row['reservation_id']] = true;
        }
        return $found;
    }

    private static function startedNotices(string $userId, int $now, array $names): array
    {
        $since = date('Y-m-d H:i:s', $now - LiveReservationPolicy::STARTED_NOTICE_SECONDS);
        $rows = Db::table('live_reservations')->alias('r')
            ->join('live_reservation_subscribers s', 's.reservation_id = r.id')
            ->where('s.user_id', $userId)->where('r.status', 'live')->where('r.started_notified_at', '>=', $since)
            ->field('r.id,r.creator_id,r.title,r.starts_at,r.status,r.stream_id,r.reminded_at,r.started_notified_at')->order('r.started_notified_at', 'desc')->limit(20)->select()->toArray();
        $liveIds = [];
        foreach ($rows as $row) {
            $streamId = (string)($row['stream_id'] ?? '');
            if ($streamId !== '') $liveIds[$streamId] = true;
        }
        $still = [];
        if ($liveIds) {
            foreach (Db::table('live_streams')->whereIn('stream_id', array_keys($liveIds))->where('status', 'live')->field('stream_id')->select()->toArray() as $stream) {
                $still[(string)$stream['stream_id']] = true;
            }
        }
        $items = [];
        $names = $names + self::names(array_column($rows, 'creator_id'));
        foreach ($rows as $row) {
            if (!isset($still[(string)($row['stream_id'] ?? '')])) continue;
            $items[] = self::present($row, $userId, true, $names);
        }
        return $items;
    }

    private static function names(array $creatorIds): array
    {
        $ids = array_values(array_filter(array_unique(array_map('strval', $creatorIds))));
        if (!$ids) return [];
        $names = [];
        try {
            foreach (Db::table('users')->whereIn('user_id', $ids)->field('user_id,nickname,username')->select()->toArray() as $user) {
                $nick = trim((string)($user['nickname'] ?? ''));
                $name = trim((string)($user['username'] ?? ''));
                $names[(string)$user['user_id']] = $nick !== '' ? $nick : ($name !== '' ? $name : '主播');
            }
        } catch (\Throwable $e) {
            return [];
        }
        return $names;
    }

    private static function present(array $row, string $userId, bool $reserved, array $names = []): array
    {
        $creatorId = (string)$row['creator_id'];
        return [
            'id' => (int)$row['id'],
            'title' => (string)$row['title'],
            'starts_at' => (string)$row['starts_at'],
            'status' => (string)$row['status'],
            'stream_id' => (string)($row['stream_id'] ?? ''),
            'creator_id' => $creatorId,
            'creator_name' => $names[$creatorId] ?? '主播',
            'mine' => $creatorId === $userId,
            'reserved' => $reserved,
            'push_farm' => (int)($row['push_farm'] ?? 0) === 1 ? 1 : 0,
        ];
    }

    private static function notify(array $row, string $type): void
    {
        try {
            $subs = Db::table('live_reservation_subscribers')->where('reservation_id', $row['id'])->field('user_id')->select()->toArray();
        } catch (\Throwable $e) {
            return;
        }
        $names = self::names([(string)$row['creator_id']]);
        $payload = self::present($row, '', false, $names);
        foreach ($subs as $sub) {
            $userId = (string)($sub['user_id'] ?? '');
            if ($userId === '') continue;
            try {
                RealtimeEventService::publishUser($userId, $type, $payload);
            } catch (\Throwable $e) {
            }
        }
    }
}
