<?php

return [
    'default' => 'single',
    'channels' => [
        'single' => [
            'driver' => 'single',
            'file' => runtime_path() . 'log' . DIRECTORY_SEPARATOR . date('Y-m-d') . '.log',
        ],
    ],
];
