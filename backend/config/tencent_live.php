<?php

// Select a complete namespace, never combine a LIVE id with a CLOUD key.
// A partially supplied LIVE pair fails closed instead of using another account.
$liveSecretId = trim((string) env('TENCENT_LIVE_SECRET_ID', ''));
$liveSecretKey = trim((string) env('TENCENT_LIVE_SECRET_KEY', ''));
$credentialPrefix = ($liveSecretId !== '' || $liveSecretKey !== '') ? 'TENCENT_LIVE_' : 'TENCENT_CLOUD_';

return [
    'enabled' => filter_var(env('TENCENT_LIVE_ENABLED', false), FILTER_VALIDATE_BOOLEAN),
    'playback_domain' => trim((string) env('TENCENT_LIVE_PLAYBACK_DOMAIN', '')),
    'playback_domain_xansbk' => trim((string) env('TENCENT_LIVE_PLAYBACK_DOMAIN_XANSBK', '')),
    'app_name' => trim((string) env('TENCENT_LIVE_APP_NAME', 'live')),
    'scheme' => trim((string) env('TENCENT_LIVE_SCHEME', 'webrtc')) ?: 'webrtc',
    // Keep the playback key server-side. When configured, every playback URL
    // is signed with a short-lived txSecret/txTime pair.
    'auth_key' => trim((string) env('TENCENT_LIVE_AUTH_KEY', '')),
    'auth_ttl' => max(300, (int) env('TENCENT_LIVE_AUTH_TTL', 3600)),
    // Read-only DescribeLiveStreamState needs Cloud API credentials and the
    // push domain; neither may be inferred from playback/TRTC secrets.
    'push_domain' => trim((string) env('TENCENT_LIVE_PUSH_DOMAIN', '')),
    'secret_id' => trim((string) env($credentialPrefix . 'SECRET_ID', '')),
    'secret_key' => trim((string) env($credentialPrefix . 'SECRET_KEY', '')),
    'secret_token' => trim((string) env($credentialPrefix . 'TOKEN', '')),
    'state_query_timeout' => max(1, min(5, (int) env('TENCENT_LIVE_STATE_QUERY_TIMEOUT', 5))),
];
