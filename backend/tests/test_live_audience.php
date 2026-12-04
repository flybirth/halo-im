<?php

require_once dirname(__DIR__) . '/app/service/LiveAudience.php';

use app\service\LiveAudience;

$checks = 0;
$same = static function ($expected, $actual, string $label) use (&$checks): void {
    ++$checks;
    if ($expected !== $actual) {
        throw new RuntimeException($label . ' expected ' . var_export($expected, true) . ' got ' . var_export($actual, true));
    }
};

$same(3, LiveAudience::shown(3, 0), 'a zero virtual number leaves the real count');
$same(128, LiveAudience::shown(3, 125), 'the displayed count is real plus virtual');
$same(125, LiveAudience::shown(0, 125), 'no real viewers still shows the virtual number');
$same(4, LiveAudience::shown(-1, 4), 'a negative real count does not reduce the virtual number');
$same(0, LiveAudience::parse(''), 'an empty setting is zero');
$same(0, LiveAudience::parse('0'), 'zero is kept');
$same(0, LiveAudience::parse(0), 'a numeric zero is kept');
$same(1000000, LiveAudience::parse('1000000'), 'one million is the top');
$same(12, LiveAudience::parse(12), 'an integer is kept');
$same(12, LiveAudience::parse(12.0), 'a whole float is kept');

$rejected = 0;
foreach (['-1', '1.5', '1e3', '010', '1000001', '+3', '十二', true, null] as $bad) {
    try {
        LiveAudience::parse($bad);
    } catch (InvalidArgumentException $e) {
        ++$rejected;
        $same('虚拟人数要填 0 到 1000000 的整数', $e->getMessage(), 'a bad virtual number is rejected');
    }
}
$same(9, $rejected, 'every bad virtual number is rejected');

$root = dirname(__DIR__);
$controller = file_get_contents($root . '/app/controller/LiveController.php');
$catalog = file_get_contents($root . '/app/service/FarmLiveCatalog.php');
$routes = file_get_contents($root . '/route/app.php');
$admin = file_get_contents($root . '/app/controller/admin/LiveController.php');
$same(true, str_contains($controller, 'LiveAudience::virtual()'), 'linkx counts add the virtual number');
$same(true, str_contains($controller, 'LiveAudience::shown'), 'linkx counts use the shared sum');
$same(true, str_contains($catalog, 'LiveAudience::shown'), 'farm counts use the shared sum');
$same(true, str_contains($routes, 'front/api/live/virtual-viewers'), 'the host can read and save the setting');
$same(true, str_contains($routes, 'admin/api/live/virtual-viewers'), 'the admin can read and save the setting');
$same(true, str_contains($admin, 'LiveAudience::save'), 'the admin save writes the same setting');
$same(true, str_contains($routes, 'admin/api/live/active'), 'the admin can list rooms that have not ended');
$same(true, str_contains($admin, "whereIn('s.status', ['starting', 'live'])"), 'the admin list keeps ended rooms out');
$same(true, str_contains($admin, 'u.username'), 'the admin list shows the login account');

echo "live audience checks {$checks}\n";
