<?php

return [
    // Only fixed official feeds from established publishers are accepted.
    // Each article link is checked against the matching host allowlist before it
    // can be stored or returned to a client.
    'sources' => [
        [
            'name' => 'CoinDesk',
            'feed_url' => 'https://www.coindesk.com/arc/outboundfeeds/rss',
            'allowed_hosts' => ['coindesk.com', 'www.coindesk.com'],
        ],
        [
            'name' => 'Cointelegraph',
            'feed_url' => 'https://cointelegraph.com/rss',
            'allowed_hosts' => ['cointelegraph.com', 'www.cointelegraph.com'],
        ],
        [
            'name' => 'Decrypt',
            'feed_url' => 'https://decrypt.co/feed',
            'allowed_hosts' => ['decrypt.co', 'www.decrypt.co'],
        ],
    ],
    'per_source_limit' => 3,
    'retained_articles' => 80,
    'api_limit' => 8,
    'http_timeout_seconds' => 15,
    'max_feed_bytes' => 2097152,
];
