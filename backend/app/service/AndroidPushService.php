<?php

namespace app\service;

/**
 * Issues installation-scoped credentials for the self-hosted Android push
 * gateway. Only a SHA-256 digest is stored in Redis; the plaintext token is
 * returned once to the authenticated app.
 */
class AndroidPushService
{
    private const PREFIX = 'linkx:android-push:';
    private const TOKEN_TTL = 2592000; // 30 days

    public static function bind(string $userId, string $deviceId, array $metadata = [], string $currentToken = ''): array
    {
        $redis = self::redis();
        $deviceKey = self::PREFIX . 'device:' . $deviceId;
        $oldTokenHash = (string) $redis->hGet($deviceKey, 'token_hash');
        $reused = self::reuseCurrentToken($redis, $deviceKey, $userId, $deviceId, $oldTokenHash, $currentToken, $metadata);
        if ($reused !== null) {
            return $reused;
        }

        $token = self::base64Url(random_bytes(32));
        $tokenHash = hash('sha256', $token);
        $expiresAt = time() + self::TOKEN_TTL;

        if ($oldTokenHash !== '') {
            $previousTokenHash = (string) $redis->hGet($deviceKey, 'previous_token_hash');
            if ($previousTokenHash !== '' && !hash_equals($previousTokenHash, $oldTokenHash)) {
                $redis->del(self::PREFIX . 'token:' . $previousTokenHash);
            }
            // Give the already-running native service enough time to consume
            // the newly issued credential before its current socket reconnects.
            $redis->expire(self::PREFIX . 'token:' . $oldTokenHash, 600);
        }

        $record = [
            'user_id' => $userId,
            'device_id' => $deviceId,
            'platform' => 'android',
            'issued_at' => time(),
            'expires_at' => $expiresAt,
        ];
        $redis->setEx(
            self::PREFIX . 'token:' . $tokenHash,
            self::TOKEN_TTL,
            json_encode($record, JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE)
        );

        $deviceRecord = array_merge($metadata, $record, [
            'token_hash' => $tokenHash,
            'previous_token_hash' => $oldTokenHash,
        ]);
        $redis->hMSet($deviceKey, array_map(static function ($value) {
            if (is_bool($value)) return $value ? '1' : '0';
            if (is_scalar($value) || $value === null) return (string) $value;
            return json_encode($value, JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE);
        }, $deviceRecord));
        $redis->expire($deviceKey, self::TOKEN_TTL);
        $redis->sAdd(self::PREFIX . 'user:' . $userId . ':devices', $deviceId);
        $redis->expire(self::PREFIX . 'user:' . $userId . ':devices', self::TOKEN_TTL);

        return self::bindingResponse($deviceId, $token, self::TOKEN_TTL);
    }

    public static function unbind(string $userId, string $deviceId): void
    {
        $redis = self::redis();
        $deviceKey = self::PREFIX . 'device:' . $deviceId;
        $owner = (string) $redis->hGet($deviceKey, 'user_id');
        if ($owner !== '' && !hash_equals($owner, $userId)) {
            return;
        }
        $tokenHash = (string) $redis->hGet($deviceKey, 'token_hash');
        if ($tokenHash !== '') $redis->del(self::PREFIX . 'token:' . $tokenHash);
        $previousTokenHash = (string) $redis->hGet($deviceKey, 'previous_token_hash');
        if ($previousTokenHash !== '') $redis->del(self::PREFIX . 'token:' . $previousTokenHash);
        $redis->del($deviceKey);
        $redis->sRem(self::PREFIX . 'user:' . $userId . ':devices', $deviceId);
        $redis->del(self::PREFIX . 'pending:' . $deviceId, self::PREFIX . 'pending-data:' . $deviceId);
    }

    public static function revokeUser(string $userId): void
    {
        $redis = self::redis();
        $userKey = self::PREFIX . 'user:' . $userId . ':devices';
        $deviceIds = $redis->sMembers($userKey) ?: [];
        foreach ($deviceIds as $deviceId) self::unbind($userId, (string)$deviceId);
        $redis->del($userKey);
    }

