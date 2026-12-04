<?php

namespace app\service;

final class MineAdmission
{
    private const FILLED_TTL = 60;
    private static ?\Redis $connection = null;
    private static bool $unavailable = false;

    private static function redis(): ?\Redis
    {
        if (self::$unavailable) return null;
        if (self::$connection) return self::$connection;
        try {
            $redis = new \Redis();
            if (!$redis->connect(getenv('REDIS_HOST') ?: '127.0.0.1', (int)(getenv('REDIS_PORT') ?: 6379), 0.3, null, 0, 0.5)) {
                throw new \RedisException('Redis unavailable');
            }
            $password = getenv('REDIS_PASSWORD');
            if ($password && !$redis->auth($password)) throw new \RedisException('Redis authentication failed');
            if (!$redis->select((int)(getenv('REDIS_SELECT') ?: 0))) throw new \RedisException('Redis database unavailable');
            return self::$connection = $redis;
        } catch (\RedisException) {
            self::$unavailable = true;
            return null;
        }
    }

    public static function filledGroup(string $id): ?string
    {
        try {
            $group = self::redis()?->get('im-hb:mines:filled:' . $id);
            return is_string($group) && $group !== '' ? $group : null;
        } catch (\RedisException) {
            self::$unavailable = true;
            return null;
        }
    }

    public static function rememberFilled(string $id, string $group): void
    {
        try {
            self::redis()?->set('im-hb:mines:filled:' . $id, $group, ['nx', 'ex' => self::FILLED_TTL]);
        } catch (\RedisException) {
            self::$unavailable = true;
        }
    }

    public static function run(string $id, callable $settle): array
    {
        $key = 'im-hb:mines:claim:' . $id;
        $token = bin2hex(random_bytes(16));
        $redis = self::redis();
        if (!$redis) return self::limited($settle);
        try {
            $locked = $redis->set($key, $token, ['nx', 'px' => 5000]);
        } catch (\RedisException) {
            self::$unavailable = true;
            return self::limited($settle);
        }
        if (!$locked) throw new \DomainException('抢包处理中，请稍后重试', 429);
        try {
            return $settle();
        } finally {
            try {
                $redis->eval("if redis.call('get',KEYS[1])==ARGV[1] then return redis.call('del',KEYS[1]) end", [$key, $token], 1);
            } catch (\RedisException) {
                // The lease expires independently of the request.
            }
        }
    }

    private static function limited(callable $settle): array
    {
        $start = random_int(0, 7);
        for ($i = 0; $i < 8; $i++) {
            $file = fopen(sys_get_temp_dir() . '/im-hb-mines-' . (($start + $i) % 8) . '.lock', 'c');
            if (!$file) continue;
            try {
                if (flock($file, LOCK_EX | LOCK_NB)) return $settle();
            } finally {
                fclose($file);
            }
        }
        throw new \DomainException('抢包处理中，请稍后重试', 429);
    }
}
