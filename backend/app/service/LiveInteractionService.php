<?php

namespace app\service;

use think\facade\Db;
use app\service\RealtimeEventService;

/** All seat and screen transitions serialize on the same stream row. */
class LiveInteractionService
{
    public const HOST_TIMEOUT_SECONDS = LiveExpiryPolicy::HOST_TIMEOUT_SECONDS;

    public static function expireStaleHosts(): void
    {
        // Compatibility entry point for CLI jobs only. HTTP reads do not reclaim rooms.
        (new LiveExpiryService())->run();
    }

    /**
     * Refresh the host timestamp. When $openIfDue is set, a room still marked
     * starting becomes live under the same row lock. The caller has already
     * checked that viewers are allowed in. Returns null if stop/expiry won.
     * The opened flag is set only when this call performs that transition.
     */
    public static function touchHost(array $stream, bool $openIfDue = false, ?bool &$opened = null): ?array
    {
        $opened = false;
        return Db::transaction(function () use ($stream, $openIfDue, &$opened) {
            $locked = Db::table('live_streams')->where('id', $stream['id'])->lock(true)->find();
            if (!$locked || !in_array($locked['status'] ?? '', ['starting', 'live'], true)) return null;
            $now = date('Y-m-d H:i:s');
            $changes = ['host_last_seen_at' => $now, 'updated_at' => $now];
            $opening = $openIfDue && ($locked['status'] ?? '') === 'starting';
            if ($opening) {
                $changes['status'] = 'live';
                if (empty($locked['started_at'])) $changes['started_at'] = $now;
            }
            $updated = Db::table('live_streams')->where('id', $locked['id'])
                ->whereIn('status', ['starting', 'live'])->update($changes);
            if (!$updated) return null;
            $opened = $opening;
            return array_replace($locked, $changes);
        });
    }

    /** Force-stop every starting/live room owned by this OpenIM user id. */
    public static function stopByCreator(string $creatorId): int
    {
        $creatorId = trim($creatorId);
        if ($creatorId === '') return 0;
        $rows = Db::table('live_streams')
            ->where('creator_id', $creatorId)
            ->whereIn('status', ['starting', 'live'])
            ->field('id,stream_id')
            ->select()
            ->toArray();
        $stopped = 0;
        $now = date('Y-m-d H:i:s');
        foreach ($rows as $stream) {
            $changed = Db::transaction(function () use ($stream, $now) {
                $locked = Db::table('live_streams')->where('id', $stream['id'])->lock(true)->find();
                if (!$locked || !in_array($locked['status'], ['starting', 'live'], true)) return false;
                Db::table('live_streams')->where('id', $locked['id'])->update([
                    'status' => 'stopped',
                    'screen_presenter_id' => '',
                    'stopped_at' => $now,
                    'updated_at' => $now,
                ]);
                Db::table('live_cohosts')->where('stream_id', (string)$locked['stream_id'])->whereNull('left_at')->update([
                    'status' => 'expired',
                    'screen_status' => 'none',
                    'left_at' => $now,
                ]);
                return true;
            });
            if ($changed) {
                $stopped++;
                RealtimeEventService::publishLive((string)$stream['stream_id'], 'live.permission_revoked', [
                    'creator_id' => $creatorId,
                    'stopped_at' => $now,
                ]);
            }
        }
        return $stopped;
    }

    public static function state(string $streamId, string $actor): array
    {
        return Db::transaction(function () use ($streamId, $actor) {
            $stream = self::stream($streamId);
            self::expire($stream);
            $now = date('Y-m-d H:i:s');
            if ($stream['creator_id'] !== $actor) {
                // Waiting clients keep their request alive; active publishers need a heartbeat.
                Db::table('live_cohosts')->where(['stream_id' => $streamId, 'user_id' => $actor])
                    ->whereIn('status', ['pending', 'approved'])->whereNull('left_at')->update(['last_seen_at' => $now]);
            }
            return self::snapshot($stream, $actor);
        });
    }

