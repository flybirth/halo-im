<?php

namespace app\service;

use think\facade\Db;
use think\facade\Log;

class PushDeviceService
{
    private const REDIS_PREFIX = 'linkx:ios-voip:';
    private const FOREGROUND_PREFIX = 'linkx:ios-foreground:';
    private const FOREGROUND_TTL = 8;
    private const TOKEN_TTL = 31536000;

    public function bind(string $userID, array $device): void
    {
        $provider = strtolower(trim((string)($device['provider'] ?? '')));
        $token = strtolower(trim((string)($device['device_token'] ?? '')));
        $now = date('Y-m-d H:i:s');
        $data = [
            'user_id' => $userID,
            'platform' => strtolower(trim((string)($device['platform'] ?? 'ios'))),
            'provider' => $provider,
            'device_token' => $token,
            'bundle_id' => trim((string)($device['bundle_id'] ?? '')),
            'environment' => strtolower(trim((string)($device['environment'] ?? 'production'))),
            'device_id' => substr(trim((string)($device['device_id'] ?? '')), 0, 128),
            'app_version' => substr(trim((string)($device['app_version'] ?? '')), 0, 32),
            'last_seen_at' => $now,
            'expires_at' => date('Y-m-d H:i:s', time() + 365 * 24 * 3600),
            'updated_at' => $now,
        ];

        $redisStored = false;
        try {
            $this->bindRedis($data);
            $redisStored = true;
        } catch (\Throwable $e) {
            Log::warning('VoIP token Redis bind failed: ' . $e->getMessage(), ['user_id' => $userID]);
        }

        try {
            $existing = Db::table('push_devices')
                ->where('provider', $provider)
                ->where('device_token', $token)
                ->find();
            if ($existing) {
                Db::table('push_devices')->where('id', (int)$existing['id'])->update($data);
                return;
            }
            $data['created_at'] = $now;
            Db::table('push_devices')->insert($data);
        } catch (\Throwable $e) {
            // A missed SQL migration must not disable iOS CallKit. Redis is
            // already a required production dependency and remains the
            // authoritative runtime token store.
            Log::warning('VoIP token database mirror unavailable: ' . $e->getMessage(), ['user_id' => $userID]);
            if (!$redisStored) throw $e;
        }
    }

    public function tokensForUsers(array $userIDs, string $provider): array
    {
        $userIDs = array_values(array_unique(array_filter(array_map('strval', $userIDs))));
        if (!$userIDs) return [];
        $devices = [];
        try {
            $devices = $this->redisTokensForUsers($userIDs, $provider);
        } catch (\Throwable $e) {
            Log::warning('VoIP token Redis lookup failed: ' . $e->getMessage());
        }
        try {
            $databaseDevices = Db::table('push_devices')
                ->whereIn('user_id', $userIDs)
                ->where('provider', $provider)
                ->where(function ($query) {
                    $query->whereNull('expires_at')->whereOr('expires_at', '>', date('Y-m-d H:i:s'));
                })
                ->select()
                ->toArray();
            $devices = array_merge($devices, $databaseDevices);
        } catch (\Throwable $e) {
            Log::warning('VoIP token database lookup unavailable: ' . $e->getMessage());
        }

        $unique = [];
        foreach ($devices as $device) {
            $token = strtolower(trim((string)($device['device_token'] ?? '')));
            if ($token === '') continue;
            $unique[strtolower((string)($device['provider'] ?? $provider)) . ':' . $token] = $device;
        }
        return array_values($unique);
    }

    public function deleteToken(string $provider, string $token): void
    {
        $token = strtolower(trim($token));
        try { $this->deleteRedisToken($provider, $token); } catch (\Throwable $e) {}
        try {
            Db::table('push_devices')
                ->where('provider', $provider)
                ->where('device_token', $token)
                ->delete();
        } catch (\Throwable $e) {}
    }

    public function unbind(string $userID, string $provider, string $token = ''): int
    {
        $deleted = 0;
        try { $deleted += $this->unbindRedis($userID, $provider, $token); } catch (\Throwable $e) {}
        try {
            $query = Db::table('push_devices')->where('user_id', $userID)->where('provider', $provider);
            if ($token !== '') $query->where('device_token', strtolower(trim($token)));
            $deleted += (int)$query->delete();
        } catch (\Throwable $e) {}
        return $deleted;
    }

    public function updateForegroundLease(string $userID, string $token, bool $active): bool
    {
        $token = strtolower(trim($token));
        if ($token === '') return false;

        $redis = $this->redis();
        $deviceID = hash('sha256', $token);
        $device = $redis->hGetAll(self::REDIS_PREFIX . 'device:' . $deviceID);
        if (!$device
            || !hash_equals((string)($device['user_id'] ?? ''), $userID)
            || strtolower((string)($device['provider'] ?? '')) !== 'apns_voip'
            || !hash_equals(strtolower((string)($device['device_token'] ?? '')), $token)) {
            return false;
        }

        $leaseKey = self::FOREGROUND_PREFIX . $deviceID;
        if ($active) {
            return (bool)$redis->setex($leaseKey, self::FOREGROUND_TTL, $userID);
        }

        $leaseUserID = (string)$redis->get($leaseKey);
        if ($leaseUserID !== '' && hash_equals($leaseUserID, $userID)) $redis->del($leaseKey);
        return true;
    }

