<?php

require_once dirname(__DIR__) . '/app/service/LiveReservationPolicy.php';

use app\service\LiveReservationPolicy as Policy;

$checks = 0;
$same = static function ($expected, $actual, string $label) use (&$checks): void {
    ++$checks;
    if ($expected !== $actual) {
        throw new RuntimeException($label . ' expected ' . var_export($expected, true) . ' got ' . var_export($actual, true));
    }
};
$now = strtotime('2026-10-29 12:00:00');
$same('LINKX 直播', Policy::title('  '), 'blank title uses the live default');
$same('晚间场', Policy::title(' 晚间场 '), 'title is trimmed');
$start = Policy::parseStart('2026-10-29 12:10:00', $now);
$same($now + 600, $start, 'a start ten minutes ahead is accepted');
$start = Policy::parseStart('2026-10-29T18:00', $now);
$same(strtotime('2026-10-29 18:00:00'), $start, 'datetime-local values are accepted');
foreach (['2026-10-29 12:04:00', '2026-12-29 12:00:00', 'not-a-date'] as $raw) {
    $failed = false;
    try { Policy::parseStart($raw, $now); } catch (InvalidArgumentException $e) { $failed = $e->getMessage() === 'live.reservation_invalid'; }
    $same(true, $failed, $raw . ' is rejected');
}
$soon = $now + 300;
$same(true, Policy::shouldRemind($soon, $now, false), 'five minutes ahead is the reminder window');
$same(false, Policy::shouldRemind($soon, $now, true), 'a reminder is sent once');
$same(false, Policy::shouldRemind($now + 301, $now, false), 'earlier than five minutes stays quiet');
$same(false, Policy::shouldExpire($now - 1800, $now), 'thirty minutes late can still be opened');
$same(true, Policy::shouldExpire($now - 1801, $now), 'later than thirty minutes expires');
$same(true, Policy::stillAttachable($now + 86400, $now), 'an early start still attaches the preview');
$same(true, Policy::shouldShowSoon($now + 120, $now), 'two minutes ahead is shown as soon');
$same(false, Policy::shouldShowSoon($now - 600, $now), 'ten minutes late stays on the list without a soon banner');
echo "live reservation policy checks {$checks}\n";