    public static function act(string $streamId, string $actor, string $action, string $target = ''): array
    {
        return Db::transaction(function () use ($streamId, $actor, $action, $target) {
            $stream = self::stream($streamId);
            self::expire($stream);
            $host = $actor === $stream['creator_id'];
            $now = date('Y-m-d H:i:s');
            if ($action === 'leave') {
                self::release($stream, $actor, 'none');
                return self::snapshot($stream, $actor);
            }
            if (!in_array($stream['status'], ['starting', 'live'], true)) throw new \DomainException('live.not_found');
            if (in_array($action, ['approve', 'reject', 'remove', 'screen_approve', 'screen_reject'], true)) {
                if (!$host) throw new \DomainException('live.host_required');
                $row = self::seat($streamId, $target);
                if (!$row || $row['left_at'] !== null) throw new \DomainException('live.cohost_request_not_found');
                if ($action === 'remove') {
                    self::release($stream, $target, 'revoked');
                } elseif ($action === 'approve' || $action === 'reject') {
                    if ($row['status'] !== 'pending') throw new \DomainException('live.cohost_request_not_found');
                    if ($action === 'approve' && Db::table('live_cohosts')->where('stream_id', $streamId)->whereIn('status', ['approved', 'active'])->whereNull('left_at')->count() >= 9) {
                        throw new \DomainException('live.cohost_limit');
                    }
                    Db::table('live_cohosts')->where('id', $row['id'])->update([
                        'status' => $action === 'approve' ? 'approved' : 'rejected', 'reviewed_at' => $now,
                        'left_at' => $action === 'approve' ? null : $now, 'last_seen_at' => $now,
                    ]);
                } else {
                    if ($row['status'] !== 'active' || $row['screen_status'] !== 'pending') throw new \DomainException('live.screen_request_not_found');
                    if ($action === 'screen_approve') {
                        if ($stream['screen_presenter_id'] !== '') throw new \DomainException('live.screen_busy');
                        // Reserve the single screen slot before the guest confirms capture.
                        $stream['screen_presenter_id'] = $target;
                        Db::table('live_streams')->where('id', $stream['id'])->update(['screen_presenter_id' => $target]);
                    }
                    Db::table('live_cohosts')->where('id', $row['id'])->update(['screen_status' => $action === 'screen_approve' ? 'approved' : 'rejected', 'screen_requested_at' => $now]);
                }
            } elseif ($action === 'request') {
                if ($host) throw new \DomainException('live.creator_cohost');
                $row = self::seat($streamId, $actor);
                if ($row && $row['left_at'] === null && in_array($row['status'], ['pending', 'approved', 'active'], true)) return self::snapshot($stream, $actor);
                if ($row && in_array($row['status'], ['rejected', 'revoked'], true) && strtotime((string)$row['reviewed_at']) > time() - 60) throw new \DomainException('live.cohost_rejected');
                if (Db::table('live_cohosts')->where('stream_id', $streamId)->where('status', 'pending')->whereNull('left_at')->count() >= 50) throw new \DomainException('live.requests_full');
                $data = ['stream_id' => $streamId, 'user_id' => $actor, 'status' => 'pending', 'created_at' => $now, 'last_seen_at' => $now, 'left_at' => null, 'reviewed_at' => null, 'screen_status' => 'none', 'screen_requested_at' => null];
                if ($row) Db::table('live_cohosts')->where('id', $row['id'])->update($data);
                else Db::table('live_cohosts')->insert($data);
            } elseif ($action === 'activate' || $action === 'heartbeat') {
                $row = self::seat($streamId, $actor);
                if (!$row || $row['left_at'] !== null || !in_array($row['status'], $action === 'activate' ? ['approved', 'active'] : ['active'], true)) throw new \DomainException('live.approval_required');
                Db::table('live_cohosts')->where('id', $row['id'])->update(['status' => 'active', 'last_seen_at' => $now]);
            } elseif ($action === 'screen_request') {
                $row = self::seat($streamId, $actor);
                if (!$row || $row['status'] !== 'active' || $row['left_at'] !== null) throw new \DomainException('live.approval_required');
                if (!in_array($row['screen_status'], ['pending', 'approved', 'active'], true)) {
                    if ($row['screen_status'] === 'rejected' && strtotime((string)$row['screen_requested_at']) > time() - 60) throw new \DomainException('live.cohost_rejected');
                    Db::table('live_cohosts')->where('id', $row['id'])->update(['screen_status' => 'pending', 'screen_requested_at' => $now]);
                }
            } elseif ($action === 'screen_start') {
                $row = self::seat($streamId, $actor);
                if (!$host && (!$row || $row['status'] !== 'active' || $row['left_at'] !== null || !in_array($row['screen_status'], ['approved', 'active'], true))) throw new \DomainException('live.screen_approval_required');
                if ($stream['screen_presenter_id'] !== '' && $stream['screen_presenter_id'] !== $actor) throw new \DomainException('live.screen_busy');
                $stream['screen_presenter_id'] = $actor;
                Db::table('live_streams')->where('id', $stream['id'])->update(['screen_presenter_id' => $actor]);
                if (!$host) Db::table('live_cohosts')->where('id', $row['id'])->update(['screen_status' => 'active', 'screen_requested_at' => $now]);
            } elseif ($action === 'screen_stop') {
                if (!$host && $stream['screen_presenter_id'] !== $actor) throw new \DomainException('live.screen_approval_required');
                $presenter = (string)$stream['screen_presenter_id'];
                if ($host) {
                    if ($presenter !== '') Db::table('live_cohosts')->where(['stream_id' => $streamId, 'user_id' => $presenter])->update(['screen_status' => 'none', 'screen_requested_at' => null]);
                    $stream['screen_presenter_id'] = '';
                    Db::table('live_streams')->where('id', $stream['id'])->update(['screen_presenter_id' => '']);
                } else {
                    $row = self::seat($streamId, $actor);
                    if (!$row || $row['left_at'] !== null || !in_array($row['screen_status'], ['approved', 'active'], true)) throw new \DomainException('live.screen_approval_required');
                    Db::table('live_cohosts')->where('id', $row['id'])->update(['screen_status' => 'approved', 'screen_requested_at' => $now]);
                }
            } else throw new \DomainException('common.invalid_params');
            return self::snapshot($stream, $actor);
        });
    }

