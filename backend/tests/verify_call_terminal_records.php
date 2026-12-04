<?php

declare(strict_types=1);

use think\facade\Db;

/**
 * Actual MySQL integration test; explicitly authorize the synthetic writes:
 * php verify_call_terminal_records.php --app-root=/var/www/html --namespace=linkx-call-test-unique-run
 *
 * An adjacent CallController.php overrides the deployment's controller through
 * normal PHP loading. Reflection bypasses its constructor; ONLY the two record
 * persistence methods are invoked, never applyCallTerminal or any SDK helper.
 * The five exact room names must initially be empty, and the synthetic caller
 * and receiver must not be accounts. Cleanup deletes individually captured IDs
 * only after matching the exact room, caller, and receiver again.
 */

final class TerminalRecordChecks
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

function terminalTestOptions(array $argv): array
{
    $options = [];
    $allowed = ['namespace', 'app-root', 'child', 'run-token', 'parent-id'];
    foreach (array_slice($argv, 1) as $argument) {
        if (!preg_match('/^--([a-z-]+)=(.+)$/D', $argument, $match)
            || !in_array($match[1], $allowed, true) || isset($options[$match[1]])) {
            throw new InvalidArgumentException('Invalid CLI option');
        }
        $options[$match[1]] = $match[2];
    }
    // Namespace <= 62 bytes, so namespace-a/b fit caller_id/receiver_id(64).
    if (!preg_match('/^linkx-call-test-[a-z0-9][a-z0-9-]{0,45}$/D', $options['namespace'] ?? '')) {
        throw new InvalidArgumentException('Explicit safe SQL test namespace required');
    }
    if (isset($options['child'])) {
        if (!preg_match('/^[0-5]$/D', $options['child'])
            || !preg_match('/^[a-f0-9]{32}$/D', $options['run-token'] ?? '')
            || !preg_match('/^[1-9][0-9]*$/D', $options['parent-id'] ?? '')) {
            throw new InvalidArgumentException('Invalid internal child options');
        }
    } elseif (isset($options['run-token']) || isset($options['parent-id'])) {
        throw new InvalidArgumentException('Internal options require child mode');
    }
    return $options;
}

function terminalTestLock(string $namespace): string
{
    return 'linkx-call-sql-test:' . substr(hash('sha256', $namespace), 0, 40);
}

function terminalTestEvent(string $namespace, string $scenario, bool $accepted = false): array
{
    if (!in_array($scenario, ['concurrent', 'missed', 'completed', 'late-start', 'started'], true)) {
        throw new LogicException('Unexpected test scenario');
    }
    return [
        'roomName' => $namespace . '-sql-' . $scenario,
        'callerID' => $namespace . '-a',
        'userID' => $namespace . '-b',
        'callerNickname' => 'Synthetic SQL integration caller',
        'groupID' => '',
        'callType' => 'c101',
        'createdAt' => 1800000000,
        'acceptedAt' => $accepted ? 1800000010 : 0,
        'endedAt' => $accepted ? 1800000085 : 1800000060,
        'endedBy' => $namespace . '-a',
        'terminalAction' => $accepted ? 'hangup' : 'no_reply',
        'terminalRecordStatus' => $accepted ? 4 : 0,
    ];
}

function terminalTestRooms(string $namespace): array
{
    return array_map(static function (string $scenario) use ($namespace): string {
        return terminalTestEvent($namespace, $scenario)['roomName'];
    }, ['concurrent', 'missed', 'completed', 'late-start', 'started']);
}

function terminalTestRead(string $room): array
{
    return Db::query('SELECT id, room_name, caller_id, receiver_id, status, duration, start_time, end_time FROM call_records WHERE room_name = ? ORDER BY id', [$room], true);
}

