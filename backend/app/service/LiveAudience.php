<?php

namespace app\service;

use think\facade\Db;

/** One virtual viewer number added to every displayed live audience count. */
class LiveAudience
{
    public const KEY = 'live_virtual_viewers';
    public const MAX = 1000000;

    public static function shown(int $real, int $virtual): int
    {
        if ($real < 0) $real = 0;
        if ($virtual < 0) $virtual = 0;
        return $real + $virtual;
    }

    /** Empty becomes 0. Anything else must be an integer from 0 through MAX. */
    public static function parse($value): int
    {
        if (is_int($value)) {
            $n = $value;
        } elseif (is_float($value)) {
            if (!is_finite($value) || floor($value) !== $value) {
                throw new \InvalidArgumentException('虚拟人数要填 0 到 1000000 的整数');
            }
            $n = (int)$value;
        } elseif (is_string($value)) {
            $text = trim($value);
            if ($text === '') return 0;
            if (!preg_match('/^(?:0|[1-9]\d{0,5}|1000000)$/', $text)) {
                throw new \InvalidArgumentException('虚拟人数要填 0 到 1000000 的整数');
            }
            return (int)$text;
        } else {
            throw new \InvalidArgumentException('虚拟人数要填 0 到 1000000 的整数');
        }
        if ($n < 0 || $n > self::MAX) {
            throw new \InvalidArgumentException('虚拟人数要填 0 到 1000000 的整数');
        }
        return $n;
    }

    public static function virtual(): int
    {
        try {
            $value = Db::table('system_configs')->where('key', self::KEY)->value('value');
        } catch (\Throwable $e) {
            return 0;
        }
        if ($value === null || $value === '') return 0;
        try {
            return self::parse($value);
        } catch (\InvalidArgumentException $e) {
            return 0;
        }
    }

    public static function save($value): int
    {
        $n = self::parse($value);
        $stored = (string)$n;
        $remark = '直播虚拟观看人数';
        $exists = Db::table('system_configs')->where('key', self::KEY)->find();
        if ($exists) {
            Db::table('system_configs')->where('key', self::KEY)->update(['value' => $stored, 'remark' => $remark]);
        } else {
            Db::table('system_configs')->insert(['key' => self::KEY, 'value' => $stored, 'remark' => $remark]);
        }
        return $n;
    }
}
