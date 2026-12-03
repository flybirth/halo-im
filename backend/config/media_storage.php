<?php

return [
    'driver' => strtolower(trim((string)env('MEDIA_STORAGE_DRIVER', 'local'))),
    'avatar_public_url' => rtrim((string)env(
        'MEDIA_AVATAR_PUBLIC_URL',
        'https://linkx.buzz/front/api/media/avatar'
    ), '/'),
    'discover_public_url' => rtrim((string)env(
        'MEDIA_DISCOVER_PUBLIC_URL',
        'https://linkx.buzz/front/api/media/discover'
    ), '/'),
    'url_signing_secret' => (string)env('MEDIA_URL_SIGNING_SECRET', ''),
    's3' => [
        'bucket' => trim((string)env('AWS_S3_MEDIA_BUCKET', '')),
        'region' => trim((string)env('AWS_S3_MEDIA_REGION', 'ap-east-1')),
        'endpoint' => rtrim(trim((string)env('AWS_S3_MEDIA_ENDPOINT', '')), '/'),
        'path_style' => filter_var(env('AWS_S3_MEDIA_PATH_STYLE', false), FILTER_VALIDATE_BOOLEAN),
    ],
];
