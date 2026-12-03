<?php

namespace app\service;

use think\facade\Cache;
use think\facade\Config;
use think\facade\Log;

/**
 * Selects a healthy LiveKit node for each new room and keeps that room pinned
 * to the same node for accept, reconnect, status and teardown operations.
 */
class LiveKitNodePool
{
    private array $nodes = [];
    private int $healthCacheSeconds;
    private int $healthTimeoutMs;
    private int $roomRouteTtl;

    public function __construct()
    {
        $this->healthCacheSeconds = max(2, intval(Config::get('livekit.health_cache_seconds', 10)));
        $this->healthTimeoutMs = max(200, intval(Config::get('livekit.health_timeout_ms', 900)));
        $this->roomRouteTtl = max(1800, intval(Config::get('livekit.room_route_ttl', 14400)));

        $defaultKey = (string) Config::get('livekit.key', '');
        $defaultSecret = (string) Config::get('livekit.secret', '');
        $configured = Config::get('livekit.nodes', []);

        foreach (is_array($configured) ? $configured : [] as $index => $node) {
            if (!is_array($node)) continue;
            $id = preg_replace('/[^a-zA-Z0-9_-]/', '-', (string) ($node['id'] ?? ('node-' . $index)));
            $apiUrl = rtrim((string) ($node['api_url'] ?? ''), '/');
            if ($id === '' || $apiUrl === '') continue;

            $this->nodes[$id] = [
                'id' => $id,
                'api_url' => $apiUrl,
                'client_path' => (string) ($node['client_path'] ?? ''),
                'client_url' => (string) ($node['client_url'] ?? ''),
                'key' => (string) ($node['key'] ?? $defaultKey),
                'secret' => (string) ($node['secret'] ?? $defaultSecret),
                'weight' => max(0.1, floatval($node['weight'] ?? 1)),
                'priority' => intval($node['priority'] ?? 10),
                'enabled' => filter_var($node['enabled'] ?? true, FILTER_VALIDATE_BOOLEAN),
                'fallback' => filter_var($node['fallback'] ?? false, FILTER_VALIDATE_BOOLEAN),
            ];
        }
    }

    public function allNodes(bool $enabledOnly = true): array
    {
        $nodes = array_values($this->nodes);
        if ($enabledOnly) {
            $nodes = array_values(array_filter($nodes, fn(array $node) => $node['enabled']));
        }
        return $nodes;
    }

    public function nodeById(string $id): ?array
    {
        return $this->nodes[$id] ?? null;
    }

    public function selectNode(array $excludedIds = []): array
    {
        return $this->selectNodeInternal($excludedIds, false);
    }

    /**
     * Select only a node explicitly marked as a CN2 fallback target.
     * Primary/ordinary LiveKit nodes must never be chosen by the emergency
     * route, even if they are healthy.
     */
    public function selectFallbackNode(array $excludedIds = []): array
    {
        return $this->selectNodeInternal($excludedIds, true);
    }

    private function selectNodeInternal(array $excludedIds, bool $fallbackOnly): array
    {
        $excluded = array_fill_keys($excludedIds, true);
        $healthy = [];

        foreach ($this->allNodes() as $node) {
            if (isset($excluded[$node['id']])) continue;
            if ($fallbackOnly && $node['fallback'] !== true) continue;

            $health = $this->health($node);
            if (!$health['healthy']) continue;

            $load = $this->nodeLoad($node['id']);
            $node['_score'] = ($node['priority'] * 100000)
                + (($load / $node['weight']) * 1000)
                + intval($health['latency_ms']);
            $node['_health'] = $health;
            $healthy[] = $node;
        }

        if (!empty($healthy)) {
            usort($healthy, fn(array $a, array $b) => $a['_score'] <=> $b['_score']);
            return $healthy[0];
        }

        throw new \RuntimeException($fallbackOnly
            ? 'No available CN2 fallback media node'
            : 'No available LiveKit media node');
    }

    public function bindRoom(string $roomName, array $node): void
    {
        $redis = $this->redis();
        if (!$redis || empty($node['id'])) return;

        $routeKey = $this->roomRouteKey($roomName);
        $existing = $redis->get($routeKey);
        if ($existing === $node['id']) {
            $redis->expire($routeKey, $this->roomRouteTtl);
            return;
        }

        if ($existing !== false && $existing !== null && $existing !== '') {
            $oldLoadKey = $this->nodeLoadKey((string) $existing);
            if (intval($redis->get($oldLoadKey)) > 0) $redis->decr($oldLoadKey);
        }

        $redis->setex($routeKey, $this->roomRouteTtl, $node['id']);
        $redis->incr($this->nodeLoadKey($node['id']));
        $redis->expire($this->nodeLoadKey($node['id']), $this->roomRouteTtl * 2);
    }

