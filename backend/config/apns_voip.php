<?php

return [
    // A missing migration/key must never break calls; callers fall back to
    // the existing OpenIM offline notification path.
    'enabled' => env('APNS_VOIP_ENABLED', true),
    'team_id' => env('APNS_VOIP_TEAM_ID', '9S9BC278HN'),
    'key_id' => env('APNS_VOIP_KEY_ID', 'HXZ3WRH436'),
    'bundle_id' => env('APNS_VOIP_BUNDLE_ID', 'top.haloim.app'),
    'auth_key_path' => env('APNS_VOIP_AUTH_KEY_PATH', '/run/secrets/apns_auth_key'),
    'production' => env('APNS_VOIP_PRODUCTION', true),
    'timeout_seconds' => env('APNS_VOIP_TIMEOUT_SECONDS', 8),
    'call_ttl_seconds' => env('APNS_VOIP_CALL_TTL_SECONDS', 60),
];
