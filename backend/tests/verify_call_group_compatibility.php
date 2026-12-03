<?php

declare(strict_types=1);

// Offline execution of the real controller's existing group-storage branch.
// No Composer/App boot, network, credentials, database or single-call Lua mock.
namespace think\facade {
    final class Cache {
        public static $connection;
        public static function store(string $name) { return new class { public function handler() { return Cache::$connection; } }; }
    }
    final class Log { public static function __callStatic($name, $arguments) {} }
}

namespace {
    require dirname(__DIR__) . '/app/controller/CallController.php';
    $redis = new class {
        public array $values = [];
        public array $ttl = [];
        public function setex($key, $ttl, $value) { $this->values[$key] = $value; $this->ttl[$key] = $ttl; return true; }
        public function get($key) { return $this->values[$key] ?? false; }
    };
    \think\facade\Cache::$connection = $redis;
    $reflection = new \ReflectionClass(\app\controller\CallController::class);
    $controller = $reflection->newInstanceWithoutConstructor();
    $checks = 0;
    $same = static function ($expected, $actual, string $label) use (&$checks): void {
        ++$checks;
        if ($expected !== $actual) throw new \RuntimeException($label);
    };
    $room = 'call_group_test_group_test_creator_1';
    $method = $reflection->getMethod('storeCallState');
    $method->setAccessible(true);
    $same('created', $method->invoke($controller, $room, 'test-creator', '', 'test-group', 'c101', 'Synthetic caller'), 'Group initiation retains success');
    $stored = json_decode($redis->get('call:room:' . $room), true);
    $same('test-group', $stored['groupID'], 'Group room identity retained');
    $same($room, $redis->get('call:group:test-group'), 'Group lookup mapping retained');
    $user = json_decode($redis->get('call:user:test-creator'), true);
    $same('group_call', $user['status'], 'Group caller status is still persisted');
    $same('test-group', $user['peerID'], 'Group caller peer retained');
    $same($room, $user['roomName'], 'Group caller room retained');
    foreach ($redis->ttl as $ttl) $same(1800, $ttl, 'Group storage retention unchanged');
    $same(3, count($redis->values), 'Group branch creates only original three keys');
    $stored['acceptedAt'] = 12345;
    $save = $reflection->getMethod('saveCallRoomState');
    $save->setAccessible(true);
    $save->invoke($controller, $room, $stored);
    $same(12345, json_decode($redis->get('call:room:' . $room), true)['acceptedAt'], 'Group accepted state remains compatible');
    echo "Group call compatibility: PASS checks=$checks\n";
}
