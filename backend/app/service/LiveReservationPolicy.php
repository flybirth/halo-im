<?php

namespace app\service;

/** Time rules for a live preview. A reservation never creates a live room. */
class LiveReservationPolicy
{
    public const LEAD_SECONDS = 300;
    public const HORIZON_SECONDS = 2592000;
    public const REMIND_BEFORE_SECONDS = 300;
    public const EXPIRE_AFTER_SECONDS = 1800;
    public const STARTED_NOTICE_SECONDS = 900;

    public static function title(string $raw): string
    {
        $title = trim($raw);
        $title = function_exists('mb_substr') ? mb_substr($title, 0, 120) : substr($title, 0, 120);
        return $title !== '' ? $title : 'LINKX 直播';
    }

    /** @return int Unix time of a future start. */
    public static function parseStart(string $raw, int $now): int
    {
        $raw = trim(str_replace('T', ' ', $raw));
        if (preg_match('/^\d{4}-\d{2}-\d{2} \d{2}:\d{2}$/', $raw)) $raw .= ':00';
        $start = strtotime($raw);
        if (!$start) throw new \InvalidArgumentException('live.reservation_invalid');
        if ($start < $now + self::LEAD_SECONDS || $start > $now + self::HORIZON_SECONDS) {
            throw new \InvalidArgumentException('live.reservation_invalid');
        }
        return $start;
    }

    public static function shouldRemind(int $startsAt, int $now, bool $already): bool
    {
        return !$already && $startsAt <= $now + self::REMIND_BEFORE_SECONDS && !self::shouldExpire($startsAt, $now);
    }

    /** In-app banner only near the start. The late grace stays on the list without repeating it. */
    public static function shouldShowSoon(int $startsAt, int $now): bool
    {
        return $startsAt <= $now + self::REMIND_BEFORE_SECONDS && $startsAt + self::REMIND_BEFORE_SECONDS >= $now;
    }

    public static function shouldExpire(int $startsAt, int $now): bool
    {
        return $startsAt + self::EXPIRE_AFTER_SECONDS < $now;
    }

    public static function stillAttachable(int $startsAt, int $now): bool
    {
        return !self::shouldExpire($startsAt, $now);
    }
}
