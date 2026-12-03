<?php

namespace app\service;

/**
 * Single-call state transitions. Every decision and related Redis write occurs
 * in one Lua invocation; client timers and PHP lock leases are not authoritative.
 * Group rooms deliberately retain their existing lifecycle.
 */
class CallStateService
{
    public const STATE_TTL = 1800;
    public const INVITE_TTL = 60;
    private const TERMINAL_TTL = 604800;
    private $redis;
    private $clock;
    private string $prefix;
    public int $drainFailures = 0;

    public function __construct($redis, ?callable $clock = null, string $namespace = '')
    {
        if (!$redis) throw new \RuntimeException('Call state storage unavailable');
        $this->redis = $redis;
        $this->clock = $clock;
        $this->prefix = $namespace === '' ? '' : rtrim($namespace, ':') . ':';
    }

    private function key(string $name): string { return $this->prefix . $name; }
    public function now(): int { return $this->clock ? (int)call_user_func($this->clock) : (int)$this->redis->time()[0]; }
    private function json(array $value): string { return json_encode($value, JSON_UNESCAPED_UNICODE | JSON_THROW_ON_ERROR); }

    public function getRoom(string $roomName): array
    {
        $value = $this->redis->get($this->key('call:room:' . $roomName));
        return $value ? (json_decode($value, true) ?: []) : [];
    }

    public function getUser(string $userID): ?array
    {
        $value = $this->redis->get($this->key('call:user:' . $userID));
        return $value ? (json_decode($value, true) ?: null) : null;
    }

    public function terminal(string $roomName): array
    {
        $value = $this->redis->get($this->key('call:terminal:' . $roomName));
        return $value ? (json_decode($value, true) ?: []) : [];
    }

    public static function deadline(array $room): int
    {
        if (!$room || !empty($room['groupID']) || !empty($room['acceptedAt'])) return 0;
        $created = (int)($room['createdAt'] ?? 0);
        return $created > 0 ? $created + self::INVITE_TTL : 0;
    }

    public function timing(array $room): array
    {
        return ['expiresAt' => self::deadline($room) * 1000, 'serverNow' => $this->now() * 1000];
    }

    /** Return created/caller_busy/target_busy/conflict. No partial reservation. */
    public function create(array $room): string
    {
        foreach (['roomName', 'callerID', 'userID'] as $field) {
            if (!is_string($room[$field] ?? null) || $room[$field] === '') throw new \InvalidArgumentException('Missing call identity');
        }
        if (!empty($room['groupID']) || $room['callerID'] === $room['userID']) return 'conflict';
        return $this->transition('create', $room['roomName'], $room)['status'];
    }

    public function accept(string $roomName, string $actor): array { return $this->transition('accept', $roomName, [], $actor); }
    public function refresh(string $roomName, string $actor): array { return $this->transition('refresh', $roomName, [], $actor); }
    public function terminate(string $roomName, string $actor, string $action): array
    {
        if (!in_array($action, ['end', 'reject', 'cancel', 'busy', 'no_reply'], true)) throw new \InvalidArgumentException('Unsupported terminal action');
        return $this->transition('terminate', $roomName, [], $actor, $action);
    }

    public function expire(string $roomName): ?array
    {
        $result = $this->transition('expire', $roomName);
        return $result['status'] === 'expired' ? ($result['event'] ?? null) : null;
    }

    /** Fallback cannot resurrect an ended room or overwrite a concurrent accept. */
    public function saveMediaState(string $roomName, array $room): bool
    {
        return $this->transition('media', $roomName, $room)['status'] === 'updated';
    }

    private function transition(string $operation, string $roomName, array $input = [], string $actor = '', string $action = ''): array
    {
        $room = $operation === 'create' ? $input : $this->getRoom($roomName);
        $keys = [
            $this->key('call:room:' . $roomName),
            $this->key('call:user:' . (string)($room['callerID'] ?? '')),
            $this->key('call:user:' . (string)($room['userID'] ?? '')),
            $this->key('call:pending:deadlines'),
            $this->key('call:terminal:' . $roomName),
            $this->key('call:terminal:queue'),
        ];
        $arguments = [$operation, $roomName, $this->clock ? $this->now() : 0, self::STATE_TTL, self::INVITE_TTL,
            self::TERMINAL_TTL, $this->json($input), $actor, $action,
            (string)($room['callerID'] ?? ''), (string)($room['userID'] ?? '')];
        $raw = $this->redis->eval(self::TRANSITION_LUA, array_merge($keys, $arguments), count($keys));
        if (!is_string($raw)) throw new \RuntimeException('Call transition failed');
        return json_decode($raw, true, 512, JSON_THROW_ON_ERROR);
    }

