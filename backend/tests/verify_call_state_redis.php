<?php

declare(strict_types=1);

/**
 * Real Redis/Lua integration checks. Run only in the intended test container:
 * php tests/verify_call_state_redis.php --namespace=linkx-call-test-20261019-a
 * A separately staged script can use --app-root=/var/www/html. An adjacent
 * CallStateService.php is loaded before the normal service autoloader; this
 * allows testing a staged service without replacing the running application.
 *
 * Requires an EMPTY explicit namespace; never flushes Redis, queries SQL, calls
 * controllers, or sends messages. The real service receives a key-checking
 * forwarding adapter, not a Redis/Lua mock. Cleanup deletes only individually
 * verified keys under this run's exact namespace. Errors never print bootstrap
 * configuration, connection details, or exception messages.
 */

final class CallStateChecks
{
    public int $count = 0;
    public string $stage = 'arguments';

    public function same($expected, $actual, string $label): void
    {
        $this->stage = $label;
        ++$this->count;
        if ($expected !== $actual) throw new RuntimeException('Assertion failed');
    }

    public function yes(bool $condition, string $label): void
    {
        $this->same(true, $condition, $label);
    }
}

final class CallStateSyntheticFailure extends RuntimeException {}

/** Forward actual Redis commands; fail before any non-test key is submitted. */
final class CallStateScopedRedis
{
    private Redis $redis;
    private string $prefix;

    public function __construct(Redis $redis, string $prefix)
    {
        $this->redis = $redis;
        $this->prefix = $prefix;
    }

    private function key($key): void
    {
        if (!is_string($key) || strpos($key, $this->prefix) !== 0 || strlen($key) <= strlen($this->prefix)) {
            throw new LogicException('Service attempted a key outside the test namespace');
        }
    }

    public function __call(string $method, array $arguments)
    {
        $command = strtolower($method);
        if ($command === 'eval' || $command === 'evalsha') {
            $keys = $arguments[1] ?? [];
            $count = $arguments[2] ?? 0;
            if (!is_array($keys) || !is_int($count) || $count < 1 || $count > count($keys)) {
                throw new LogicException('Lua must declare its test namespace keys');
            }
            foreach (array_slice($keys, 0, $count) as $key) $this->key($key);
        } elseif (in_array($command, ['del', 'unlink', 'exists', 'mget'], true)) {
            $keys = isset($arguments[0]) && is_array($arguments[0]) ? $arguments[0] : $arguments;
            foreach ($keys as $key) $this->key($key);
        } elseif (in_array($command, [
            'get', 'set', 'setex', 'setnx', 'getdel', 'getset', 'expire', 'expireat', 'ttl', 'pttl',
            'incr', 'decr', 'hget', 'hgetall', 'hset', 'hdel', 'hexists', 'hlen',
            'zadd', 'zrange', 'zrangebyscore', 'zrem', 'zscore', 'zcard', 'zcount',
            'sadd', 'srem', 'smembers', 'scard', 'sismember', 'lpush', 'rpush', 'lrange', 'llen',
        ], true)) {
            $this->key($arguments[0] ?? null);
        } elseif ($command !== 'time') {
            // In particular: no flush*, keys, scan, select, config, rawCommand,
            // scripts supplied by the test, or transaction escape hatches.
            throw new LogicException('Redis command not allowed by integration test guard');
        }
        return $this->redis->$method(...$arguments);
    }
}

function callTestArguments(array $argv): array
{
    $options = [];
    $allowed = ['namespace', 'app-root', 'child', 'room', 'actor', 'now', 'barrier', 'run-token'];
    foreach (array_slice($argv, 1) as $argument) {
        if (!preg_match('/^--([a-z-]+)=(.+)$/D', $argument, $match)
            || !in_array($match[1], $allowed, true) || isset($options[$match[1]])) {
            throw new InvalidArgumentException('Unknown, duplicate, or malformed CLI option');
        }
        $options[$match[1]] = $match[2];
    }
    if (!preg_match('/^linkx-call-test-[a-z0-9][a-z0-9-]{0,63}$/D', $options['namespace'] ?? '')) {
        throw new InvalidArgumentException('An explicit safe test namespace is required');
    }
    if (isset($options['child'])) {
        if (!in_array($options['child'], ['accept', 'expire'], true)
            || !preg_match('/^test-race-[a-z0-9-]+$/D', $options['room'] ?? '')
            || !preg_match('/^test-[a-z0-9-]+$/D', $options['actor'] ?? '')
            || !preg_match('/^[0-9]{10}$/D', $options['now'] ?? '')
            || !preg_match('/^race-[a-z0-9-]+$/D', $options['barrier'] ?? '')
            || !preg_match('/^[a-f0-9]{32}$/D', $options['run-token'] ?? '')) {
            throw new InvalidArgumentException('Invalid internal child arguments');
        }
    } else {
        foreach (['room', 'actor', 'now', 'barrier', 'run-token'] as $internal) {
            if (isset($options[$internal])) throw new InvalidArgumentException('Internal options require child mode');
        }
    }
    return $options;
}