    private static function reuseCurrentToken(
        \Redis $redis,
        string $deviceKey,
        string $userId,
        string $deviceId,
        string $storedHash,
        string $currentToken,
        array $metadata
    ): ?array {
        if (!preg_match('/^[A-Za-z0-9_-]{40,96}$/', $currentToken) || $storedHash === '') {
            return null;
        }
        $currentHash = hash('sha256', $currentToken);
        $previousHash = (string)$redis->hGet($deviceKey, 'previous_token_hash');
        $matchesStored = hash_equals($storedHash, $currentHash);
        $matchesPrevious = $previousHash !== '' && hash_equals($previousHash, $currentHash);
        if (!$matchesStored && !$matchesPrevious) {
            return null;
        }
        $raw = $redis->get(self::PREFIX . 'token:' . $currentHash);
        $record = is_string($raw) ? json_decode($raw, true) : null;
        $expiresAt = (int)($record['expires_at'] ?? 0);
        if (!is_array($record)
            || !hash_equals((string)($record['user_id'] ?? ''), $userId)
            || !hash_equals((string)($record['device_id'] ?? ''), $deviceId)
            || $expiresAt <= time() + 86400) {
            return null;
        }

        $remaining = max(1, $expiresAt - time());
        $values = array_merge($metadata, ['last_bound_at' => time()]);
        if ($matchesPrevious) {
            // The native service was still using the immediately previous
            // credential. Promote it again instead of rotating a third token.
            $values['token_hash'] = $currentHash;
            $values['previous_token_hash'] = $storedHash;
            $redis->expire(self::PREFIX . 'token:' . $currentHash, $remaining);
            $redis->expire(self::PREFIX . 'token:' . $storedHash, 600);
        }
        $redis->hMSet($deviceKey, array_map(static function ($value) {
            if (is_bool($value)) return $value ? '1' : '0';
            return is_scalar($value) || $value === null
                ? (string)$value
                : json_encode($value, JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE);
        }, $values));
        $redis->expire($deviceKey, $remaining);
        $redis->sAdd(self::PREFIX . 'user:' . $userId . ':devices', $deviceId);
        $redis->expire(self::PREFIX . 'user:' . $userId . ':devices', $remaining);
        return self::bindingResponse($deviceId, $currentToken, $remaining);
    }

    private static function bindingResponse(string $deviceId, string $token, int $expiresIn): array
    {
        return [
            'platform' => 'android',
            'provider' => 'linkx',
            'device_id' => $deviceId,
            'token' => $token,
            'ws_url' => self::gatewayUrl(),
            'expires_in' => $expiresIn,
            'bound' => true,
        ];
    }

    private static function redis(): \Redis
    {
        $redis = new \Redis();
        $host = (string) (getenv('REDIS_HOST') ?: '127.0.0.1');
        $port = (int) (getenv('REDIS_PORT') ?: 6379);
        if (!$redis->connect($host, $port, 2.5)) {
            throw new \RuntimeException('Android push Redis connection failed');
        }
        $password = (string) (getenv('REDIS_PASSWORD') ?: '');
        if ($password !== '' && !$redis->auth($password)) {
            throw new \RuntimeException('Android push Redis authentication failed');
        }
        $redis->select((int) (getenv('REDIS_SELECT') ?: 0));
        return $redis;
    }

    private static function gatewayUrl(): string
    {
        $explicit = trim((string)getenv('ANDROID_PUSH_WS_URL'));
        if ($explicit !== '') return rtrim($explicit, '/');
        $origin = rtrim((string)(getenv('PUBLIC_ORIGIN') ?: 'http://localhost:5782'), '/');
        return preg_replace('/^http/', 'ws', $origin) . '/android-push/ws';
    }

    private static function base64Url(string $bytes): string
    {
        return rtrim(strtr(base64_encode($bytes), '+/', '-_'), '=');
    }
}
