<?php

// 全局中间件定义
return [
    // CORS 跨域（必须在最前面）
    \app\middleware\Cors::class,
];
