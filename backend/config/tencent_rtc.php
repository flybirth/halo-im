<?php

return [
    'enabled' => filter_var(env('TENCENT_RTC_ENABLED', false), FILTER_VALIDATE_BOOLEAN),
    'sdk_app_id' => intval(env('TENCENT_RTC_SDK_APP_ID', 0)),
    'secret_key' => (string) env('TENCENT_RTC_SECRET_KEY', ''),
    'user_sig_ttl' => max(300, intval(env('TENCENT_RTC_USER_SIG_TTL', 3600))),
];
