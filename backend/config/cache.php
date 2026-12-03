<?php

return [
    'default' => 'redis',
    'stores'  => [
        'file' => [
            'type'   => 'File',
            'path'   => runtime_path() . 'cache/',
            'expire' => 0,
        ],
        'redis' => [
            'type'     => 'redis',
            'host'     => env('redis.host', '127.0.0.1'),
            'port'     => env('redis.port', 6379),
            'password' => env('redis.password', '123456'),
            'select'   => env('redis.select', 0),
            'timeout'    => 0,
            'persistent' => false,
            'prefix'     => 'openim:',
        ],
    ],
];