    public function hasForegroundLease(string $userID, string $token): bool
    {
        $token = strtolower(trim($token));
        if ($token === '') return false;
        $leaseUserID = (string)$this->redis()->get(self::FOREGROUND_PREFIX . hash('sha256', $token));
        return $leaseUserID !== '' && hash_equals($leaseUserID, $userID);
    }

    private function bindRedis(array $device): void
    {
        $redis = $this->redis();
        $token = (string)$device['device_token'];
        $deviceID = hash('sha256', $token);
        $deviceKey = self::REDIS_PREFIX . 'device:' . $deviceID;
        $previousUserID = (string)$redis->hGet($deviceKey, 'user_id');
        if ($previousUserID !== '' && $previousUserID !== (string)$device['user_id']) {
            $redis->sRem(self::REDIS_PREFIX . 'user:' . $previousUserID . ':devices', $deviceID);
        }
        $redis->hMSet($deviceKey, array_map(static fn($value) => (string)($value ?? ''), $device));
        $redis->expire($deviceKey, self::TOKEN_TTL);
        $userKey = self::REDIS_PREFIX . 'user:' . $device['user_id'] . ':devices';
        $redis->sAdd($userKey, $deviceID);
        $redis->expire($userKey, self::TOKEN_TTL);
    }

    private function redisTokensForUsers(array $userIDs, string $provider): array
    {
        $redis = $this->redis();
        $devices = [];
        foreach ($userIDs as $userID) {
            $userKey = self::REDIS_PREFIX . 'user:' . $userID . ':devices';
            foreach (($redis->sMembers($userKey) ?: []) as $deviceID) {
                $deviceKey = self::REDIS_PREFIX . 'device:' . $deviceID;
                $device = $redis->hGetAll($deviceKey);
                if (!$device) {
                    $redis->sRem($userKey, $deviceID);
                    continue;
                }
                if ((string)($device['user_id'] ?? '') !== $userID) continue;
                if (strtolower((string)($device['provider'] ?? '')) !== strtolower($provider)) continue;
                $expiresAt = strtotime((string)($device['expires_at'] ?? '')) ?: 0;
                if ($expiresAt > 0 && $expiresAt <= time()) {
                    $this->deleteRedisDevice($redis, $deviceID, $device);
                    continue;
                }
                $devices[] = $device;
            }
        }
        return $devices;
    }

    private function deleteRedisToken(string $provider, string $token): void
    {
        if ($token === '') return;
        $redis = $this->redis();
        $deviceID = hash('sha256', $token);
        $device = $redis->hGetAll(self::REDIS_PREFIX . 'device:' . $deviceID);
        if (!$device || strtolower((string)($device['provider'] ?? '')) !== strtolower($provider)) return;
        $this->deleteRedisDevice($redis, $deviceID, $device);
    }

    private function unbindRedis(string $userID, string $provider, string $token): int
    {
        $redis = $this->redis();
        $userKey = self::REDIS_PREFIX . 'user:' . $userID . ':devices';
        $deleted = 0;
        foreach (($redis->sMembers($userKey) ?: []) as $deviceID) {
            $device = $redis->hGetAll(self::REDIS_PREFIX . 'device:' . $deviceID);
            if (!$device) {
                $redis->sRem($userKey, $deviceID);
                continue;
            }
            if (strtolower((string)($device['provider'] ?? '')) !== strtolower($provider)) continue;
            if ($token !== '' && !hash_equals(strtolower((string)($device['device_token'] ?? '')), strtolower(trim($token)))) continue;
            $this->deleteRedisDevice($redis, $deviceID, $device);
            $deleted++;
        }
        return $deleted;
    }

    private function deleteRedisDevice(\Redis $redis, string $deviceID, array $device): void
    {
        $userID = (string)($device['user_id'] ?? '');
        $redis->del(self::REDIS_PREFIX . 'device:' . $deviceID);
        $redis->del(self::FOREGROUND_PREFIX . $deviceID);
        if ($userID !== '') $redis->sRem(self::REDIS_PREFIX . 'user:' . $userID . ':devices', $deviceID);
    }

    private function redis(): \Redis
    {
        $redis = new \Redis();
        $host = (string)(getenv('REDIS_HOST') ?: '127.0.0.1');
        $port = (int)(getenv('REDIS_PORT') ?: 6379);
        if (!$redis->connect($host, $port, 2.5)) throw new \RuntimeException('VoIP push Redis connection failed');
        $password = (string)(getenv('REDIS_PASSWORD') ?: '');
        if ($password !== '' && !$redis->auth($password)) throw new \RuntimeException('VoIP push Redis authentication failed');
        $redis->select((int)(getenv('REDIS_SELECT') ?: 0));
        return $redis;
    }
}
