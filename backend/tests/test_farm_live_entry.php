<?php

require_once dirname(__DIR__) . '/app/service/FarmLiveEntryService.php';

use app\service\FarmLiveEntryService as Gate;

$checks = 0;
$same = static function ($expected, $actual, string $label) use (&$checks): void {
    ++$checks;
    if ($expected !== $actual) {
        throw new RuntimeException($label . ' expected ' . var_export($expected, true) . ' got ' . var_export($actual, true));
    }
};
$now = strtotime('2026-10-29 12:00:00');
$scheduled = ['title' => '晚间场', 'starts_at' => '2026-10-29 20:00:00', 'created_at' => '2026-10-29 11:00:00'];
$open = Gate::decide(null, $scheduled, $now);
$same(true, $open['active'], 'a preview opens the farm entrance');
$same('晚间场', $open['title'], 'the preview title is kept');
$same('10月29日 20:00 开播', $open['subtitle'], 'the start time is only a caption');
$same('2026-10-29 11:00:00', $open['displayStart'], 'the entrance shows from the moment it was reserved');
$same('2026-10-29 20:00:00', $open['liveStart'], 'the countdown uses the preview start');
$same(false, array_key_exists('displayEnd', $open), 'there is no clock end');
$live = ['title' => '正在这场', 'starts_at' => '2026-10-29 11:30:00', 'created_at' => '2026-10-29 09:00:00'];
$onAir = Gate::decide($live, $scheduled, $now);
$same('正在这场', $onAir['title'], 'a live picture wins over a later preview');
$same('2026-10-29 11:30:00', $onAir['liveStart'], 'a broadcast that has reached its start keeps that time');
$early = Gate::decide(['title' => '提前开了', 'starts_at' => '2026-10-30 19:00:00', 'created_at' => '2026-10-29 09:00:00'], $scheduled, $now);
$same('2026-10-29 12:00:00', $early['liveStart'], 'an early broadcast is already on');
$same(false, Gate::decide(null, null, $now)['active'], 'no preview keeps the entrance off');
$late = ['title' => '过点场', 'starts_at' => '2026-10-29 11:00:00', 'created_at' => '2026-10-29 09:00:00'];
$waiting = Gate::decide(null, $late, $now);
$same(true, $waiting['active'], 'the entrance stays after the reserved time until the live ends');
$same('2026-10-29 11:00:00', $waiting['liveStart'], 'a late host keeps the reserved start');
$blank = Gate::decide(null, ['title' => '  ', 'starts_at' => '2026-10-29 20:00:00', 'created_at' => '2026-10-29 18:00:00'], $now);
$same('RST直播', $blank['title'], 'a blank title uses the farm label');
$same('2026-10-29 12:00:00', $blank['displayStart'], 'a future create time still shows the entrance now');
$long = Gate::decide(null, ['title' => str_repeat('场', 80), 'starts_at' => '2026-10-29 20:00:00', 'created_at' => '2026-10-29 11:00:00'], $now);
$length = function_exists('mb_strlen') ? mb_strlen($long['title']) : preg_match_all('/./u', $long['title']);
$same(64, $length, 'a long title fits the farm column');
$source = file_get_contents(dirname(__DIR__) . '/app/service/FarmLiveEntryService.php');
$same(true, str_contains($source, "where('r.push_farm', 1)"), 'a live preview reaches the farm only when the host checked it');
$same(true, str_contains($source, "where('push_farm', 1)"), 'a scheduled preview reaches the farm only when the host checked it');
$same(false, str_contains($source, 'EXPIRE_AFTER_SECONDS'), 'the farm entrance stays after the reserved time');
$same(true, str_contains($source, "where('push_farm', 1)->where('status', 'live')"), 'a checked broadcast opens the farm without a preview');
$reservation = file_get_contents(dirname(__DIR__) . '/app/service/LiveReservationService.php');
$same(true, str_contains($reservation, 'function setPushFarm'), 'a saved preview can change the farm flag');
$same(true, str_contains($reservation, "'push_farm'"), 'the preview payload tells the computer whether farm push is on');
echo "farm live entry checks {$checks}\n";
