<?php
// 路由文件 - ThinkPHP 内置服务器使用
if (is_file(__DIR__ . '/' . $_SERVER['REQUEST_URI'])) {
    return false;
}
require __DIR__ . '/index.php';
