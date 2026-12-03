<?php

namespace app\service;

use think\facade\Db;

class SystemConfigService
{
    public static function get(string $key, $default = null)
    {
        $value = Db::table('system_configs')->where('key', $key)->value('value');
        return $value === null ? $default : $value;
    }

    public static function decimal(string $key, $default = '0'): string
    {
        return self::amount(self::get($key, $default));
    }

    public static function int(string $key, int $default = 0): int
    {
        return (int)self::get($key, $default);
    }

    public static function amount($amount): string
    {
        return number_format(round((float)$amount, 8), 8, '.', '');
    }
}
