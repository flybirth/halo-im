<?php

/**
 * LiveKit configuration and routable media-node pool.
 *
 * LIVEKIT_NODES_JSON accepts an array of nodes. Each node may contain:
 * id, api_url, client_path/client_url, key, secret, weight, priority,
 * enabled and fallback.
 */
$key = env('LIVEKIT_KEY', 'CHANGE_ME_LIVEKIT_KEY');
$secret = env('LIVEKIT_SECRET', 'CHANGE_ME_LIVEKIT_SECRET');
$nodes = json_decode((string) env('LIVEKIT_NODES_JSON', ''), true);

if (!is_array($nodes) || empty($nodes)) {
    // CN2 fallback nodes must be explicitly configured. Never silently route
    // a production call back to a media service on the application server.
    $nodes = [];
}

return [
    'key' => $key,
    'secret' => $secret,
    'nodes' => $nodes,
    // CN2 is an operator-enabled emergency path, never an implicit client
    // fallback. Keep it disabled unless the primary Tencent route is being
    // actively incident-managed.
    'fallback_enabled' => filter_var(env('LIVEKIT_FALLBACK_ENABLED', false), FILTER_VALIDATE_BOOLEAN),
    'health_cache_seconds' => intval(env('LIVEKIT_HEALTH_CACHE_SECONDS', 10)),
    'health_timeout_ms' => intval(env('LIVEKIT_HEALTH_TIMEOUT_MS', 900)),
    'room_route_ttl' => intval(env('LIVEKIT_ROOM_ROUTE_TTL', 14400)),
    'verify_signature' => env('LIVEKIT_VERIFY_SIGNATURE', false),
];
