<?php

namespace app\controller;

use app\service\MediaStorageService;
use think\facade\Log;
use think\Request;
use think\Response;

class MediaController
{
    public function avatar(Request $request): Response
    {
        try {
            $asset = MediaStorageService::getAvatar((string)$request->get('id', ''));
            $headers = [
                'Content-Type' => $asset['content_type'],
                'Cache-Control' => 'public, max-age=31536000, immutable',
                'X-Content-Type-Options' => 'nosniff',
                'Content-Security-Policy' => "default-src 'none'; sandbox",
            ];
            if ($asset['content_length'] > 0) {
                $headers['Content-Length'] = (string)$asset['content_length'];
            }
            if ($asset['etag'] !== '') {
                $headers['ETag'] = $asset['etag'];
            }
            if ($asset['last_modified'] instanceof \DateTimeInterface) {
                $headers['Last-Modified'] = $asset['last_modified']->format('D, d M Y H:i:s') . ' GMT';
            }
            return Response::create($asset['body'], 'html', 200)->header($headers);
        } catch (\Throwable $e) {
            Log::warning('Avatar media read failed: ' . get_class($e));
            return Response::create('', 'html', 404)->header([
                'Cache-Control' => 'no-store',
                'X-Content-Type-Options' => 'nosniff',
            ]);
        }
    }

    public function discover(Request $request): Response
    {
        try {
            $asset = MediaStorageService::getDiscover((string)$request->get('id', ''));
            $headers = [
                'Content-Type' => $asset['content_type'],
                'Cache-Control' => 'public, max-age=31536000, immutable',
                'X-Content-Type-Options' => 'nosniff',
                'Content-Security-Policy' => "default-src 'none'; sandbox",
            ];
            if ($asset['content_length'] > 0) {
                $headers['Content-Length'] = (string)$asset['content_length'];
            }
            if ($asset['etag'] !== '') {
                $headers['ETag'] = $asset['etag'];
            }
            if ($asset['last_modified'] instanceof \DateTimeInterface) {
                $headers['Last-Modified'] = $asset['last_modified']->format('D, d M Y H:i:s') . ' GMT';
            }
            return Response::create($asset['body'], 'html', 200)->header($headers);
        } catch (\Throwable $e) {
            Log::warning('Discover media read failed: ' . get_class($e));
            return Response::create('', 'html', 404)->header([
                'Cache-Control' => 'no-store',
                'X-Content-Type-Options' => 'nosniff',
            ]);
        }
    }
}