    public function nodeForRoom(string $roomName, string $preferredNodeId = ''): array
    {
        $redis = $this->redis();
        if ($redis) {
            $nodeId = (string) $redis->get($this->roomRouteKey($roomName));
            if ($nodeId !== '' && isset($this->nodes[$nodeId])) {
                $redis->expire($this->roomRouteKey($roomName), $this->roomRouteTtl);
                return $this->nodes[$nodeId];
            }
        }

        // The room state also stores the node ID. Use it to reconstruct an
        // expired or evicted routing key instead of sending reconnecting
        // participants to a different LiveKit cluster.
        if ($preferredNodeId !== '' && isset($this->nodes[$preferredNodeId])) {
            $node = $this->nodes[$preferredNodeId];
            $this->bindRoom($roomName, $node);
            Log::warning('Recovered missing LiveKit room route ' . $roomName . ' -> ' . $preferredNodeId);
            return $node;
        }

        // Legacy rooms created before node routing was enabled remain on the
        // local fallback node.
        foreach ($this->allNodes() as $node) {
            if ($node['fallback']) return $node;
        }
        return $this->selectNode();
    }

    public function releaseRoom(string $roomName): void
    {
        $redis = $this->redis();
        if (!$redis) return;

        $routeKey = $this->roomRouteKey($roomName);
        $nodeId = (string) $redis->get($routeKey);
        if ($nodeId === '') return;

        $redis->del($routeKey);
        $loadKey = $this->nodeLoadKey($nodeId);
        $load = intval($redis->get($loadKey));
        if ($load > 0) $redis->decr($loadKey);
    }

    public function markFailure(array $node, string $reason = ''): void
    {
        $redis = $this->redis();
        if ($redis && !empty($node['id'])) {
            $payload = json_encode([
                'healthy' => false,
                'latency_ms' => $this->healthTimeoutMs,
                'checked_at' => time(),
                'reason' => $reason,
            ], JSON_UNESCAPED_UNICODE);
            $redis->setex($this->healthKey($node['id']), $this->healthCacheSeconds, $payload);
        }
        Log::warning('LiveKit node failed: ' . ($node['id'] ?? 'unknown') . ' ' . $reason);
    }

    public function health(array $node, bool $force = false): array
    {
        $redis = $this->redis();
        $cacheKey = $this->healthKey($node['id']);
        if (!$force && $redis) {
            $cached = $redis->get($cacheKey);
            if ($cached) {
                $decoded = json_decode($cached, true);
                if (is_array($decoded)) return $decoded;
            }
        }

        $started = microtime(true);
        $healthy = false;
        $reason = '';
        $parts = parse_url($node['api_url']);
        $host = (string) ($parts['host'] ?? '');
        $scheme = strtolower((string) ($parts['scheme'] ?? 'http'));
        $port = intval($parts['port'] ?? ($scheme === 'https' ? 443 : 80));
        $transport = $scheme === 'https' ? 'ssl://' : 'tcp://';
        $timeoutSeconds = $this->healthTimeoutMs / 1000;
        $socket = @stream_socket_client(
            $transport . $host . ':' . $port,
            $errorCode,
            $errorMessage,
            $timeoutSeconds,
            STREAM_CLIENT_CONNECT
        );
        if (is_resource($socket)) {
            stream_set_timeout($socket, 0, $this->healthTimeoutMs * 1000);
            fwrite($socket, "HEAD / HTTP/1.1\r\nHost: {$host}\r\nConnection: close\r\n\r\n");
            $statusLine = (string) fgets($socket, 256);
            fclose($socket);
            preg_match('#^HTTP/\S+\s+(\d{3})#', $statusLine, $matches);
            $status = intval($matches[1] ?? 0);
            $healthy = $status >= 200 && $status < 500;
            if (!$healthy) $reason = $statusLine ?: 'invalid HTTP response';
        } else {
            $reason = $errorMessage ?: ('connection error ' . $errorCode);
        }

        $result = [
            'healthy' => $healthy,
            'latency_ms' => max(1, intval((microtime(true) - $started) * 1000)),
            'checked_at' => time(),
            'reason' => $reason,
        ];
        if ($redis) {
            $redis->setex($cacheKey, $this->healthCacheSeconds, json_encode($result, JSON_UNESCAPED_UNICODE));
        }
        return $result;
    }

    private function nodeLoad(string $nodeId): int
    {
        $redis = $this->redis();
        return $redis ? max(0, intval($redis->get($this->nodeLoadKey($nodeId)))) : 0;
    }

    private function redis()
    {
        try {
            return Cache::store('redis')->handler();
        } catch (\Throwable $e) {
            Log::warning('LiveKit node pool Redis unavailable: ' . $e->getMessage());
            return null;
        }
    }

    private function healthKey(string $nodeId): string
    {
        return 'call:node-health:' . $nodeId;
    }

    private function nodeLoadKey(string $nodeId): string
    {
        return 'call:node-load:' . $nodeId;
    }

    private function roomRouteKey(string $roomName): string
    {
        return 'call:node-route:' . $roomName;
    }
}