/** Capture only rows proven absent before this run, with synthetic identities. */
function terminalTestCapture(string $namespace, array $rooms, array &$inserted): void
{
    foreach ($rooms as $room) {
        foreach (terminalTestRead($room) as $row) {
            if ((string)$row['room_name'] !== $room
                || (string)$row['caller_id'] !== $namespace . '-a'
                || (string)$row['receiver_id'] !== $namespace . '-b'
                || !ctype_digit((string)$row['id']) || (int)$row['id'] <= 0) {
                throw new LogicException('Synthetic row identity mismatch');
            }
            $inserted[(string)$row['id']] = $room;
        }
    }
}

function terminalTestCheckRow(TerminalRecordChecks $checks, array $event, int $expectedStatus): array
{
    $rows = terminalTestRead($event['roomName']);
    $checks->same(1, count($rows), 'exactly one row for ' . $event['roomName']);
    $row = $rows[0];
    $checks->same($event['callerID'], (string)$row['caller_id'], 'record retains synthetic caller');
    $checks->same($event['userID'], (string)$row['receiver_id'], 'record retains synthetic receiver');
    $checks->same($expectedStatus, (int)$row['status'], 'record has expected lifecycle status');
    if ($expectedStatus !== 1) {
        $checks->same(date('Y-m-d H:i:s', $event['endedAt']), $row['end_time'], 'end_time retains original terminal time');
        $checks->same($event['acceptedAt'] > 0 ? $event['endedAt'] - $event['acceptedAt'] : 0, (int)$row['duration'], 'duration matches accepted terminal interval');
        $checks->same($event['acceptedAt'] > 0 ? date('Y-m-d H:i:s', $event['acceptedAt']) : null, $row['start_time'], 'start_time reflects actual acceptance');
    }
    return $row;
}

function terminalTestChild(array $options, $controller, ReflectionMethod $terminal, string $hash): void
{
    $owner = Db::query('SELECT IS_USED_LOCK(?) AS owner_id', [terminalTestLock($options['namespace'])], true);
    if ((string)($owner[0]['owner_id'] ?? '') !== $options['parent-id']) {
        throw new LogicException('Parent does not own this test namespace');
    }
    echo json_encode(['ready' => $options['child'], 'controller_sha256' => $hash], JSON_THROW_ON_ERROR) . "\n";
    fflush(STDOUT);
    // The parent sends the release only after all independent DB runtimes are
    // ready. There are no Redis keys, database barrier rows, or temp files.
    $line = fgets(STDIN);
    $release = $line === false ? null : json_decode($line, true, 512, JSON_THROW_ON_ERROR);
    if (!is_array($release) || !hash_equals($options['run-token'], (string)($release['release'] ?? ''))) {
        throw new LogicException('Child release not authorized');
    }
    $event = terminalTestEvent($options['namespace'], 'concurrent');
    for ($i = 0; $i < 3; ++$i) $terminal->invoke($controller, $event);
    echo json_encode(['done' => $options['child'], 'writes' => 3, 'controller_sha256' => $hash], JSON_THROW_ON_ERROR) . "\n";
}

