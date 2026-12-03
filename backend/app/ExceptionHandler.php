<?php

namespace app;

use think\exception\Handle;
use Throwable;

class ExceptionHandler extends Handle
{
    public function render($request, Throwable $e): \think\Response
    {
        $response = parent::render($request, $e);

        // 从请求中间件数据中获取 CORS origin
        $data = $request->getMiddlewareData() ?: [];
        $origin = $data['cors_origin'] ?? '';

        if ($origin) {
            $response->header([
                'Access-Control-Allow-Origin'      => $origin,
                'Access-Control-Allow-Methods'     => 'GET, POST, PUT, DELETE, OPTIONS',
                'Access-Control-Allow-Headers'     => 'Content-Type, Authorization, X-Requested-With, Accept, Origin, X-App-Language',
                'Access-Control-Allow-Credentials' => 'true',
                'Access-Control-Max-Age'           => 86400,
            ]);
        }

        return $response;
    }
}
