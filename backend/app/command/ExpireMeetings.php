<?php

namespace app\command;

use think\console\Command;
use think\console\Input;
use think\console\Output;
use think\facade\Db;
use think\facade\Log;
use think\facade\Cache;
use app\service\RealtimeEventService;

/**
 * Mark meeting rooms as expired after their server-side expires_at.
 *
 * This is intentionally independent from HTTP traffic: an empty room must
 * still be released on time, while a creator leaving must not end the room.
 */
class ExpireMeetings extends Command
{
    protected function configure()
    {
        $this->setName('meeting:expire')
            ->setDescription('Expire meeting rooms whose server-side expiry time has passed.');
    }

    protected function execute(Input $input, Output $output)
    {
        $now = date('Y-m-d H:i:s');
        $warningIds = Db::table('meetings')
            ->whereIn('status', ['created', 'scheduled', 'active'])
            ->whereBetweenTime('expires_at', date('Y-m-d H:i:s', time()), date('Y-m-d H:i:s', time() + 300))
            ->column('id');
        foreach ($warningIds as $warningId) {
            try {
                $redis = Cache::store('redis')->handler();
                if ($redis->set('realtime:meeting-warning:' . $warningId, '1', ['NX', 'EX' => 86400])) {
                    $expires = Db::table('meetings')->where('id', $warningId)->value('expires_at');
                    RealtimeEventService::publishMeeting((int)$warningId, 'meeting.warning', [
                        'remaining_seconds' => max(1, (int)strtotime((string)$expires) - time()),
                        'expires_at_ms' => (int)strtotime((string)$expires) * 1000,
                    ]);
                }
            } catch (\Throwable $error) {
                Log::warning('Meeting warning publish failed', ['meeting_id' => $warningId, 'reason' => $error->getMessage()]);
            }
        }
        $scheduledIds = Db::table('meetings')
            ->where('status', 'scheduled')
            ->where('created_mode', 'scheduled')
            ->where('scheduled_start_at', '<=', $now)
            ->column('id');
        foreach ($scheduledIds as $scheduledId) {
            try {
                $count = (int)Db::table('meeting_participants')->where('meeting_id', $scheduledId)->whereIn('status', ['joining', 'joined'])->count();
                $meeting = Db::table('meetings')->where('id', $scheduledId)->where('status', 'scheduled')->find();
                if (!$meeting) continue;
                if ($count < 1) {
                    $changed = Db::table('meetings')->where('id', $scheduledId)->where('status', 'scheduled')->update([
                        'status' => 'ended',
                        'ended_at' => $now,
                        'updated_at' => $now,
                        'screen_share_user_id' => null,
                        'screen_share_started_at' => null,
                        'live_status' => 'stopped',
                        'live_stopped_at' => $now,
                    ]);
                    if ($changed) {
                        $payload = ['reason' => 'empty', 'meeting_id' => (string)$scheduledId];
                        RealtimeEventService::publishMeeting((int)$scheduledId, 'meeting.ended', $payload);
                        if (!empty($meeting['creator_id'])) RealtimeEventService::publishUser((string)$meeting['creator_id'], 'meeting.ended', $payload);
                    }
                    continue;
                }
                $duration = max(5, (int)($meeting['effective_duration_minutes'] ?? $meeting['scheduled_duration_minutes'] ?? 120));
                $changed = Db::table('meetings')->where('id', $scheduledId)->where('status', 'scheduled')->update([
                    'status' => 'active',
                    'started_at' => $now,
                    'expires_at' => date('Y-m-d H:i:s', time() + $duration * 60),
                    'updated_at' => $now,
                ]);
                if ($changed) {
                    $fresh = Db::table('meetings')->where('id', $scheduledId)->find();
                    $snapshot = [
                        'meeting_id' => (string)$scheduledId,
                        'status' => 'active',
                        'started_at' => $fresh['started_at'] ?? $now,
                        'expires_at' => $fresh['expires_at'] ?? null,
                        'expires_at_ms' => !empty($fresh['expires_at']) ? strtotime((string)$fresh['expires_at']) * 1000 : null,
                        'server_time_ms' => (int)round(microtime(true) * 1000),
                        'scheduled_start_at' => $fresh['scheduled_start_at'] ?? null,
                    ];
                    RealtimeEventService::publishMeeting((int)$scheduledId, 'meeting.snapshot', ['snapshot' => $snapshot]);
                }
            } catch (\Throwable $error) {
                Log::warning('Scheduled meeting lifecycle failed', ['meeting_id' => $scheduledId, 'reason' => $error->getMessage()]);
            }
        }

        $ids = Db::table('meetings')
            ->whereIn('status', ['created', 'scheduled', 'active'])
            ->where('expires_at', '<=', $now)
            ->column('id');
        $expired = 0;

        foreach ($ids as $id) {
            try {
                $changed = false;
                $creatorId = '';
                $expiresAtMs = null;
                Db::transaction(function () use ($id, $now, &$expired, &$changed) {
                    $changed = Db::table('meetings')
                        ->where('id', $id)
                        ->whereIn('status', ['created', 'scheduled', 'active'])
                        ->where('expires_at', '<=', $now)
                        ->update([
                            'status' => 'expired',
                            'updated_at' => $now,
                            'screen_share_user_id' => null,
                            'screen_share_started_at' => null,
                        ]);
                    if (!$changed) return;

                    Db::table('meeting_participants')
                        ->where('meeting_id', $id)
                        ->whereIn('status', ['invited', 'joining', 'joined'])
                        ->update([
                            'status' => 'left',
                            'left_at' => $now,
                            'updated_at' => $now,
                        ]);
                    $expired++;
                });
                // Publish only after the transaction has committed. This
                // prevents a client from receiving an expiry event while the
                // participant cleanup is still invisible to a subsequent
                // snapshot request.
                if ($changed) {
                    $meeting = Db::table('meetings')->where('id', $id)->field('creator_id,expires_at')->find() ?: [];
                    $creatorId = (string)($meeting['creator_id'] ?? '');
                    $expiresAtMs = strtotime((string)($meeting['expires_at'] ?? $now)) * 1000;
                    $payload = [
                        'reason' => 'expired',
                        'expires_at_ms' => $expiresAtMs,
                        'meeting_id' => (string)$id,
                    ];
                    RealtimeEventService::publishMeeting((int)$id, 'meeting.expired', $payload);
                    if ($creatorId !== '') RealtimeEventService::publishUser($creatorId, 'meeting.expired', $payload);
                }
            } catch (\Throwable $error) {
                Log::warning('Meeting expiry failed', [
                    'meeting_id' => $id,
                    'reason' => $error->getMessage(),
                ]);
            }
        }

        $output->writeln(sprintf('Meeting expiry complete. expired=%d', $expired));
        return 0;
    }
}
