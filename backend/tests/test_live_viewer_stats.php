<?php

require_once dirname(__DIR__) . '/app/service/LiveViewerStats.php';

use app\service\LiveViewerStats;

$checks = 0;
$same = static function ($expected, $actual, string $label) use (&$checks): void {
    ++$checks;
    if ($expected !== $actual) {
        throw new RuntimeException($label . ' expected ' . var_export($expected, true) . ' got ' . var_export($actual, true));
    }
};

$now = strtotime('2026-11-08 01:48:00');
$same(true, LiveViewerStats::isNewVisit(null, $now), 'a first arrival is a visit');
$same(true, LiveViewerStats::isNewVisit('', $now), 'a blank last seen is a visit');
$same(false, LiveViewerStats::isNewVisit(date('Y-m-d H:i:s', $now - 30), $now), 'a heartbeat inside the window stays one visit');
$same(false, LiveViewerStats::isNewVisit(date('Y-m-d H:i:s', $now - 70), $now), 'the online edge is still the same visit');
$same(true, LiveViewerStats::isNewVisit(date('Y-m-d H:i:s', $now - 71), $now), 'coming back after the window is another visit');

$root = dirname(__DIR__);
$stats = file_get_contents($root . '/app/service/LiveViewerStats.php');
$farm = file_get_contents($root . '/app/service/FarmLiveCatalog.php');
$live = file_get_contents($root . '/app/controller/LiveController.php');
$admin = file_get_contents($root . '/app/controller/admin/LiveController.php');
$routes = file_get_contents($root . '/route/app.php');
$migration = file_get_contents($root . '/database/migrations/20261108_live_viewer_visits.sql');
$same(true, str_contains($stats, 'visits + IF(last_seen_at'), 'a return after the window adds one visit');
$same(false, str_contains($farm, 'DELETE FROM live_viewers'), 'leaving the farm room keeps the person on the UV count');
$same(true, str_contains($farm, 'LiveViewerStats::record'), 'farm watch records the visit');
$same(true, str_contains($farm, 'LiveViewerStats::markLeft'), 'farm leave only steps out of the online window');
$same(true, str_contains($live, 'LiveViewerStats::record'), 'app watch records the visit');
$same(true, str_contains($admin, "'uv'"), 'the admin room list includes UV');
$same(true, str_contains($admin, "'pv'"), 'the admin room list includes PV');
$same(true, str_contains($routes, 'admin/api/live/sessions'), 'the admin can open recent rooms and their audience');
$same(true, str_contains($migration, '`visits`'), 'the viewer table stores visit counts');

echo "live viewer stats checks {$checks}\n";
