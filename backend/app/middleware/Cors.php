<?php

namespace app\middleware;

use think\Request;
use think\Response;

class Cors
{
    public function handle(Request $request, \Closure $next): Response
    {
        // 预检请求直接返回
        if ($request->method(true) === 'OPTIONS') {
            $response = Response::create('', 'html', 204);
        } else {
            $response = $next($request);
        }

        $origin = $request->header('Origin', '');
        $allowedOrigins = env('cors.allowed_origins', '*');

        if ($allowedOrigins === '*') {
            $allowOrigin = '*';
        } else {
            $origins = array_map('trim', explode(',', $allowedOrigins));
            $allowOrigin = in_array($origin, $origins) ? $origin : '';
        }

        if (!$allowOrigin) {
            return $response;
        }

        $response->header([
            'Access-Control-Allow-Origin'      => $allowOrigin,
            'Access-Control-Allow-Methods'     => 'GET, POST, PUT, DELETE, OPTIONS',
            'Access-Control-Allow-Headers'     => 'Content-Type, Authorization, X-Requested-With, Accept, Origin, X-App-Language',
            'Access-Control-Allow-Credentials' => 'true',
            'Access-Control-Max-Age'           => 86400,
        ]);

        return $response;
    }
}