function terminalTestConcurrent(array $options, string $hash, string $parentID): void
{
    $children = [];
    $runToken = bin2hex(random_bytes(16));
    try {
        for ($i = 0; $i < 6; ++$i) {
            $pipes = [];
            $process = proc_open([
                PHP_BINARY, __FILE__, '--namespace=' . $options['namespace'],
                '--app-root=' . $options['app-root'], '--child=' . $i,
                '--run-token=' . $runToken, '--parent-id=' . $parentID,
            ], [0 => ['pipe', 'r'], 1 => ['pipe', 'w'], 2 => ['pipe', 'w']], $pipes);
            if (!is_resource($process)) throw new RuntimeException('Cannot spawn SQL test child');
            stream_set_blocking($pipes[1], false);
            stream_set_blocking($pipes[2], false);
            $children[$i] = ['process' => $process, 'in' => $pipes[0], 'out' => $pipes[1], 'err' => $pipes[2], 'buffer' => '', 'errors' => '', 'ready' => false, 'done' => false, 'exited' => false];
        }
        $released = false;
        $deadline = microtime(true) + 45;
        while (true) {
            if (microtime(true) >= $deadline) throw new RuntimeException('SQL child execution timed out');
            foreach ($children as $index => &$child) {
                if ($child['exited']) continue;
                $child['buffer'] .= stream_get_contents($child['out']);
                $child['errors'] .= stream_get_contents($child['err']);
                while (($newline = strpos($child['buffer'], "\n")) !== false) {
                    $line = substr($child['buffer'], 0, $newline);
                    $child['buffer'] = substr($child['buffer'], $newline + 1);
                    $message = json_decode($line, true, 512, JSON_THROW_ON_ERROR);
                    if (($message['controller_sha256'] ?? '') !== $hash) throw new RuntimeException('SQL child artifact mismatch');
                    if (isset($message['ready']) && (string)$message['ready'] === (string)$index) $child['ready'] = true;
                    elseif (isset($message['done']) && (string)$message['done'] === (string)$index && ($message['writes'] ?? 0) === 3) $child['done'] = true;
                    else throw new RuntimeException('Unexpected SQL child result');
                }
                $status = proc_get_status($child['process']);
                if (!$status['running']) {
                    // Drain any final output before requiring the completion
                    // message; another iteration parses bytes written at exit.
                    $last = stream_get_contents($child['out']);
                    $child['errors'] .= stream_get_contents($child['err']);
                    if ($status['exitcode'] !== 0 || trim($child['errors']) !== '') throw new RuntimeException('SQL child failed');
                    if ($last !== '') {
                        $child['buffer'] .= $last;
                        $message = json_decode(trim($child['buffer']), true, 512, JSON_THROW_ON_ERROR);
                        if ((string)($message['done'] ?? '') !== (string)$index || ($message['controller_sha256'] ?? '') !== $hash || ($message['writes'] ?? 0) !== 3) throw new RuntimeException('Invalid final SQL child result');
                        $child['done'] = true;
                        $child['buffer'] = '';
                    }
                    if (!$child['done']) throw new RuntimeException('SQL child ended without completion');
                    $child['exited'] = true;
                }
            }
            unset($child);
            if (!$released && count(array_filter($children, static function (array $child): bool { return $child['ready']; })) === 6) {
                foreach ($children as &$child) {
                    $release = json_encode(['release' => $runToken], JSON_THROW_ON_ERROR) . "\n";
                    if (fwrite($child['in'], $release) !== strlen($release)) throw new RuntimeException('Cannot release SQL test child');
                    fflush($child['in']);
                    fclose($child['in']);
                    $child['in'] = null;
                }
                unset($child);
                $released = true;
            }
            if (count(array_filter($children, static function (array $child): bool { return $child['exited']; })) === 6) break;
            usleep(10000);
        }
    } finally {
        foreach ($children as $child) {
            if (is_resource($child['in'])) fclose($child['in']);
            if (proc_get_status($child['process'])['running']) proc_terminate($child['process']);
            fclose($child['out']);
            fclose($child['err']);
            proc_close($child['process']);
        }
    }
}

$checks = new TerminalRecordChecks();
$summary = ['result' => 'FAIL', 'checks' => 0, 'concurrency' => 'not_run'];
$exitCode = 1;
$isChild = false;
$namespace = '';
$ownsLock = false;
$scopeVerified = false;
$inserted = [];
$rooms = [];

