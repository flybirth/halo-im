<?php

namespace app\controller;

use app\service\MediaReplicaException;
use app\service\MediaReplicaService;
use think\facade\Log;
use think\Request;
use think\Response;

class MediaObjectController
{
    public function preflight(Request $request): Response
    {
        return response('', 204)->header($this->cors($request));
    }

    public function partLimit(Request $request): Response
    {
        return $this->guard($request, function (string $userId) {
            unset($userId);
            return MediaReplicaService::partLimit();
        });
    }

    public function partSize(Request $request): Response
    {
        return $this->guard($request, function (string $userId) use ($request) {
            unset($userId);
            $payload = $this->payload($request);
            $size = $payload['size'] ?? 0;
            if (!is_int($size) && !is_float($size) && !is_string($size)) {
                throw new \InvalidArgumentException('size must be greater than 0');
            }
            return MediaReplicaService::partSizeOf((int)$size);
        });
    }

    public function initiate(Request $request): Response
    {
        return $this->guard($request, function (string $userId) use ($request) {
            return MediaReplicaService::initiate($userId, $this->payload($request), $this->urlPrefix($request));
        });
    }

    public function authSign(Request $request): Response
    {
        return $this->guard($request, function (string $userId) use ($request) {
            unset($userId);
            return MediaReplicaService::authSign($this->payload($request));
        });
    }

    public function complete(Request $request): Response
    {
        return $this->guard($request, function (string $userId) use ($request) {
            return MediaReplicaService::complete($userId, $this->payload($request), $this->urlPrefix($request));
        });
    }

    public function read(Request $request): Response
    {
        $headers = $this->cors($request) + [
            'X-Content-Type-Options' => 'nosniff',
            'Content-Type' => 'text/plain; charset=utf-8',
        ];
        try {
            $voice = MediaReplicaService::voicePlayback(
                $this->objectName($request),
                (string)$request->host(),
                (string)$request->header('range', '')
            );
            if (is_array($voice)) {
                return $this->voiceResponse($request, $voice, $headers);
            }
            $url = MediaReplicaService::readUrl($this->objectName($request), (string)$request->host(), $request->get());
            if ($url === null) {
                return response('not found', 404)->header($headers);
            }
            return redirect($url, 302)->header($this->cors($request) + [
                'Referrer-Policy' => 'no-referrer',
            ]);
        } catch (\InvalidArgumentException $e) {
            return response('bad request', 400)->header($headers);
        } catch (\Throwable $e) {
            Log::error('media replica read failed: ' . $e->getMessage());
            return response('unavailable', 500)->header($headers);
        }
    }

    /**
     * @param array{status:int,redirect:string,body:string,content_range:string} $voice
     * @param array<string, string> $headers
     */
    private function voiceResponse(Request $request, array $voice, array $headers): Response
    {
        if ($voice['status'] === 302) {
            return redirect($voice['redirect'], 302)->header($this->cors($request) + [
                'Referrer-Policy' => 'no-referrer',
            ]);
        }
        if ($voice['status'] === 404) {
            return response('not found', 404)->header($headers);
        }
        $audio = $this->cors($request) + [
            'Content-Type' => 'audio/mpeg',
            'Accept-Ranges' => 'bytes',
            'Content-Disposition' => 'inline; filename="voice.mp3"',
            'X-Content-Type-Options' => 'nosniff',
        ];
        if ($voice['content_range'] !== '') {
            $audio['Content-Range'] = $voice['content_range'];
        }
        return response($voice['body'], $voice['status'])->header($audio);
    }

    private function guard(Request $request, callable $action): Response
    {
        try {
            $data = $action(MediaReplicaService::userIdFromToken((string)$request->header('token', '')));
            return json(['errCode' => 0, 'errMsg' => '', 'errDlt' => '', 'data' => $data])->header($this->cors($request));
        } catch (MediaReplicaException $e) {
            return json(['errCode' => $e->errCode(), 'errMsg' => $e->getMessage(), 'errDlt' => ''])->header($this->cors($request));
        } catch (\InvalidArgumentException $e) {
            return json(['errCode' => 1001, 'errMsg' => $e->getMessage(), 'errDlt' => ''])->header($this->cors($request));
        } catch (\Throwable $e) {
            Log::error('media replica upload failed: ' . $e->getMessage());
            return json(['errCode' => 500, 'errMsg' => 'server busy', 'errDlt' => ''])->header($this->cors($request));
        }
    }

    /** @return array<string, mixed> */
    private function payload(Request $request): array
    {
        $raw = trim((string)$request->getContent());
        if ($raw === '') {
            $post = $request->post();
            return is_array($post) ? $post : [];
        }
        $json = json_decode($raw, true);
        if (!is_array($json)) {
            throw new \InvalidArgumentException('invalid json');
        }
        return $json;
    }

    private function urlPrefix(Request $request): string
    {
        $scheme = strtolower((string)$request->header('x-forwarded-proto', 'https'));
        if ($scheme !== 'https' && $scheme !== 'http') {
            $scheme = 'https';
        }
        $host = strtolower((string)$request->host());
        if (!preg_match('/^[a-z0-9.-]+(?::\d+)?$/', $host)) {
            throw new \InvalidArgumentException('url prefix is invalid');
        }
        return $scheme . '://' . $host . '/object/';
    }

    private function objectName(Request $request): string
    {
        $path = ltrim((string)$request->pathinfo(), '/');
        if (!str_starts_with($path, 'object/')) {
            return '';
        }
        return rawurldecode(substr($path, strlen('object/')));
    }

    /** @return array<string, string> */
    private function cors(Request $request): array
    {
        $headers = [
            'Cache-Control' => 'no-store',
            'X-Media-Replica' => '1',
        ];
        $origin = (string)$request->header('origin', '');
        $originHost = parse_url($origin, PHP_URL_HOST);
        if (is_string($originHost) && $originHost !== '' && strcasecmp($originHost, (string)$request->host()) === 0) {
            $headers['Access-Control-Allow-Origin'] = $origin;
            $headers['Access-Control-Allow-Headers'] = 'token, operationID, Content-Type, X-Request-Api, Authorization';
            $headers['Access-Control-Allow-Methods'] = 'GET, POST, OPTIONS';
            $headers['Access-Control-Max-Age'] = '600';
            $headers['Vary'] = 'Origin';
        }
        return $headers;
    }
}