function callTestKeys(Redis $redis, string $prefix): array
{
    $cursor = null;
    $keys = [];
    do {
        $page = $redis->scan($cursor, $prefix . '*', 200);
        foreach ($page === false ? [] : $page as $key) {
            if (strpos($key, $prefix) !== 0 || strlen($key) <= strlen($prefix)) {
                throw new LogicException('Unexpected key during scoped cleanup');
            }
            $keys[$key] = true;
        }
    } while ((int) $cursor !== 0);
    return array_keys($keys);
}

function callTestRoom(string $suffix, ?string $caller = null, ?string $receiver = null): array
{
    return [
        'roomName' => 'test-' . $suffix,
        'callerID' => $caller ?? 'test-caller-' . $suffix,
        'userID' => $receiver ?? 'test-receiver-' . $suffix,
        'groupID' => '',
        'nickname' => 'Synthetic integration caller',
        'type' => 'c101',
    ];
}

function callTestDrain($service): array
{
    $events = [];
    $service->drainTerminals(static function (array $event) use (&$events): bool {
        $events[] = $event;
        return true;
    }, 100);
    return $events;
}

function callTestChild($service, CallStateScopedRedis $redis, array $options, string $prefix, string $serviceHash): void
{
    if (!hash_equals($options['run-token'], (string) $redis->get($prefix . 'test:owner'))) {
        throw new LogicException('Child namespace does not belong to this run');
    }
    $barrier = $prefix . 'test:' . $options['barrier'];
    $redis->incr($barrier . ':ready');
    $redis->expire($barrier . ':ready', 60);
    $deadline = microtime(true) + 15;
    while ($redis->get($barrier . ':go') !== '1') {
        if (microtime(true) >= $deadline) throw new RuntimeException('Child barrier timed out');
        usleep(10000);
    }
    if ($options['child'] === 'accept') {
        $result = $service->accept($options['room'], $options['actor']);
        $status = $result['status'] ?? '';
    } else {
        $status = $service->expire($options['room']) === null ? 'unchanged' : 'expired';
    }
    echo json_encode(['child' => $options['child'], 'status' => $status, 'service_sha256' => $serviceHash], JSON_THROW_ON_ERROR) . "\n";
}

