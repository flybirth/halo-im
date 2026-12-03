<?php

namespace app\service;

use think\facade\Cache;
use think\facade\Db;

/** Background-only cloud-confirmed reclamation. Never called by a page read. */
class LiveExpiryService
{
    private TencentLiveService $provider;
    private $redis;
    private $clock;
    private string $prefix;

    public function __construct(?TencentLiveService $provider = null, $redis = null, ?callable $clock = null, string $prefix = 'live:expiry:')
    {
        $this->provider = $provider ?? new TencentLiveService();
        $this->redis = $redis ?? Cache::store('redis')->handler();
        $this->clock = $clock ?? static fn () => time();
        $this->prefix = $prefix;
    }

    private function now(): int { return (int)($this->clock)(); }

    private function raw(array $arguments)
    {
        // Predis executeRaw bypasses its configured key-prefix processor, unlike
        // get/setex. Use the same command factory for leases and ordinary keys.
        $command = array_shift($arguments);
        return $this->redis instanceof \Predis\Client
            ? $this->redis->executeCommand($this->redis->createCommand($command, $arguments))
            : $this->redis->rawCommand($command, ...$arguments);
    }

    /** Optional exact stream IDs support isolated integration checks, not an HTTP API. */
    public function run(?array $streamIds = null): array
    {
        $counts = array_fill_keys(['checked', 'expired', 'observing', 'active', 'unknown', 'fresh', 'raced', 'failed'], 0);
        $lease = $this->prefix . 'lease';
        $token = bin2hex(random_bytes(16));
        if (!$this->raw(['SET', $lease, $token, 'NX', 'EX', '60'])) return $counts + ['busy' => true];
        try {
            $cursorKey = $this->prefix . 'cursor';
            $cursor = $streamIds === null ? max(0, (int)$this->redis->get($cursorKey)) : 0;
            $query = Db::table('live_streams')->whereIn('status', ['starting', 'live'])
                ->where('id', '>', $cursor)->order('id')->limit(100);
            if ($streamIds !== null) {
                if (!$streamIds) return $counts;
                $query->whereIn('stream_id', $streamIds);
            }
            $rows = $query->select()->toArray();
            $deadline = microtime(true) + 20;
            $lastId = $cursor;
            foreach ($rows as $stream) {
                if (microtime(true) >= $deadline || $this->redis->get($lease) !== $token) break;
                $lastId = (int)$stream['id'];
                try {
                    $result = $this->reconcile($stream, $lease, $token);
                    ++$counts['checked'];
                    ++$counts[$result];
                } catch (\Throwable $error) {
                    // Never leak cloud URLs, signatures, SQL or connection credentials.
                    ++$counts['failed'];
                }
            }
            if ($streamIds === null) {
                $finished = !$rows || (count($rows) < 100 && $lastId === (int)end($rows)['id']);
                $this->redis->set($cursorKey, $finished ? '0' : (string)$lastId);
            }
            $this->redis->setex($this->prefix . 'last-run', 180, json_encode(['checked_at' => $this->now()] + $counts));
            return $counts;
        } finally {
            $this->raw(['EVAL', 'if redis.call("get",KEYS[1]) == ARGV[1] then return redis.call("del",KEYS[1]) else return 0 end', '1', $lease, $token]);
        }
    }

    private function reconcile(array $stream, string $lease, string $token): string
    {
        $key = $this->prefix . 'observation:' . hash('sha256', (string)$stream['stream_id']);
        if (!LiveExpiryPolicy::stale($stream, $this->now())) {
            $this->redis->del($key);
            return 'fresh';
        }
        // Network operation deliberately precedes the SQL transaction / row lock.
        $cloud = $this->provider->queryStreamState((string)$stream['stream_id']);
        $state = (string)($cloud['state'] ?? 'unknown');
        $previous = json_decode((string)($this->redis->get($key) ?: ''), true);
        $previous = is_array($previous) ? $previous : null;
        $now = $this->now();
        $decision = LiveExpiryPolicy::decision($stream, $state, $previous, $now);
        if (in_array($decision, ['fresh', 'active', 'unknown'], true)) {
            $this->redis->del($key);
            return $decision;
        }
        if ($decision === 'observe') {
            $same = $previous && ($previous['fingerprint'] ?? '') === LiveExpiryPolicy::fingerprint($stream)
                && $now >= (int)($previous['first_inactive_at'] ?? 0)
                && $now - (int)($previous['first_inactive_at'] ?? 0) <= LiveExpiryPolicy::OBSERVATION_TTL;
            $this->redis->setex($key, LiveExpiryPolicy::OBSERVATION_TTL, json_encode([
                'fingerprint' => LiveExpiryPolicy::fingerprint($stream), 'state' => $state,
                'first_inactive_at' => $same ? (int)$previous['first_inactive_at'] : $now,
            ]));
            return 'observing';
        }
        if ($this->redis->get($lease) !== $token) return 'raced';
        $stopped = Db::transaction(function () use ($stream, $now) {
            $locked = Db::table('live_streams')->where('id', $stream['id'])->lock(true)->find();
            if (!$locked || !LiveExpiryPolicy::stale($locked, $this->now())
                || LiveExpiryPolicy::fingerprint($locked) !== LiveExpiryPolicy::fingerprint($stream)) return null;
            $stoppedAt = date('Y-m-d H:i:s', $now);
            Db::table('live_streams')->where('id', $locked['id'])->update([
                'status' => 'stopped', 'screen_presenter_id' => '', 'stopped_at' => $stoppedAt, 'updated_at' => $stoppedAt,
            ]);
            Db::table('live_cohosts')->where('stream_id', $locked['stream_id'])->whereNull('left_at')->update([
                'status' => 'expired', 'screen_status' => 'none', 'left_at' => $stoppedAt,
            ]);
            return $locked;
        });
        $this->redis->del($key);
        if (!$stopped) return 'raced';
        $payload = ['creator_id' => (string)$stopped['creator_id'], 'stopped_at' => date('Y-m-d H:i:s', $now),
            'reason' => 'heartbeat_timeout_and_cloud_inactive', 'cloud_state' => $state];
        RealtimeEventService::publishLive((string)$stopped['stream_id'], 'live.host.expired', $payload);
        return 'expired';
    }
}