    private static function stream(string $id): array
    {
        $stream = Db::table('live_streams')->where('stream_id', $id)->lock(true)->find();
        if (!$stream) throw new \DomainException('live.not_found');
        return $stream;
    }

    private static function seat(string $id, string $uid): ?array
    {
        return Db::table('live_cohosts')->where(['stream_id' => $id, 'user_id' => $uid])->find() ?: null;
    }

    private static function release(array &$stream, string $uid, string $status): void
    {
        Db::table('live_cohosts')->where(['stream_id' => $stream['stream_id'], 'user_id' => $uid])->update([
            'status' => $status, 'left_at' => date('Y-m-d H:i:s'), 'reviewed_at' => date('Y-m-d H:i:s'), 'screen_status' => 'none', 'screen_requested_at' => null,
        ]);
        if ($stream['screen_presenter_id'] === $uid) {
            $stream['screen_presenter_id'] = '';
            Db::table('live_streams')->where('id', $stream['id'])->update(['screen_presenter_id' => '']);
        }
    }

    private static function expire(array &$stream): void
    {
        $rows = Db::table('live_cohosts')->where('stream_id', $stream['stream_id'])->whereNull('left_at')->where('last_seen_at', '<', date('Y-m-d H:i:s', time() - 120))->select()->toArray();
        foreach ($rows as $row) {
            $userId = (string)$row['user_id'];
            self::release($stream, $userId, 'expired');
            RealtimeEventService::publishLive((string)$stream['stream_id'], 'live.interaction.changed', [
                'action' => 'expire',
                'actor_user_id' => $userId,
                'target_user_id' => $userId,
                'notify_user_ids' => [(string)$stream['creator_id'], $userId],
            ]);
        }

    }

    private static function snapshot(array $stream, string $actor): array
    {
        $self = self::seat($stream['stream_id'], $actor);
        $host = $stream['creator_id'] === $actor;
        $rtc = new TencentRtcService();
        $data = ['status' => $stream['status'], 'is_creator' => $host, 'cohost_status' => $self['status'] ?? 'none', 'screen_status' => $self['screen_status'] ?? 'none', 'screen_presenter_id' => $stream['screen_presenter_id'], 'participants' => []];
        if ($host || ($self && $self['status'] === 'active' && $self['left_at'] === null)) {
            $rows = Db::table('live_cohosts')->alias('c')->leftJoin('users u', 'u.user_id=c.user_id')->where('c.stream_id', $stream['stream_id'])->whereNull('c.left_at')->field('c.user_id,c.status,c.screen_status,u.nickname,u.username')->order('c.created_at')->select()->toArray();
            foreach ($rows as $row) {
                if (!$host && $row['status'] !== 'active') continue;
                $data['participants'][] = ['user_id' => $row['user_id'], 'rtc_user_id' => $rtc->publicIdentity($row['user_id'])['userID'], 'name' => $row['nickname'] ?: ($row['username'] ?: $row['user_id']), 'status' => $row['status'], 'screen_status' => $row['screen_status']];
            }
            $data['host_rtc_user_id'] = $rtc->publicIdentity($stream['creator_id'])['userID'];
        }
        return $data;
    }
}