/** Separate runtimes and sockets, released from one Redis barrier. */
function callTestRace(array $options, CallStateScopedRedis $redis, string $prefix, string $runToken, array $room, int $acceptAt, int $expireAt, int $iteration, string $serviceHash): array
{
    $barrierName = 'race-' . $iteration;
    $barrier = $prefix . 'test:' . $barrierName;
    $children = [];
    try {
        foreach (['accept' => $acceptAt, 'expire' => $expireAt] as $action => $now) {
            $command = [
                PHP_BINARY, __FILE__, '--namespace=' . $options['namespace'],
                '--app-root=' . $options['app-root'], '--child=' . $action,
                '--room=' . $room['roomName'], '--actor=' . $room['userID'],
                '--now=' . $now, '--barrier=' . $barrierName, '--run-token=' . $runToken,
            ];
            $pipes = [];
            $process = proc_open($command, [0 => ['pipe', 'r'], 1 => ['pipe', 'w'], 2 => ['pipe', 'w']], $pipes);
            if (!is_resource($process)) throw new RuntimeException('Cannot start race child');
            fclose($pipes[0]);
            stream_set_blocking($pipes[1], false);
            stream_set_blocking($pipes[2], false);
            $children[$action] = ['process' => $process, 'out' => $pipes[1], 'err' => $pipes[2], 'stdout' => '', 'stderr' => ''];
        }
        $deadline = microtime(true) + 20;
        while ((int) $redis->get($barrier . ':ready') !== 2) {
            if (microtime(true) >= $deadline) throw new RuntimeException('Children did not reach race barrier');
            foreach ($children as $child) {
                if (!proc_get_status($child['process'])['running']) throw new RuntimeException('Race child exited before barrier');
            }
            usleep(10000);
        }
        $redis->setex($barrier . ':go', 60, '1');
        $results = [];
        while (count($results) !== count($children)) {
            if (microtime(true) >= $deadline) throw new RuntimeException('Race children timed out');
            foreach ($children as $action => &$child) {
                if (isset($results[$action])) continue;
                $child['stdout'] .= stream_get_contents($child['out']);
                $child['stderr'] .= stream_get_contents($child['err']);
                $status = proc_get_status($child['process']);
                if (!$status['running']) {
                    $child['stdout'] .= stream_get_contents($child['out']);
                    $child['stderr'] .= stream_get_contents($child['err']);
                    if ($status['exitcode'] !== 0 || trim($child['stderr']) !== '') throw new RuntimeException('Race child failed');
                    $result = json_decode(trim($child['stdout']), true, 512, JSON_THROW_ON_ERROR);
                    if (($result['child'] ?? '') !== $action || !isset($result['status'])) throw new RuntimeException('Invalid child result');
                    if (($result['service_sha256'] ?? '') !== $serviceHash) throw new RuntimeException('Child loaded a different service artifact');
                    $results[$action] = $result['status'];
                }
            }
            unset($child);
            usleep(1000);
        }
        return $results;
    } finally {
        foreach ($children as $child) {
            if (proc_get_status($child['process'])['running']) proc_terminate($child['process']);
            fclose($child['out']);
            fclose($child['err']);
            proc_close($child['process']);
        }
    }
}

$checks = new CallStateChecks();
$raw = null;
$ownsNamespace = false;
$isChild = false;
$prefix = '';
$summary = ['result' => 'FAIL', 'checks' => 0, 'concurrency' => 'not_run'];
$exitCode = 1;

