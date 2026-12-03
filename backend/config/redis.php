<?php

return [
    'host'       => env('redis.host', '127.0.0.1'),
    'port'       => env('redis.port', 6379),
    'password'   => env('redis.password', '123456'),
    'select'     => env('redis.select', 0),
    'timeout'    => 0,
    'expire'     => 0,
    'persistent' => false,
    'prefix'     => 'openim:',
];
