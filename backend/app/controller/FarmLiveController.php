<?php

namespace app\controller;

use app\service\FarmLiveCatalog;
use app\service\FarmLiveEntryService;
use app\service\TencentLiveService;
use think\facade\Config;
use think\Request;

/** Farm pulls this. A wrong token looks like a missing page. */
class FarmLiveController
{
    public function current(Request $request)
    {
        if (!$this->allowed($request)) return $this->reply(['code' => 404, 'msg' => 'not found'], 404);
        try {
            return $this->reply(['code' => 0, 'data' => FarmLiveEntryService::window(time())]);
        } catch (\Throwable $e) {
            return $this->reply(['code' => 500, 'msg' => 'unavailable'], 500);
        }
    }

    public function rooms(Request $request)
    {
        if (!$this->allowed($request)) return $this->reply(['code' => 404, 'msg' => 'not found'], 404);
        try {
            return $this->reply(['code' => 0, 'data' => ['rooms' => FarmLiveCatalog::listRooms()]]);
        } catch (\Throwable $e) {
            return $this->reply(['code' => 500, 'msg' => 'unavailable'], 500);
        }
    }

    public function watch(Request $request)
    {
        if (!$this->allowed($request)) return $this->reply(['code' => 404, 'msg' => 'not found'], 404);
        $streamId = $this->streamId($request);
        $viewerId = FarmLiveCatalog::viewerId(trim((string)$request->header('x-farm-user-id')));
        if (!FarmLiveCatalog::validStreamId($streamId) || $viewerId === '') {
            return $this->reply(['code' => 400, 'msg' => 'not found'], 400);
        }
        try {
            $row = FarmLiveCatalog::load($streamId);
            if (!$row) return $this->reply(['code' => 404, 'msg' => 'not found'], 404);
            $active = (string)($row['status'] ?? '') === 'live';
            if ($active) FarmLiveCatalog::touch($streamId, $viewerId);
            else FarmLiveCatalog::leave($streamId, $viewerId);
            $url = '';
            if ($active) {
                $live = new TencentLiveService();
                if ($live->isAvailable()) $url = $live->playbackUrl($streamId, 'webrtc');
            }
            $sdkAppId = (int)Config::get('tencent_rtc.sdk_app_id', 0);
            return $this->reply(['code' => 0, 'data' => FarmLiveCatalog::watch($row, FarmLiveCatalog::viewerCount($streamId), $url, $sdkAppId)]);
        } catch (\Throwable $e) {
            return $this->reply(['code' => 500, 'msg' => 'unavailable'], 500);
        }
    }

    public function leave(Request $request)
    {
        if (!$this->allowed($request)) return $this->reply(['code' => 404, 'msg' => 'not found'], 404);
        $streamId = $this->streamId($request);
        $viewerId = FarmLiveCatalog::viewerId(trim((string)$request->header('x-farm-user-id')));
        if (!FarmLiveCatalog::validStreamId($streamId) || $viewerId === '') {
            return $this->reply(['code' => 400, 'msg' => 'not found'], 400);
        }
        try {
            FarmLiveCatalog::leave($streamId, $viewerId);
        } catch (\Throwable $e) {
            return $this->reply(['code' => 500, 'msg' => 'unavailable'], 500);
        }
        return $this->reply(['code' => 0, 'data' => ['ok' => true]]);
    }

    private function reply(array $payload, int $status = 200)
    {
        return response(FarmLiveCatalog::farmJson($payload), $status, ['Content-Type' => 'application/json; charset=utf-8']);
    }

    private function streamId(Request $request): string
    {
        $posted = trim((string)$request->post('streamId', ''));
        if ($posted !== '') return $posted;
        $body = json_decode((string)$request->getContent(), true);
        return is_array($body) ? trim((string)($body['streamId'] ?? '')) : '';
    }

    private function allowed(Request $request): bool
    {
        $expected = FarmLiveEntryService::token();
        $given = trim((string)$request->header('x-farm-live-token'));
        return $expected !== '' && $given !== '' && hash_equals($expected, $given);
    }
}
