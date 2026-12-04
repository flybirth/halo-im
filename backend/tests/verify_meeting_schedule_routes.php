<?php

declare(strict_types=1);

// Run: php backend/tests/verify_meeting_schedule_routes.php
// Exercise the installed ThinkPHP matcher without booting App, loading .env,
// invoking middleware/controllers, opening a database, or accessing the network.
$root = dirname(__DIR__);
$framework = $root . '/vendor/topthink/framework/src/think/';
$reporting = error_reporting();
try {
    // The installed framework predates PHP 8.4's implicit-nullable deprecations.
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

final class MeetingRouteTestRequest extends think\Request
{
    public function __construct(string $path, string $method)
    {
        $this->url = '/' . $path;
        $this->method = $method;
    }
}

final class MeetingRouteTestDispatch extends think\route\Dispatch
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

final class MeetingRouteTestRule extends think\route\RuleItem
{
    // Keep the real parent check/checkRule/checkMatch implementation. Only
    // replace the final controller-dispatch step, after a successful match.
    public function parseRule(
        think\Request $request,
        string $rule,
        $route,
        string $url,
        array $option = [],
        array $matches = []
    ): think\route\Dispatch {
        return new MeetingRouteTestDispatch($request, $this, $route, $matches);
    }
}

$source = file_get_contents($root . '/route/app.php');
if ($source === false) {
    throw new RuntimeException('Cannot read the actual route definitions');
}

// Read only these literal declarations; never eval/include the application
// route file. Fail closed if their syntax changes instead of silently testing
// hard-coded replacement routes that no longer represent app.php.
$pattern = <<<'REGEX'
~^[\t ]*Route::post\(\s*'(?<path>front/api/meeting/schedule(?:/(?:update|cancel))?)'\s*,\s*'(?<target>[^']+)'\s*\)(?<options>[^;]*);~m
REGEX;
preg_match_all($pattern, $source, $matches, PREG_SET_ORDER);
$expected = [
    'front/api/meeting/schedule' => 'app\\controller\\MeetingController@schedule',
    'front/api/meeting/schedule/update' => 'app\\controller\\MeetingController@scheduleUpdate',
    'front/api/meeting/schedule/cancel' => 'app\\controller\\MeetingController@scheduleCancel',
];
$definitions = [];
foreach ($matches as $match) {
    $path = $match['path'];
    if (isset($definitions[$path])) {
        throw new RuntimeException('Duplicate meeting route: ' . $path);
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
    throw new RuntimeException('Expected exactly three literal POST schedule routes');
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
    // Route's constructor boots application services. The real router defaults
    // and RuleName are sufficient for these isolated literal route registrations.
    $router = (new ReflectionClass(think\Route::class))->newInstanceWithoutConstructor();
    $names = new ReflectionProperty(think\Route::class, 'ruleName');
    $names->setAccessible(true);
    $names->setValue($router, new think\route\RuleName());
    $group = new think\route\RuleGroup($router);
    foreach ($routes as $path => $definition) {
        $item = new MeetingRouteTestRule($router, $group, null, $path, $definition['target'], 'POST');
        if (!$removeCompleteMatch && $definition['complete'] !== null) {
            $item->completeMatch($definition['complete']);
        }
        $group->addRuleItem($item);
    }
    return $group;
};
$resolve = static function (think\route\RuleGroup $group, string $path, string $method = 'POST'): ?string {
    // Use the framework's actual declaration-order traversal and literal matcher,
    // with its default non-complete global behavior. Per-route settings must win.
    $dispatch = $group->check(new MeetingRouteTestRequest($path, $method), $path, false);
    if ($dispatch === false) {
        return null;
    }
    if (!$dispatch instanceof MeetingRouteTestDispatch) {
        throw new RuntimeException('Unexpected executable dispatch');
    }
    return $dispatch->target();
};

$group = $buildGroup($definitions);
foreach ($expected as $path => $target) {
    $assertSame($target, $resolve($group, $path), 'Correct POST handler for ' . $path);
    $assertSame(null, $resolve($group, $path, 'GET'), 'No GET fallback for ' . $path);
    foreach (['/future', '/extra/segment', '/future/cancel', '-extra'] as $suffix) {
        $assertSame(null, $resolve($group, $path . $suffix), 'Do not consume future suffix ' . $path . $suffix);
    }
}

// Sensitivity control: prove this harness observes the original failure, not
// merely source-string presence. This mutation affects in-memory test routes only.
$legacyOrder = [];
foreach ($expected as $path => $target) {
    $legacyOrder[$path] = $definitions[$path];
}
$legacyGroup = $buildGroup($legacyOrder, true);
foreach (['update', 'cancel'] as $action) {
    $assertSame(
        $expected['front/api/meeting/schedule'],
        $resolve($legacyGroup, 'front/api/meeting/schedule/' . $action),
        'Without completeMatch, the original prefix-shadowing bug must reproduce'
    );
}

echo 'Meeting schedule route contract: PASS (' . $checks . " checks; no App/DB/controller execution)\n";