try {
    if (PHP_SAPI !== 'cli') throw new LogicException('CLI required');
    $options = terminalTestOptions($argv);
    $namespace = $options['namespace'];
    $isChild = isset($options['child']);
    $summary['namespace'] = $namespace;
    $checks->stage = 'runtime bootstrap';
    $root = realpath($options['app-root'] ?? dirname(__DIR__));
    if ($root === false || !is_file($root . '/vendor/autoload.php')) throw new RuntimeException('Application root unavailable');
    $options['app-root'] = $root;
    error_reporting(E_ALL & ~E_DEPRECATED & ~E_USER_DEPRECATED);
    ini_set('display_errors', '0');
    require $root . '/vendor/autoload.php';
    $stagedController = __DIR__ . '/CallController.php';
    if (is_file($stagedController)) require_once $stagedController;
    $reflection = new ReflectionClass(app\controller\CallController::class);
    $controllerFile = $reflection->getFileName();
    if (!$controllerFile || !is_file($controllerFile)) throw new RuntimeException('Loaded controller source unavailable');
    $hash = hash_file('sha256', $controllerFile);
    if ($hash === false) throw new RuntimeException('Controller hash unavailable');
    $summary['controller_file'] = $controllerFile;
    $summary['controller_sha256'] = $hash;
    $terminal = $reflection->getMethod('persistCallTerminalRecord');
    $started = $reflection->getMethod('persistCallStarted');
    if (!$terminal->isPrivate() || !$started->isPrivate()) throw new LogicException('Expected isolated private persistence methods');
    $terminal->setAccessible(true);
    $started->setAccessible(true);
    $controller = $reflection->newInstanceWithoutConstructor();
    $app = new think\App($root . DIRECTORY_SEPARATOR);
    $app->initialize();
    if ($isChild) {
        terminalTestChild($options, $controller, $terminal, $hash);
        $exitCode = 0;
    } else {
        $checks->stage = 'reserve SQL test namespace';
        $lock = Db::query('SELECT GET_LOCK(?, 0) AS acquired', [terminalTestLock($namespace)], true);
        $checks->same(1, (int)($lock[0]['acquired'] ?? 0), 'exclusive SQL test namespace reservation');
        $ownsLock = true;
        $identity = Db::query('SELECT CONNECTION_ID() AS connection_id', [], true);
        $parentID = (string)($identity[0]['connection_id'] ?? '');
        $checks->yes(ctype_digit($parentID) && (int)$parentID > 0, 'parent database connection is identified');
        $rooms = terminalTestRooms($namespace);
        foreach ($rooms as $room) $checks->same([], terminalTestRead($room), 'synthetic room initially empty: ' . $room);
        $accounts = Db::query('SELECT COUNT(*) AS total FROM users WHERE user_id IN (?, ?)', [$namespace . '-a', $namespace . '-b'], true);
        $checks->same(0, (int)($accounts[0]['total'] ?? -1), 'synthetic identities are not real accounts');
        $scopeVerified = true;

        $concurrent = terminalTestEvent($namespace, 'concurrent');
        if (function_exists('proc_open')) {
            $checks->stage = 'six independent SQL processes repeat same terminal';
            terminalTestConcurrent($options, $hash, $parentID);
            $summary['concurrency'] = 'six_independent_php_mysql_connections';
            $summary['concurrent_terminal_attempts'] = 18;
        } else {
            $summary['concurrency'] = 'PENDING_proc_open_unavailable';
            for ($i = 0; $i < 3; ++$i) $terminal->invoke($controller, $concurrent);
        }
        terminalTestCapture($namespace, $rooms, $inserted);
        $concurrentRow = terminalTestCheckRow($checks, $concurrent, 0);
        $terminal->invoke($controller, $concurrent);
        $checks->same($concurrentRow, terminalTestCheckRow($checks, $concurrent, 0), 'later terminal delivery retains identical concurrent record');

        $missed = terminalTestEvent($namespace, 'missed');
        for ($i = 0; $i < 3; ++$i) $terminal->invoke($controller, $missed);
        terminalTestCapture($namespace, $rooms, $inserted);
        terminalTestCheckRow($checks, $missed, 0);

        $completed = terminalTestEvent($namespace, 'completed', true);
        for ($i = 0; $i < 3; ++$i) $terminal->invoke($controller, $completed);
        terminalTestCapture($namespace, $rooms, $inserted);
        terminalTestCheckRow($checks, $completed, 4);

        $late = terminalTestEvent($namespace, 'late-start');
        $terminal->invoke($controller, $late);
        terminalTestCapture($namespace, $rooms, $inserted);
        $beforeLateStart = terminalTestCheckRow($checks, $late, 0);
        $lateAcceptance = $late;
        $lateAcceptance['acceptedAt'] = 1800000050;
        for ($i = 0; $i < 3; ++$i) $started->invoke($controller, $late['roomName'], $lateAcceptance);
        $checks->same($beforeLateStart, terminalTestCheckRow($checks, $late, 0), 'late started persistence cannot resurrect terminal record');

        $inOrder = terminalTestEvent($namespace, 'started', true);
        $started->invoke($controller, $inOrder['roomName'], $inOrder);
        terminalTestCapture($namespace, $rooms, $inserted);
        $activeRow = terminalTestCheckRow($checks, $inOrder, 1);
        $terminal->invoke($controller, $inOrder);
        $endedRow = terminalTestCheckRow($checks, $inOrder, 4);
        $checks->same((string)$activeRow['id'], (string)$endedRow['id'], 'connected terminal updates original row ID');
        $started->invoke($controller, $inOrder['roomName'], $inOrder);
        $terminal->invoke($controller, $inOrder);
        $checks->same($endedRow, terminalTestCheckRow($checks, $inOrder, 4), 'late start and duplicate terminal retain completed record');
        terminalTestCapture($namespace, $rooms, $inserted);
        $checks->same(5, count($inserted), 'five scenarios inserted exactly five rows');
        $summary['result'] = $summary['concurrency'] === 'PENDING_proc_open_unavailable' ? 'PARTIAL' : 'PASS';
        $exitCode = $summary['result'] === 'PASS' ? 0 : 2;
    }
} catch (Throwable $error) {
    $summary['error_class'] = get_class($error);
    $summary['failed_check'] = $checks->stage;
} finally {
    if (!$isChild && $scopeVerified && $ownsLock) {
        try {
            // Also capture an insert committed immediately before a test error.
            // Initial emptiness and fixed identities have already been verified.
            terminalTestCapture($namespace, $rooms, $inserted);
            $summary['inserted_ids'] = array_map('strval', array_keys($inserted));
            $deletedIDs = [];
            foreach ($inserted as $id => $room) {
                if (!in_array($room, $rooms, true) || !ctype_digit((string)$id) || (int)$id <= 0) throw new LogicException('Cleanup ID outside captured test scope');
                $current = Db::query('SELECT id, room_name, caller_id, receiver_id FROM call_records WHERE id = ?', [(string)$id], true);
                if (count($current) !== 1 || (string)$current[0]['room_name'] !== $room
                    || (string)$current[0]['caller_id'] !== $namespace . '-a'
                    || (string)$current[0]['receiver_id'] !== $namespace . '-b') {
                    throw new LogicException('Cleanup identity verification failed');
                }
                $removed = Db::execute('DELETE FROM call_records WHERE id = ? AND room_name = ? AND caller_id = ? AND receiver_id = ?', [(string)$id, $room, $namespace . '-a', $namespace . '-b']);
                if ($removed !== 1) throw new RuntimeException('Exact test row cleanup failed');
                $deletedIDs[] = (string)$id;
            }
            $remaining = 0;
            foreach ($rooms as $room) $remaining += count(terminalTestRead($room));
            $summary['cleanup_deleted_ids'] = $deletedIDs;
            $summary['cleanup_deleted_rows'] = count($deletedIDs);
            $summary['cleanup_remaining_rows'] = $remaining;
            if ($remaining !== 0) throw new RuntimeException('Synthetic SQL rows remain');
        } catch (Throwable $cleanupError) {
            $summary['result'] = 'FAIL';
            $summary['cleanup_error_class'] = get_class($cleanupError);
            $exitCode = 1;
        }
    }
    if (!$isChild && $ownsLock) {
        try { Db::query('SELECT RELEASE_LOCK(?) AS released', [terminalTestLock($namespace)], true); }
        catch (Throwable $unlockError) {
            $summary['result'] = 'FAIL';
            $summary['unlock_error_class'] = get_class($unlockError);
            $exitCode = 1;
        }
    }
}

if (!$isChild || $exitCode !== 0) {
    $summary['checks'] = $checks->count;
    echo json_encode($summary, JSON_UNESCAPED_SLASHES | JSON_THROW_ON_ERROR) . "\n";
}
exit($exitCode);
