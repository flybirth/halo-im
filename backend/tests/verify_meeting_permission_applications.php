<?php

declare(strict_types=1);

// Run in the actual release/container as well as the source tree:
// php tests/verify_meeting_permission_applications.php
// Loads the installed Composer autoloader and real controller/service/ORM, but
// never boots App, reads .env, creates a connection, or accesses the network.
error_reporting(error_reporting() & ~E_DEPRECATED);
$root = dirname(__DIR__);
if (!is_file($root . '/vendor/autoload.php')) {
    throw new RuntimeException('Deployment incomplete: vendor/autoload.php is missing');
}
$sourceOnly = ($argv[1] ?? '') === '--source-only';
if ($sourceOnly) {
    // Explicit local fallback for an incomplete vendor snapshot. Never use this
    // mode as the release-integrity gate: it omits Composer's required files.
    require_once $root . '/vendor/composer/ClassLoader.php';
    $loader = new Composer\Autoload\ClassLoader();
    foreach (require $root . '/vendor/composer/autoload_psr4.php' as $prefix => $paths) {
        $loader->addPsr4($prefix, $paths);
    }
    $loader->addClassMap(require $root . '/vendor/composer/autoload_classmap.php');
    $loader->register();
    require_once $root . '/vendor/symfony/polyfill-mbstring/bootstrap.php';
} else {
    require $root . '/vendor/autoload.php';
}
require_once $root . '/vendor/topthink/framework/src/helper.php';

$checks = 0;
$same = static function ($expected, $actual, string $label) use (&$checks): void {
    ++$checks;
    if ($expected !== $actual) {
        throw new RuntimeException($label . ': expected ' . var_export($expected, true)
            . ', got ' . var_export($actual, true));
    }
};

foreach ([
    'app\\controller\\MeetingController' => ['applyRecords', 'applyPermission'],
    'app\\service\\MeetingPermissionApplyService' => ['myList', 'adminList', 'submit'],
    'app\\service\\I18nService' => ['ok', 'fail'],
    'think\\facade\\Db' => [],
    'think\\db\\Query' => ['paginate'],
] as $class => $methods) {
    // Do not require service files directly: that would mask a broken release
    // manifest or Composer mapping, the cause of the October 19 HTTP 500.
    $same(true, class_exists($class), 'Runtime class autoloads: ' . $class);
    foreach ($methods as $method) {
        $same(true, method_exists($class, $method), 'Runtime method exists: ' . $class . '::' . $method);
    }
}
$routeSource = file_get_contents($root . '/route/app.php');
$same(1, preg_match("~Route::get\\(\\s*'front/api/meeting/permission/applications'\\s*,\\s*'app\\\\controller\\\\MeetingController@applyRecords'\\s*\\)~", $routeSource), 'GET applications route uses the deployed controller');

final class PermissionApplicationsMemoryQuery extends think\db\Query
{
    private array $rows;
    public array $observedPages = [];

    public function __construct(array $rows)
    {
        // Deliberately do not initialize a connection. Unexpected database
        // execution fails closed instead of reaching a real database.
        $this->rows = $rows;
        $this->pk = 'id';
    }

    private function filtered(): array
    {
        $rows = $this->rows;
        foreach (($this->options['where']['AND'] ?? []) as $condition) {
            if (!is_array($condition) || count($condition) !== 3 || $condition[1] !== '=') {
                throw new LogicException('Unsupported test condition; extend the explicit in-memory evaluator');
            }
            [$field, , $value] = $condition;
            $field = preg_replace('/^[a-z]+\./', '', $field);
            $rows = array_values(array_filter($rows, static fn(array $row): bool => ($row[$field] ?? null) === $value));
        }
        usort($rows, static fn(array $a, array $b): int => $b['id'] <=> $a['id']);
        return $rows;
    }

    public function count(string $field = '*'): int
    {
        return count($this->filtered());
    }

    public function select($data = null): think\Collection
    {
        if ($data !== null) throw new LogicException('Unexpected primary-key selection');
        $page = $this->options['page'] ?? null;
        if (!is_array($page) || count($page) !== 2) throw new LogicException('Actual ORM pagination did not select a page');
        $this->observedPages[] = $page;
        return new think\Collection(array_slice($this->filtered(), ($page[0] - 1) * $page[1], $page[1]));
    }

    public function find($data = null)
    {
        if ($data !== null) throw new LogicException('Unexpected primary-key lookup');
        return $this->filtered()[0] ?? null;
    }
}

final class PermissionApplicationsMemoryDb
{
    public array $queries = [];
    private array $users = [['id' => 101, 'user_id' => 'test-user-a'], ['id' => 202, 'user_id' => 'test-user-b']];
    private array $applications = [
        ['id' => 10, 'user_id' => 101, 'status' => 'pending', 'description' => 'a-latest'],
        ['id' => 9, 'user_id' => 202, 'status' => 'approved', 'description' => 'b-only'],
        ['id' => 8, 'user_id' => 101, 'status' => 'approved', 'description' => 'a-second'],
        ['id' => 6, 'user_id' => 101, 'status' => 'rejected', 'description' => 'a-third'],
    ];

