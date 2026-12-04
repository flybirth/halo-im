<?php

namespace app\service;

class OpenImPlatformService
{
    private const SUPPORTED_PLATFORM_IDS = [1, 2, 5, 8, 9];

    public static function validate($value): int
    {
        $platformId = (int)$value;
        if (!in_array($platformId, self::SUPPORTED_PLATFORM_IDS, true)) {
            throw new \InvalidArgumentException('auth.platform_invalid');
        }
        return $platformId;
    }
}