    private const TRANSITION_LUA = <<<'LUA'
local operation, name = ARGV[1], ARGV[2]
local now = tonumber(ARGV[3]); if now == 0 then now = tonumber(redis.call('TIME')[1]) end
local ttl, inviteTTL, terminalTTL = tonumber(ARGV[4]), tonumber(ARGV[5]), tonumber(ARGV[6])
local input, actor, action = cjson.decode(ARGV[7]), ARGV[8], ARGV[9]
local function decode(raw)
  if not raw then return nil end
  local ok, value = pcall(cjson.decode, raw)
  if ok and type(value) == 'table' then return value end
  return nil
end
local function result(status, room, event)
  return cjson.encode({status=status, room=room or cjson.null, event=event or cjson.null})
end
local function mapping(key)
  local value = decode(redis.call('GET', key))
  return value and (value.roomName or value.room) or ''
end
local function clearMapping(key)
  if mapping(key) == name then redis.call('DEL', key) end
end
local function writeUser(key, status, peer)
  redis.call('SETEX', key, ttl, cjson.encode({roomName=name, room=name, status=status, peerID=peer, updatedAt=now}))
end
if operation == 'create' then
  if redis.call('EXISTS', KEYS[1]) == 1 or redis.call('EXISTS', KEYS[5]) == 1 then return result('conflict') end
  if redis.call('EXISTS', KEYS[2]) == 1 then return result('caller_busy') end
  if redis.call('EXISTS', KEYS[3]) == 1 then return result('target_busy') end
  input.createdAt, input.inviteExpiresAt, input.stateRevision = now, now + inviteTTL, 1
  input.acceptedAt = nil
  redis.call('SETEX', KEYS[1], ttl, cjson.encode(input))
  writeUser(KEYS[2], 'calling', input.userID)
  writeUser(KEYS[3], 'ringing', input.callerID)
  redis.call('ZADD', KEYS[4], now + inviteTTL, name)
  return result('created', input)
end
local room = decode(redis.call('GET', KEYS[1]))
if not room then redis.call('ZREM', KEYS[4], name); return result('missing') end
if (room.groupID or '') ~= '' then return result('group', room) end
-- Keys came from a snapshot outside Lua. Never touch identities from a replaced room.
if room.callerID ~= ARGV[10] or room.userID ~= ARGV[11] then return result('superseded') end
local accepted = tonumber(room.acceptedAt or 0) > 0
local created = tonumber(room.createdAt or 0)
local overdue = not accepted and created > 0 and now >= created + inviteTTL
local function terminalize(kind, endedBy)
  room.terminalAction, room.endedAt, room.endedBy = kind, now, endedBy
  room.terminalRecordStatus = kind == 'hangup' and 4 or (kind == 'reject' and 2 or (kind == 'cancel' and 3 or 0))
  local payload = cjson.encode(room)
  if redis.call('SET', KEYS[5], payload, 'NX', 'EX', terminalTTL) then
    redis.call('ZADD', KEYS[6], now, name)
  end
  redis.call('DEL', KEYS[1]); redis.call('ZREM', KEYS[4], name)
  clearMapping(KEYS[2]); clearMapping(KEYS[3])
  return room
end
if operation == 'expire' then
  if accepted then redis.call('ZREM', KEYS[4], name) end
  if not overdue then return result('active', room) end
  return result('expired', nil, terminalize('no_reply', room.callerID))
end
if operation ~= 'media' and actor ~= room.callerID and actor ~= room.userID then return result('forbidden') end
if overdue then return result('expired', nil, terminalize('no_reply', room.callerID)) end
if operation == 'accept' then
  if actor ~= room.userID then return result('forbidden') end
  if mapping(KEYS[2]) ~= name or mapping(KEYS[3]) ~= name then return result('superseded') end
  if accepted then return result('already_accepted', room) end
  room.acceptedAt, room.stateRevision = now, tonumber(room.stateRevision or 0) + 1
  redis.call('SETEX', KEYS[1], ttl, cjson.encode(room))
  writeUser(KEYS[2], 'in_call', room.userID); writeUser(KEYS[3], 'in_call', room.callerID)
  redis.call('ZREM', KEYS[4], name)
  return result('accepted', room)
end
if operation == 'refresh' then
  local own = actor == room.callerID and KEYS[2] or KEYS[3]
  if mapping(own) ~= name then return result('superseded') end
  -- Credential renewal is not acceptance. Preserve calling/ringing when pending.
  if accepted then writeUser(own, 'in_call', actor == room.callerID and room.userID or room.callerID) end
  return result('active', room)
end
if operation == 'media' then
  if tonumber(room.stateRevision or 0) ~= tonumber(input.stateRevision or 0) then return result('superseded') end
  for _, field in ipairs({'mediaProvider','mediaEpoch','nodeID','cn2FallbackApproved','fallbackReason','fallbackReasonCode','fallbackAt'}) do
    if input[field] ~= nil then room[field] = input[field] end
  end
  room.stateRevision = tonumber(room.stateRevision or 0) + 1
  redis.call('SETEX', KEYS[1], ttl, cjson.encode(room))
  return result('updated', room)
end
if operation == 'terminate' then
  if accepted and action ~= 'end' then return result('connected', room) end
  if action == 'reject' and actor ~= room.userID then return result('forbidden') end
  local kind = action == 'end' and (accepted and 'hangup' or 'cancel') or action
  return result('ended', nil, terminalize(kind, actor))
end
return result('unsupported')
LUA;