    public function table(string $name): PermissionApplicationsMemoryQuery
    {
        if (!in_array($name, ['users', 'meeting_permission_applications'], true)) {
            throw new LogicException('Unexpected table: ' . $name);
        }
        return $this->queries[] = (new PermissionApplicationsMemoryQuery(
            $name === 'users' ? $this->users : $this->applications
        ))->table($name);
    }

    public function name(string $name): PermissionApplicationsMemoryQuery
    {
        return $this->table($name);
    }
}

final class PermissionApplicationsRequest extends think\Request
{
    public string $userId;
    public function __construct(string $userId, array $query)
    {
        $this->userId = $userId;
        $this->get = $query;
        $this->header = ['x-app-language' => 'zh-CN'];
    }
}

$db = new PermissionApplicationsMemoryDb();
$container = new think\Container();
$container->instance('think\\DbManager', $db);
$request = new PermissionApplicationsRequest('test-user-a', []);
$container->instance('think\\Request', $request);
$container->instance('think\\Cookie', new think\Cookie($request));
$container->bind('think\\App', static function () {
    throw new LogicException('This test must never construct or boot App');
});
think\Container::setInstance($container);
// A conflicting ambient page proves the supplied service page is respected.
think\Paginator::currentPageResolver(static fn(): int => 1);
think\Paginator::currentPathResolver(static fn(): string => '/front/api/meeting/permission/applications');

$result = app\service\MeetingPermissionApplyService::myList(101, 2, 1)->toArray();
$same(3, $result['total'], 'Only the current account contributes to total');
$same(2, $result['current_page'], 'Explicit page two overrides ambient request page one');
$same(1, $result['per_page'], 'Explicit page size');
$same([8], array_column($result['data'], 'id'), 'Page two contains the correct own record');
$same([101], array_values(array_unique(array_column($result['data'], 'user_id'))), 'No other-user records');

$other = app\service\MeetingPermissionApplyService::myList(202, 1, 20)->toArray();
$same([9], array_column($other['data'], 'id'), 'Other account remains isolated');
$empty = app\service\MeetingPermissionApplyService::myList(303)->toArray();
$same(0, $empty['total'], 'No application is an empty successful page');
$same([], $empty['data'], 'No application never exposes other accounts');

foreach ([[-4, 0, 1, 1], [0, -10, 1, 1], [1, 5000, 1, 50], [PHP_INT_MAX, PHP_INT_MAX, intdiv(PHP_INT_MAX, 50), 50]] as [$page, $size, $expectedPage, $expectedSize]) {
    app\service\MeetingPermissionApplyService::myList(101, $page, $size);
    $query = $db->queries[array_key_last($db->queries)];
    $same([[$expectedPage, $expectedSize]], $query->observedPages, 'User pagination clamps bounds before ORM offset calculation');
}

$admin = app\service\MeetingPermissionApplyService::adminList(['status' => 'approved'], 2, 1)->toArray();
$same(2, $admin['total'], 'Admin list retains its status filter');
$same(2, $admin['current_page'], 'Admin explicit page two');
$same([8], array_column($admin['data'], 'id'), 'Admin filtered second page');
foreach ([[0, -2, 1, 1], [1, 5000, 1, 100], [PHP_INT_MAX, PHP_INT_MAX, intdiv(PHP_INT_MAX, 100), 100]] as [$page, $size, $expectedPage, $expectedSize]) {
    app\service\MeetingPermissionApplyService::adminList([], $page, $size);
    $query = $db->queries[array_key_last($db->queries)];
    $same([[$expectedPage, $expectedSize]], $query->observedPages, 'Admin pagination keeps its existing 100-item cap');
}

$controller = new app\controller\MeetingController();
$response = $controller->applyRecords(new PermissionApplicationsRequest('test-user-a', ['page' => 2, 'page_size' => 1, 'user_id' => 'test-user-b']));
$payload = json_decode(json_encode($response->getData(), JSON_THROW_ON_ERROR), true, 512, JSON_THROW_ON_ERROR);
$same(0, $payload['code'], 'Actual controller returns a successful envelope');
$same(2, $payload['data']['current_page'], 'Controller passes page through to the service');
$same([8], array_column($payload['data']['data'], 'id'), 'Query-string user_id cannot override authenticated user scope');
$same('成功', $payload['msg'], 'Application response remains localized');
$before = count($db->queries);
$missing = $controller->applyRecords(new PermissionApplicationsRequest('missing-user', []))->getData();
$same(404, $missing['code'], 'Unknown user still rejected');
$same($before + 1, count($db->queries), 'Unknown user never queries application records');

// Sensitivity: the installed ORM really ignores the obsolete third argument.
// This control exercises only in-memory rows, not a changed production service.
$legacy = $db->table('meeting_permission_applications')->where('user_id', 101)->order('id', 'desc')->paginate(1, false, ['page' => 2])->toArray();
$same(1, $legacy['current_page'], 'Old three-argument pagination reproduces the bug');
$same([10], array_column($legacy['data'], 'id'), 'Old signature incorrectly repeats page one');

echo 'Meeting permission applications: PASS (' . $checks . ' checks; '
    . ($sourceOnly ? 'SOURCE-ONLY, deployment autoload NOT verified' : 'real deployment autoload')
    . "; actual controller/ORM, no App/DB/network)\n";
