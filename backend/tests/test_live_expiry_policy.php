<?php
declare(strict_types=1);

require_once dirname(__DIR__) . '/app/service/LiveExpiryPolicy.php';
use app\service\LiveExpiryPolicy as Policy;

$checks = 0;
function same($expected, $actual, string $label): void {
    global $checks;
    ++$checks;
    if ($expected !== $actual) throw new RuntimeException($label);
}
try {
    $now = 1800000000;
    $base = ['id' => 5, 'stream_id' => 'live_00000000000000000005', 'status' => 'live',
        'host_last_seen_at' => date('Y-m-d H:i:s', $now - 181), 'started_at' => date('Y-m-d H:i:s', $now - 300),
        'created_at' => date('Y-m-d H:i:s', $now - 400)];
    $previous = ['fingerprint' => Policy::fingerprint($base), 'state' => 'inactive', 'first_inactive_at' => $now - 30];
    same(true, Policy::stale($base, $now), 'stale host');
    same(false, Policy::stale(array_replace($base, ['host_last_seen_at' => date('Y-m-d H:i:s', $now - 180)]), $now), 'timeout boundary grace');
    same(false, Policy::stale(array_replace($base, ['status' => 'stopped']), $now), 'stopped cannot expire again');
    same(false, Policy::stale(array_replace($base, ['host_last_seen_at' => 'bad timestamp']), $now), 'invalid time fail closed');
    same(false, Policy::stale(['status' => 'live'], $now), 'missing times fail closed');
    same(false, Policy::stale(['status' => 'starting', 'created_at' => date('Y-m-d H:i:s', $now - 10)], $now), 'starting grace without heartbeat');
    same(true, Policy::stale(['status' => 'starting', 'created_at' => date('Y-m-d H:i:s', $now - 181)], $now), 'old starting timestamp fallback');
    same('active', Policy::decision($base, 'active', $previous, $now), 'cloud active preserves host');
    foreach (['unknown', '', 'timeout', 'error'] as $state) same('unknown', Policy::decision($base, $state, $previous, $now), 'cloud uncertainty preserves host');
    same('observe', Policy::decision($base, 'inactive', null, $now), 'first inactive observation cannot stop');
    same('observe', Policy::decision($base, 'inactive', array_replace($previous, ['first_inactive_at' => $now - 29]), $now), 'second observation too soon');
    same('expire', Policy::decision($base, 'inactive', $previous, $now), 'confirmed inactive');
    same('expire', Policy::decision($base, 'forbid', $previous, $now), 'confirmed unavailable stream');
    same('observe', Policy::decision($base, 'inactive', array_replace($previous, ['first_inactive_at' => $now - 601]), $now), 'outdated evidence starts over');
    same('observe', Policy::decision($base, 'inactive', array_replace($previous, ['first_inactive_at' => $now + 1]), $now), 'future evidence starts over');
    same('observe', Policy::decision($base, 'inactive', array_replace($previous, ['state' => 'unknown']), $now), 'unknown not confirmation');
    $reconnected = array_replace($base, ['host_last_seen_at' => date('Y-m-d H:i:s', $now)]);
    same('fresh', Policy::decision($reconnected, 'inactive', $previous, $now), 'heartbeat recovery wins');
    same('observe', Policy::decision(array_replace($base, ['host_last_seen_at' => date('Y-m-d H:i:s', $now - 185)]), 'inactive', $previous, $now), 'changed heartbeat invalidates evidence');
    $controller = file_get_contents(dirname(__DIR__) . '/app/controller/LiveController.php');
    same(false, str_contains($controller, 'expireStaleHosts('), 'page visits must not expire broadcasts');
    $interaction = file_get_contents(dirname(__DIR__) . '/app/service/LiveInteractionService.php');
    $stateMethod = substr($interaction, strpos($interaction, 'public static function state('), strpos($interaction, 'public static function act(') - strpos($interaction, 'public static function state('));
    same(false, str_contains($stateMethod, "'host_last_seen_at' =>"), 'reading host state is not a publishing heartbeat');
    same(true, str_contains(file_get_contents(dirname(__DIR__) . '/config/console.php'), "'live:expire' =>"), 'independent worker command registered');
    same(true, str_contains($controller, 'function touchViewer'), 'audience presence is recorded in the app');
    same(true, str_contains($controller, 'function viewerCount'), 'host reads an in-app audience count');
    same(false, str_contains($controller, 'DescribeLiveStreamOnline'), 'audience count is not a cloud online-list call');
    same(true, str_contains(file_get_contents(dirname(__DIR__) . '/database/migrations/20261022_live_viewers.sql'), 'live_viewers'), 'viewer table migration exists');
    echo json_encode(['status' => 'PASS', 'checks' => $checks, 'cloud_requests' => false, 'database_access' => false]) . "\n";
} catch (Throwable $error) {
    echo json_encode(['status' => 'FAIL', 'checks' => $checks, 'check' => $error->getMessage()]) . "\n";
    exit(1);
}
