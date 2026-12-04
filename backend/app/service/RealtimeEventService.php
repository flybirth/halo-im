<?php

namespace app\service;

use think\facade\Cache;
use think\facade\Log;

/**
 * System-wide realtime event publisher.
 *
 * Important events are persisted in a Redis Stream and also fanned out through
 * Pub/Sub. The gateway only handles connections; PHP remains the authority for
 * authorization and state transitions.
 */
class RealtimeEventService
{
    private const STREAM = 'realtime:events';
    private const CHANNEL_PREFIX = 'realtime:pub:';
    private const EVENT_SEQUENCE = 'realtime:event:sequence';

    public static function publish(string $type, string $channel, array $payload = [], ?string $entityId = null): ?array
    {
        $channel = trim($channel);
        if ($channel === '') return null;
        try {
            $redis = Cache::store('redis')->handler();
            $sequence = (int)$redis->incr('realtime:sequence:' . self::key($channel));
            $eventId = (int)$redis->incr(self::EVENT_SEQUENCE);
            $event = [
                'type' => $type,
                'event_id' => $eventId,
                'sequence' => $sequence,
                'channel' => $channel,
                'entity_id' => (string)($entityId ?? self::entityId($channel)),
                'server_time_ms' => (int)round(microtime(true) * 1000),
                'payload' => $payload,
            ];
            $encoded = json_encode($event, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
            if ($encoded === false) return null;
            // Stream is the durable/replay path. Pub/Sub is the low-latency path.
            // The project uses Predis in production, while a few development
            // images use phpredis. Their XADD signatures differ, so keep the
            // compatibility code here instead of letting a stream write
            // failure suppress the realtime publish entirely.
            self::appendStream($redis, $encoded);
            $redis->publish(self::CHANNEL_PREFIX . $channel, $encoded);
            return $event;
        } catch (\Throwable $error) {
            Log::warning('Realtime event publish failed', [
                'type' => $type,
                'channel' => $channel,
                'reason' => $error->getMessage(),
            ]);
            return null;
        }
    }

    private static function appendStream($redis, string $encoded): void
    {
        if ($redis instanceof \Predis\Client) {
            // Predis accepts the field map as the third argument.
            $redis->xadd(self::STREAM, '*', ['event' => $encoded]);
            // Trim after insertion; approximate trimming is supported by all
            // Redis 6+ deployments without relying on a client-specific
            // method signature.
            try {
                $redis->executeRaw(['XTRIM', self::STREAM, 'MAXLEN', '~', '10000']);
            } catch (\Throwable $ignored) {
                // Retention is best-effort; delivery still uses Pub/Sub.
            }
            return;
        }

        // phpredis exposes xAdd with the MAXLEN and approximate arguments.
        if (method_exists($redis, 'xAdd')) {
            try {
                $redis->xAdd(self::STREAM, '*', ['event' => $encoded], 10000, true);
                return;
            } catch (\Throwable $firstError) {
                // Some phpredis versions omit the optional trim arguments.
                $redis->xAdd(self::STREAM, '*', ['event' => $encoded]);
                return;
            }
        }

        // Last-resort raw command for Redis-compatible handlers.
        if (method_exists($redis, 'executeRaw')) {
            $redis->executeRaw(['XADD', self::STREAM, 'MAXLEN', '~', '10000', '*', 'event', $encoded]);
        }
    }

    public static function publishMeeting(int $meetingId, string $type, array $payload = []): ?array
    {
        return self::publish($type, 'meeting:' . $meetingId, $payload, (string)$meetingId);
    }

    public static function publishUser(string $userId, string $type, array $payload = []): ?array
    {
        return self::publish($type, 'user:' . $userId, $payload, $userId);
    }

    public static function publishLive(string $streamId, string $type, array $payload = []): ?array
    {
        $streamId = trim($streamId);
        if ($streamId === '') return null;
        return self::publish($type, 'live:' . $streamId, $payload, $streamId);
    }

    private static function key(string $value): string
    {
        return preg_replace('/[^a-zA-Z0-9:_-]/', '_', $value);
    }

    private static function entityId(string $channel): string
    {
        return (string)preg_replace('/^[^:]+:/', '', $channel);
    }
}