    public function clearUser(string $userID, string $expectedRoom): bool
    {
        if ($userID === '' || $expectedRoom === '') return false;
        $script = <<<'LUA'
local raw = redis.call('GET', KEYS[1]); if not raw then return 0 end
local ok, value = pcall(cjson.decode, raw)
if ok and type(value) == 'table' and (value.roomName or value.room) == ARGV[1] then return redis.call('DEL', KEYS[1]) end
return 0
LUA;
        return (bool)$this->redis->eval($script, [$this->key('call:user:' . $userID), $expectedRoom], 1);
    }

    public function expireDue(int $limit = 100): int
    {
        $rooms = $this->redis->zRangeByScore($this->key('call:pending:deadlines'), '-inf', (string)$this->now(), ['limit' => [0, max(1, min(1000, $limit))]]);
        $count = 0;
        foreach ($rooms ?: [] as $room) if ($this->expire((string)$room)) ++$count;
        return $count;
    }

    /** Upgrade existing unindexed rooms in bounded batches, without using KEYS. */
    public function indexLegacyBatch(int $count = 200): int
    {
        $cursorKey = $this->key('call:pending:scan-cursor');
        $cursor = (int)($this->redis->get($cursorKey) ?: 0);
        $pattern = $this->key('call:room:');
        $keys = $this->redis->scan($cursor, $pattern . '*', max(1, min(1000, $count)));
        $indexed = 0;
        foreach ($keys ?: [] as $key) {
            if (strpos($key, $pattern) !== 0) continue;
            $roomName = substr($key, strlen($pattern));
            $deadline = self::deadline($this->getRoom($roomName));
            if ($deadline > 0) {
                $this->redis->zAdd($this->key('call:pending:deadlines'), $deadline, $roomName);
                ++$indexed;
            }
        }
        $this->redis->set($cursorKey, (string)$cursor);
        return $indexed;
    }

    public function drainTerminals(callable $processor, int $limit = 100): int
    {
        $rooms = $this->redis->zRangeByScore($this->key('call:terminal:queue'), '-inf', '+inf', ['limit' => [0, max(1, min(1000, $limit))]]);
        $count = 0;
        $this->drainFailures = 0;
        foreach ($rooms ?: [] as $room) {
            try { if ($this->drainTerminal((string)$room, $processor)) ++$count; }
            catch (\Throwable $error) { ++$this->drainFailures; }
        }
        return $count;
    }

    public function drainTerminal(string $roomName, callable $processor): bool
    {
        $leaseKey = $this->key('call:terminal:lease:' . $roomName);
        $queueKey = $this->key('call:terminal:queue');
        if ($this->redis->zScore($queueKey, $roomName) === false) return false;
        $token = bin2hex(random_bytes(16));
        if (!$this->redis->set($leaseKey, $token, ['NX', 'EX' => 120])) return false;
        $completed = false;
        try {
            // The queue is authoritative; the retained receipt is not a new job.
            if ($this->redis->zScore($queueKey, $roomName) === false) return false;
            $event = $this->terminal($roomName);
            if (!$event) throw new \RuntimeException('Call terminal receipt missing');
            $processor($event);
            $completed = true;
        } finally {
            $script = "if redis.call('GET', KEYS[1]) ~= ARGV[1] then return 0 end; if ARGV[2] == '1' then redis.call('ZREM', KEYS[2], ARGV[3]) end; redis.call('DEL', KEYS[1]); return 1";
            $owned = $this->redis->eval($script, [$leaseKey, $queueKey, $token, $completed ? '1' : '0', $roomName], 2);
        }
        return $completed && (bool)$owned;
    }
}
