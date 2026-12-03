<?php

declare(strict_types=1);

// Run: php backend/tests/verify_live_reservation_routes.php
// Exercise the installed ThinkPHP matcher without booting App, loading .env,
// invoking middleware/controllers, opening a database, or accessing the network.
$root = dirname(__DIR__);
$framework = $root . '/vendor/topthink/framework/src/think/';
$reporting = error_reporting();
try {
    error_reporting($reporting & ~E_DEPRECATED);
    foreach ([
        'Request.php', 'Route.php', 'route/Rule.php', 'route/RuleName.php',
        'route/RuleGroup.php', 'route/RuleItem.php', 'route/Dispatch.php',
    ] as $file) {
        require_once $framework . $file;
    }
} finally {
    error_reporting($reporting);
}

final class LiveReservationRouteTestRequest extends think\Request
{
    public function __construct(string $path, string $method)
    {
        $this->url = '/' . $path;
        $this->method = $method;
    }
}

final class LiveReservationRouteTestDispatch extends think\route\Dispatch
{
    public function target(): string
    {
        return (string) $this->dispatch;
    }

    public function exec()
    {
        throw new LogicException('This test must never invoke a controller');
    }
}

final class LiveReservationRouteTestRule extends think\route\RuleItem
{
    public function parseRule(
        think\Request $request,
        string $rule,
        $route,
        string $url,
        array $option = [],
        array $matches = []
    ): think\route\Dispatch {
        return new LiveReservationRouteTestDispatch($request, $this, $route, $matches);
    }
}

$source = file_get_contents($root . '/route/app.php');
if ($source === false) {
    throw new RuntimeException('Cannot read the actual route definitions');
}

$pattern = <<<'REGEX'
~^[\t ]*Route::post\(\s*'(?<path>front/api/live/reservations(?:/(?:cancel|subscribe|unsubscribe|push-farm))?)'\s*,\s*'(?<target>[^']+)'\s*\)(?<options>[^;]*);~m
REGEX;
preg_match_all($pattern, $source, $matches, PREG_SET_ORDER);
$expected = [
    'front/api/live/reservations' => 'app\\controller\\LiveController@reservationCreate',
    'front/api/live/reservations/cancel' => 'app\\controller\\LiveController@reservationCancel',
    'front/api/live/reservations/subscribe' => 'app\\controller\\LiveController@reservationSubscribe',
    'front/api/live/reservations/unsubscribe' => 'app\\controller\\LiveController@reservationUnsubscribe',
    'front/api/live/reservations/push-farm' => 'app\\controller\\LiveController@reservationPushFarm',
];
$definitions = [];
foreach ($matches as $match) {
    $path = $match['path'];
    if (isset($definitions[$path])) {
        throw new RuntimeException('Duplicate live reservation route: ' . $path);
    }
    $options = trim($match['options']);
    $complete = null;
    if ($options !== '') {
        if (!preg_match('/^->completeMatch\(\s*(true|false)\s*\)$/', $options, $flag)) {
            throw new RuntimeException('Unsupported route options; update this test: ' . $path);
        }
        $complete = $flag[1] === 'true';
    }
    $definitions[$path] = ['target' => $match['target'], 'complete' => $complete];
}
if (count($definitions) !== count($expected)) {
    throw new RuntimeException('Expected exactly five literal POST reservation routes');
}

$checks = 0;
$assertSame = static function ($expectedValue, $actual, string $description) use (&$checks): void {
    ++$checks;
    if ($expectedValue !== $actual) {
        throw new RuntimeException($description . ': expected ' . var_export($expectedValue, true)
            . ', got ' . var_export($actual, true));
    }
};

$buildGroup = static function (array $routes, bool $removeCompleteMatch = false): think\route\RuleGroup {
    $router = (new ReflectionClass(think\Route::class))->newInstanceWithoutConstructor();
    $names = new ReflectionProperty(think\Route::class, 'ruleName');
    $names->setAccessible(true);
    $names->setValue($router, new think\route\RuleName());
    $group = new think\route\RuleGroup($router);
    foreach ($routes as $path => $definition) {
        $item = new LiveReservationRouteTestRule($router, $group, null, $path, $definition['target'], 'POST');
        if (!$removeCompleteMatch && $definition['complete'] !== null) {
            $item->completeMatch($definition['complete']);
        }
        $group->addRuleItem($item);
    }
    return $group;
};
$resolve = static function (think\route\RuleGroup $group, string $path, string $method = 'POST'): ?string {
    $dispatch = $group->check(new LiveReservationRouteTestRequest($path, $method), $path, false);
    if ($dispatch === false) {
        return null;
    }
    if (!$dispatch instanceof LiveReservationRouteTestDispatch) {
        throw new RuntimeException('Unexpected executable dispatch');
    }
    return $dispatch->target();
};

$group = $buildGroup($definitions);
foreach ($expected as $path => $target) {
    $assertSame(true, $definitions[$path]['complete'], 'Exact match required for ' . $path);
    $assertSame($target, $resolve($group, $path), 'Correct POST handler for ' . $path);
    $assertSame(null, $resolve($group, $path, 'GET'), 'No GET fallback for ' . $path);
    foreach (['/future', '/extra/segment', '/future/cancel', '-extra'] as $suffix) {
        $assertSame(null, $resolve($group, $path . $suffix), 'Do not consume future suffix ' . $path . $suffix);
    }
}

$legacyGroup = $buildGroup($definitions, true);
foreach (['cancel', 'subscribe', 'unsubscribe', 'push-farm'] as $action) {
    $assertSame(
        $expected['front/api/live/reservations'],
        $resolve($legacyGroup, 'front/api/live/reservations/' . $action),
        'Without completeMatch, the original prefix-shadowing bug must reproduce'
    );
}

echo 'Live reservation route contract: PASS (' . $checks . " checks; no App/DB/controller execution)\n";