try {
    if (PHP_SAPI !== 'cli') throw new LogicException('CLI execution required');
    $options = callTestArguments($argv);
    $isChild = isset($options['child']);
    $prefix = $options['namespace'] . ':';
    $summary['namespace'] = $options['namespace'];
    $checks->stage = 'deployment bootstrap';
    $root = realpath($options['app-root'] ?? dirname(__DIR__));
    if ($root === false || !is_file($root . '/vendor/autoload.php')) throw new RuntimeException('Application root unavailable');
    $options['app-root'] = $root;
    error_reporting(E_ALL & ~E_DEPRECATED & ~E_USER_DEPRECATED);
    ini_set('display_errors', '0');
    require $root . '/vendor/autoload.php';
    $stagedService = __DIR__ . '/CallStateService.php';
    if (is_file($stagedService)) require_once $stagedService;
    $serviceFile = (new ReflectionClass(app\service\CallStateService::class))->getFileName();
    if (!$serviceFile || !is_file($serviceFile)) throw new RuntimeException('Loaded service source unavailable');
    $serviceHash = hash_file('sha256', $serviceFile);
    if ($serviceHash === false) throw new RuntimeException('Cannot hash loaded service artifact');
    $summary['service_file'] = $serviceFile;
    $summary['service_sha256'] = $serviceHash;
    $app = new think\App($root . DIRECTORY_SEPARATOR);
    $app->initialize();
    if (!extension_loaded('redis')) throw new RuntimeException('Actual PhpRedis extension required');
    // A new driver creates an independent nonpersistent socket; no inherited
    // handler or shared connection options are modified.
    $configuration = $app->config->get('cache.stores.redis', []);
    $configuration['persistent'] = false;
    $configuration['prefix'] = '';
    $driver = new think\cache\driver\Redis($configuration);
    unset($configuration);
    $raw = $driver->handler();
    if (!$raw instanceof Redis) throw new RuntimeException('Expected actual PhpRedis');
    $redis = new CallStateScopedRedis($raw, $prefix);
    $now = $isChild ? (int) $options['now'] : 1800000000;
    $service = new app\service\CallStateService($redis, static function () use (&$now): int { return $now; }, $options['namespace']);
    if ($isChild) {
        callTestChild($service, $redis, $options, $prefix, $serviceHash);
        $exitCode = 0;
    } else {
        $checks->same([], callTestKeys($raw, $prefix), 'explicit namespace is empty before testing');
        $runToken = bin2hex(random_bytes(16));
        $checks->yes((bool) $redis->set($prefix . 'test:owner', $runToken, ['nx', 'ex' => 600]), 'reserve namespace exclusively');
        $ownsNamespace = true;

        $room = callTestRoom('boundary');
        $checks->same('created', $service->create($room), 'create pending room');
        $created = $service->getRoom($room['roomName']);
        $checks->same($now, $created['createdAt'] ?? null, 'createdAt retains original fake time');
        $checks->same($now + 60, $created['inviteExpiresAt'] ?? null, 'deadline is creation plus 60 seconds');
        $roomTtl = $redis->ttl($prefix . 'call:room:' . $room['roomName']);
        $checks->yes($roomTtl > 1700 && $roomTtl <= 1800, 'room storage TTL is 1800 seconds independently of invite deadline');
        foreach ([$room['callerID'], $room['userID']] as $user) {
            $checks->same($room['roomName'], $service->getUser($user)['roomName'] ?? null, 'both participants point at original room');
        }
        $now += 59;
        $checks->same(null, $service->expire($room['roomName']), '59 seconds does not expire');
        $checks->same(0, $service->expireDue(), 'worker does not expire before deadline');
        $checks->same('forbidden', $service->accept($room['roomName'], 'test-outsider')['status'] ?? null, 'outsider cannot accept');
        ++$now;
        $event = $service->expire($room['roomName']);
        $checks->yes(is_array($event), 'exactly 60 seconds expires');
        foreach (['roomName', 'callerID', 'userID'] as $field) $checks->same($room[$field], $event[$field] ?? null, 'terminal preserves original ' . $field);
        $checks->same('no_reply', $event['terminalAction'] ?? null, 'expiry terminal is no_reply');
        $checks->same(0, $event['terminalRecordStatus'] ?? null, 'expiry terminal records missed status');
        $checks->same(1800000000, $event['createdAt'] ?? null, 'terminal retains original creation time');
        $checks->same([], $service->getRoom($room['roomName']), 'expired room no longer active');
        foreach ([$room['callerID'], $room['userID']] as $user) $checks->same(null, $service->getUser($user), 'expired participant released');
        $checks->same(null, $service->expire($room['roomName']), 'repeated expiry is inert');
        $checks->same(0, $service->expireDue(), 'repeated worker is inert');
        $checks->same([$room['roomName']], array_column(callTestDrain($service), 'roomName'), 'original terminal ID processed exactly once');
        $checks->same([], callTestDrain($service), 'terminal receipt prevents duplicate processing');
        $checks->same($room['roomName'], $service->terminal($room['roomName'])['roomName'] ?? null, 'processed terminal receipt retained');
        $receiptTtl = $redis->ttl($prefix . 'call:terminal:' . $room['roomName']);
        $checks->yes($receiptTtl > 604700 && $receiptTtl <= 604800, 'terminal receipt retained for seven days');
        $checks->same('conflict', $service->create($room), 'terminal receipt rejects duplicate room identity');
        $checks->same([], $service->getRoom($room['roomName']), 'duplicate create does not resurrect terminal room');

        $now = 1800000500;
        $denied = callTestRoom('authorization');
        $checks->same('created', $service->create($denied), 'create authorization scenario');
        $checks->same('forbidden', $service->accept($denied['roomName'], $denied['callerID'])['status'] ?? null, 'caller cannot accept own invitation');
        $checks->same('forbidden', $service->terminate($denied['roomName'], $denied['callerID'], 'reject')['status'] ?? null, 'only callee can reject');
        $checks->same('forbidden', $service->terminate($denied['roomName'], 'test-outsider', 'end')['status'] ?? null, 'outsider cannot terminate');
        $checks->same('active', $service->refresh($denied['roomName'], $denied['userID'])['status'] ?? null, 'pending callee can renew credentials');
        $checks->same('active', $service->refresh($denied['roomName'], $denied['callerID'])['status'] ?? null, 'pending caller can renew credentials');
        $checks->same('ringing', $service->getUser($denied['userID'])['status'] ?? null, 'credential renewal preserves ringing');
        $checks->same('calling', $service->getUser($denied['callerID'])['status'] ?? null, 'credential renewal preserves calling');
        $checks->same(1800000560, $service->getRoom($denied['roomName'])['inviteExpiresAt'] ?? null, 'credential renewal does not reset deadline');
        $now += 60;
        $checks->same('forbidden', $service->accept($denied['roomName'], 'test-outsider')['status'] ?? null, 'outsider cannot trigger overdue accept cleanup');
        $checks->same('forbidden', $service->terminate($denied['roomName'], 'test-outsider', 'end')['status'] ?? null, 'outsider cannot trigger overdue terminal cleanup');
        $checks->same($denied['roomName'], $service->getRoom($denied['roomName'])['roomName'] ?? null, 'unauthorized operations preserve room for rightful lifecycle');
        foreach ([$denied['callerID'], $denied['userID']] as $user) $checks->same($denied['roomName'], $service->getUser($user)['roomName'] ?? null, 'unauthorized operations preserve participant mapping');
        $checks->same([], callTestDrain($service), 'unauthorized operations queue no terminal');
        $checks->same('expired', $service->accept($denied['roomName'], $denied['userID'])['status'] ?? null, 'callee cannot accept after absolute deadline');
        $checks->same([$denied['roomName']], array_column(callTestDrain($service), 'roomName'), 'legitimate overdue transition terminalizes once');

        $now = 1800001000;
        $connected = callTestRoom('accepted');
        $checks->same('created', $service->create($connected), 'create accepted-call scenario');
        $now += 59;
        $checks->same('accepted', $service->accept($connected['roomName'], $connected['userID'])['status'] ?? null, 'accept at 59 seconds');
        $checks->same('already_accepted', $service->accept($connected['roomName'], $connected['userID'])['status'] ?? null, 'accept is idempotent');
        $now += 120;
        $checks->same(null, $service->expire($connected['roomName']), 'accepted call survives invite deadline');
        $checks->same(0, $service->expireDue(), 'worker leaves accepted call active');
        $checks->same('connected', $service->terminate($connected['roomName'], $connected['callerID'], 'no_reply')['status'] ?? null, 'late no_reply cannot end accepted call');
        $checks->same(1800001059, $service->getRoom($connected['roomName'])['acceptedAt'] ?? null, 'acceptedAt survives late timeout');
        $checks->same([], callTestDrain($service), 'accepted call produces no missed terminal');
        $checks->same('caller_busy', $service->create(callTestRoom('busy-caller', $connected['callerID'])) , 'busy caller cannot start another room');
        $checks->same('target_busy', $service->create(callTestRoom('busy-target', null, $connected['userID'])), 'busy receiver cannot be overwritten');
        foreach ([$connected['callerID'], $connected['userID']] as $user) $checks->same($connected['roomName'], $service->getUser($user)['roomName'] ?? null, 'busy check preserves existing mapping');
        $checks->same([], $service->getRoom('test-busy-caller'), 'busy caller creates no orphan room');
        $checks->same([], $service->getRoom('test-busy-target'), 'busy receiver creates no orphan room');

        $now = 1800001500;
        $media = callTestRoom('media-cas');
        $checks->same('created', $service->create($media), 'create media CAS scenario');
        $staleMedia = $service->getRoom($media['roomName']);
        $checks->same('accepted', $service->accept($media['roomName'], $media['userID'])['status'] ?? null, 'accept advances room revision');
        $staleMedia['mediaProvider'] = 'cn2';
        $staleMedia['cn2FallbackApproved'] = true;
        $checks->same(false, $service->saveMediaState($media['roomName'], $staleMedia), 'stale media CAS cannot overwrite concurrent acceptance');
        $checks->same($now, $service->getRoom($media['roomName'])['acceptedAt'] ?? null, 'stale media CAS preserves acceptedAt');
        $currentMedia = $service->getRoom($media['roomName']);
        $currentMedia['mediaProvider'] = 'cn2';
        $currentMedia['cn2FallbackApproved'] = true;
        $checks->same(true, $service->saveMediaState($media['roomName'], $currentMedia), 'current media CAS can update media');
        $checks->same($now, $service->getRoom($media['roomName'])['acceptedAt'] ?? null, 'valid media CAS preserves acceptedAt');
        $checks->same('ended', $service->terminate($media['roomName'], $media['callerID'], 'end')['status'] ?? null, 'member ends connected call');
        $checks->same(false, $service->saveMediaState($media['roomName'], $currentMedia), 'late media CAS cannot resurrect ended room');
        $checks->same([], $service->getRoom($media['roomName']), 'ended room remains absent after media CAS');
        foreach ([$media['callerID'], $media['userID']] as $user) $checks->same(null, $service->getUser($user), 'late media CAS does not resurrect participant mapping');
        $mediaEvents = callTestDrain($service);
        $checks->same([$media['roomName']], array_column($mediaEvents, 'roomName'), 'connected terminal ID processed once');
        $checks->same('hangup', $mediaEvents[0]['terminalAction'] ?? null, 'connected end remains hangup');
        $checks->same(4, $mediaEvents[0]['terminalRecordStatus'] ?? null, 'connected end retains completed record status');

        $now = 1800002000;
        $old = callTestRoom('old');
        $checks->same('created', $service->create($old), 'create original mapping');
        foreach ([$old['callerID'], $old['userID']] as $user) $checks->same(true, $service->clearUser($user, $old['roomName']), 'detach only matching old mapping');
        $now += 30;
        $new = callTestRoom('new', $old['callerID'], $old['userID']);
        $checks->same('created', $service->create($new), 'create replacement mapping');
        $checks->same(false, $service->clearUser($new['callerID'], $old['roomName']), 'stale clear cannot erase replacement mapping');
        $now += 30;
        $checks->yes(is_array($service->expire($old['roomName'])), 'old room can expire after mapping changed');
        foreach ([$new['callerID'], $new['userID']] as $user) $checks->same($new['roomName'], $service->getUser($user)['roomName'] ?? null, 'old expiry preserves replacement participant');
        $checks->same([$old['roomName']], array_column(callTestDrain($service), 'roomName'), 'stale expiry terminal belongs only to old room');
        $now += 30;
        $checks->same(1, $service->expireDue(), 'replacement expires on its own deadline');
        $checks->same([$new['roomName']], array_column(callTestDrain($service), 'roomName'), 'replacement terminal has its own ID');

        $now = 1800003000;
        $retry = callTestRoom('retry');
        $checks->same('created', $service->create($retry), 'create terminal retry scenario');
        $now += 60;
        $checks->same(1, $service->expireDue(), 'worker expires with neither client running');
        $attempts = 0;
        $failedCount = 0;
        try {
            $failedCount = $service->drainTerminals(static function (array $event) use (&$attempts): bool {
                ++$attempts;
                throw new CallStateSyntheticFailure('Synthetic processor failure');
            });
        } catch (CallStateSyntheticFailure $expected) {
            // Both explicit propagation and batch failure accounting retain the
            // job; neither is allowed to count this failed attempt as success.
        }
        $checks->same(0, $failedCount, 'failed callback does not acknowledge terminal');
        $checks->same(1, $attempts, 'failed callback attempted once per drain');
        $checks->same([$retry['roomName']], array_column(callTestDrain($service), 'roomName'), 'failed terminal stays queued for retry');
        $checks->same([], callTestDrain($service), 'successful retry acknowledged once');
        $checks->same(0, $service->expireDue(), 'worker cannot recreate acknowledged terminal');

        $now = 1800004000;
        $batch = [];
        for ($i = 0; $i < 3; ++$i) {
            $item = callTestRoom('no-client-' . $i);
            $checks->same('created', $service->create($item), 'create unattended batch member');
            $batch[] = $item['roomName'];
        }
        $now += 61;
        $checks->same(2, $service->expireDue(2), 'worker respects expiration batch limit');
        $checks->same(1, $service->expireDue(2), 'next worker completes unattended batch');
        $events = array_column(callTestDrain($service), 'roomName');
        sort($events);
        sort($batch);
        $checks->same($batch, $events, 'all unattended calls produce one original terminal');
        $checks->same([], callTestDrain($service), 'unattended batch does not duplicate');

        if (function_exists('proc_open')) {
            $summary['concurrency'] = 'independent_php_processes';
            $summary['races'] = 8;
            $summary['accepted_winners'] = 0;
            $summary['expired_winners'] = 0;
            for ($i = 0; $i < 8; ++$i) {
                $now = 1800010000 + $i * 100;
                $race = callTestRoom('race-' . $i);
                $checks->same('created', $service->create($race), 'create race room');
                $checks->stage = 'independent Redis connection race ' . $i;
                $result = callTestRace($options, $redis, $prefix, $runToken, $race, $now + ($i < 4 ? 60 : 59), $now + 60, $i, $serviceHash);
                $now += 60;
                $events = callTestDrain($service);
                if ($result['accept'] === 'accepted') {
                    ++$summary['accepted_winners'];
                    $checks->yes($i >= 4, 'accept cannot win at exact expiry deadline');
                    $checks->same('unchanged', $result['expire'], 'accept winner blocks expiry');
                    $checks->same([], $events, 'accept winner queues no missed terminal');
                    $checks->yes(!empty($service->getRoom($race['roomName'])['acceptedAt']), 'accept winner retains room');
                } else {
                    ++$summary['expired_winners'];
                    $checks->yes(in_array($result['accept'], ['expired', 'missing'], true), 'expiry winner prevents acceptance');
                    $checks->same([$race['roomName']], array_column($events, 'roomName'), 'competing expiry creates exactly one terminal');
                    $checks->same([], $service->getRoom($race['roomName']), 'expiry winner removes room');
                    foreach ([$race['callerID'], $race['userID']] as $user) $checks->same(null, $service->getUser($user), 'expiry winner releases both mappings');
                }
                $checks->same([], callTestDrain($service), 'race terminal cannot be processed twice');
            }
        } else {
            // Above checks exercise exact deadline and accept-before-expire
            // interleavings. Also exercise expire-before-accept explicitly.
            $summary['concurrency'] = 'PENDING_proc_open_unavailable';
            $now = 1800020000;
            $ordered = callTestRoom('ordered');
            $checks->same('created', $service->create($ordered), 'create expiry-before-accept scenario');
            $now += 60;
            $checks->yes(is_array($service->expire($ordered['roomName'])), 'expiry-first interleaving');
            $checks->yes(in_array($service->accept($ordered['roomName'], $ordered['userID'])['status'] ?? '', ['expired', 'missing'], true), 'accept after expiry rejected');
            $checks->same([$ordered['roomName']], array_column(callTestDrain($service), 'roomName'), 'expiry-first interleaving emits once');
        }
        $summary['result'] = $summary['concurrency'] === 'PENDING_proc_open_unavailable' ? 'PARTIAL' : 'PASS';
        $exitCode = $summary['result'] === 'PASS' ? 0 : 2;
    }
} catch (Throwable $error) {
    $summary['error_class'] = get_class($error);
    $summary['failed_check'] = $checks->stage;
} finally {
    if (!$isChild && $ownsNamespace && $raw instanceof Redis) {
        try {
            $keys = callTestKeys($raw, $prefix);
            $deleted = 0;
            foreach ($keys as $key) {
                // No glob is ever passed to DEL, and no non-test key is accepted.
                if (strpos($key, $prefix) !== 0) throw new LogicException('Cleanup namespace mismatch');
                $deleted += $raw->del($key);
            }
            $summary['cleanup_deleted_keys'] = $deleted;
            $summary['cleanup_remaining_keys'] = count(callTestKeys($raw, $prefix));
            if ($summary['cleanup_remaining_keys'] !== 0) throw new RuntimeException('Namespace cleanup incomplete');
        } catch (Throwable $cleanupError) {
            $summary['result'] = 'FAIL';
            $summary['cleanup_error_class'] = get_class($cleanupError);
            $exitCode = 1;
        }
    }
    if ($raw instanceof Redis) $raw->close();
}

if (!$isChild || $exitCode !== 0) {
    $summary['checks'] = $checks->count;
    echo json_encode($summary, JSON_UNESCAPED_SLASHES | JSON_THROW_ON_ERROR) . "\n";
}
exit($exitCode);
