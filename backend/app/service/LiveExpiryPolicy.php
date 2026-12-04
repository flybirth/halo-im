<?php

namespace app\service;

/** Pure expiry decisions: an unavailable cloud control plane is not an ended stream. */
class LiveExpiryPolicy
{
    public const HOST_TIMEOUT_SECONDS = 180;
    public const CONFIRM_SECONDS = 30;
    public const OBSERVATION_TTL = 600;

    public static function stale(array $stream, int $now): bool
    {
        if (!in_array($stream['status'] ?? '', ['starting', 'live'], true)) return false;
        $seen = $stream['host_last_seen_at'] ?? $stream['started_at'] ?? $stream['created_at'] ?? null;
        $timestamp = $seen ? strtotime((string)$seen) : false;
        return $timestamp !== false && $timestamp < $now - self::HOST_TIMEOUT_SECONDS;
    }

    public static function fingerprint(array $stream): string
    {
        return hash('sha256', json_encode(array_map(static fn ($key) => $stream[$key] ?? null,
            ['id', 'stream_id', 'status', 'host_last_seen_at', 'started_at', 'created_at'])));
    }

    public static function decision(array $stream, string $cloudState, ?array $previous, int $now): string
    {
        if (!self::stale($stream, $now)) return 'fresh';
        if ($cloudState === 'active') return 'active';
        if (!in_array($cloudState, ['inactive', 'forbid'], true)) return 'unknown';
        if (!$previous || ($previous['fingerprint'] ?? '') !== self::fingerprint($stream)
            || !in_array($previous['state'] ?? '', ['inactive', 'forbid'], true)) return 'observe';
        $age = $now - (int)($previous['first_inactive_at'] ?? 0);
        return $age >= self::CONFIRM_SECONDS && $age <= self::OBSERVATION_TTL ? 'expire' : 'observe';
    }
}
