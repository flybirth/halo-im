<?php

namespace app\service;

/**
 * Shared Android and iOS update rule. One version line covers both platforms.
 */
class ClientUpdatePolicy
{
    public static function compare(string $left, string $right): int
    {
        $a = self::parts($left);
        $b = self::parts($right);
        $length = max(count($a), count($b));
        for ($i = 0; $i < $length; $i++) {
            $av = $a[$i] ?? 0;
            $bv = $b[$i] ?? 0;
            if ($av !== $bv) return $av < $bv ? -1 : 1;
        }
        return 0;
    }

    /**
     * @return array{force_update: bool, prompt_update: bool, below: bool}
     */
    public static function decide(string $installed, string $line, bool $forceOn, bool $promptOn, bool $releaseNewer): array
    {
        $line = trim($line);
        $below = $line !== '' && self::compare(trim($installed) === '' ? '0' : $installed, $line) < 0;
        $force = $forceOn && $below;
        $prompt = $promptOn && !$force && ($releaseNewer || $below);
        return ['force_update' => $force, 'prompt_update' => $prompt, 'below' => $below];
    }

    public static function enabled(mixed $value): bool
    {
        return in_array(strtolower(trim((string)$value)), ['1', 'true', 'yes', 'on'], true);
    }

    /** @return list<int> */
    private static function parts(string $version): array
    {
        $version = trim($version);
        if ($version !== '' && ($version[0] === 'v' || $version[0] === 'V')) $version = substr($version, 1);
        if ($version === '') return [0];
        $bits = preg_split('/[.+-]/', $version) ?: [];
        $parts = [];
        foreach ($bits as $bit) {
            $parts[] = preg_match('/^(\d+)/', $bit, $match) ? (int)$match[1] : 0;
        }
        return $parts === [] ? [0] : $parts;
    }
}
