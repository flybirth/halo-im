<?php

declare(strict_types=1);

// Read-only source contract for the actual PHP image/source directory.
// Usage: php backend/tests/verify_live_runtime_contract.php [--root=/var/www/html]
// Does not bootstrap the application, load credentials, invoke controllers,
// connect to a database, or modify the inspected installation.
$root = dirname(__DIR__);
foreach (array_slice($argv ?? [], 1) as $argument) {
    if (str_starts_with($argument, '--root=')) {
        $root = substr($argument, strlen('--root='));
    } else {
        fwrite(STDERR, "Unsupported argument; only --root is accepted.\n");
        exit(2);
    }
}
$root = realpath($root);
if ($root === false || !is_dir($root)) {
    echo json_encode(['status' => 'FAIL', 'reason' => 'Source root does not exist']) . "\n";
    exit(2);
}

$routes = [
    'GET front/api/live/list' => 'list',
    'GET front/api/live/access' => 'access',
    'POST front/api/live/permission/apply' => 'apply',
    'GET front/api/live/permission/applications' => 'applications',
    'POST front/api/live/start' => 'start',
    'POST front/api/live/ready' => 'ready',
    'POST front/api/live/stop' => 'stop',
    'POST front/api/live/heartbeat' => 'heartbeat',
    'GET front/api/live/status' => 'status',
    'POST front/api/live/join' => 'join',
    'GET front/api/live/interaction' => 'interactionState',
    'POST front/api/live/interaction' => 'interaction',
    'POST front/api/live/cohost/heartbeat' => 'cohostHeartbeat',
    'POST front/api/live/cohost/leave' => 'cohostLeave',
    'GET front/api/live/chat' => 'chat',
    'POST front/api/live/chat/send' => 'chatSend',
    'POST front/api/live/realtime/authorize' => 'realtimeAuthorize',
];
$required = [
    'route/app.php' => [],
    'app/controller/LiveController.php' => array_values($routes),
    'app/service/LiveInteractionService.php' => ['expireStaleHosts', 'touchHost', 'stopByCreator', 'state', 'act'],
    'app/service/RealtimeEventService.php' => ['publish', 'publishLive'],
    'app/service/TencentRtcService.php' => ['isAvailable', 'credentials', 'publicIdentity'],
];

// Parse PHP tokens rather than matching comments containing method names.
$publicMethods = static function (string $source): array {
    $tokens = token_get_all($source);
    $methods = [];
    $public = false;
    foreach ($tokens as $index => $token) {
        if (!is_array($token)) {
            if ($token === ';' || $token === '{' || $token === '}') $public = false;
            continue;
        }
        if (in_array($token[0], [T_PUBLIC, T_PROTECTED, T_PRIVATE], true)) {
            $public = $token[0] === T_PUBLIC;
        } elseif ($token[0] === T_FUNCTION) {
            if ($public) {
                for ($next = $index + 1; $next < count($tokens); ++$next) {
                    $candidate = $tokens[$next];
                    if (is_array($candidate) && $candidate[0] === T_WHITESPACE) continue;
                    if ($candidate === '&') continue;
                    // PHP allows reserved words such as list as method names;
                    // token_get_all can retain their keyword token (T_LIST).
                    if (is_array($candidate) && preg_match('/^[A-Za-z_][A-Za-z_0-9]*$/D', $candidate[1])) $methods[] = $candidate[1];
                    break;
                }
            }
            $public = false;
        }
    }
    return $methods;
};

$report = [
    'status' => 'PASS',
    'scope' => 'deployed_source_contract_only',
    'database_access' => false,
    'controller_execution' => false,
    'writes' => false,
    'files' => [],
    'route_failures' => [],
];
$sources = [];
foreach ($required as $relative => $methods) {
    $path = $root . DIRECTORY_SEPARATOR . str_replace('/', DIRECTORY_SEPARATOR, $relative);
    $exists = is_file($path) && is_readable($path);
    $source = $exists ? file_get_contents($path) : false;
    $actual = $source === false ? [] : $publicMethods($source);
    $missing = array_values(array_diff($methods, $actual));
    $report['files'][$relative] = [
        'exists' => $source !== false,
        'sha256' => $source === false ? null : hash('sha256', $source),
        'missing_public_methods' => $missing,
    ];
    if ($source === false || $missing !== []) $report['status'] = 'FAIL';
    $sources[$relative] = $source === false ? '' : $source;
}

// Inspect the exact literal HTTP method + full path + controller target.
// Never include/eval the route file (it can register services and credentials).
$pattern = <<<'REGEX'
~^[\t ]*Route::(?<method>get|post)\(\s*'(?<path>front/api/live/[^']+)'\s*,\s*'(?<target>[^']+)'\s*\)(?:\s*->completeMatch\(\s*(?:true|false)\s*\))?\s*;~m
REGEX;
preg_match_all($pattern, $sources['route/app.php'], $matches, PREG_SET_ORDER);
$actualRoutes = [];
foreach ($matches as $match) {
    $key = strtoupper($match['method']) . ' ' . $match['path'];
    $actualRoutes[$key][] = $match['target'];
}
foreach ($routes as $key => $handler) {
    $expected = 'app\\controller\\LiveController@' . $handler;
    $actual = $actualRoutes[$key] ?? [];
    if ($actual !== [$expected]) {
        $report['status'] = 'FAIL';
        $report['route_failures'][] = ['route' => $key, 'reason' => count($actual) === 0 ? 'missing' : 'duplicate_or_wrong_target'];
    }
}
$report['routes_checked'] = count($routes);
echo json_encode($report, JSON_PRETTY_PRINT | JSON_UNESCAPED_SLASHES) . "\n";
exit($report['status'] === 'PASS' ? 0 : 1);
