<?php

namespace app\middleware;

use think\facade\Db;
use think\Request;
use think\Response;

class AdminOperationLog
{
    public function handle(Request $request, \Closure $next): Response
    {
        $startedAt = microtime(true);
        $response = $next($request);

        // 只记录写操作
        if ($request->method(true) !== 'GET') {
            try {
                $url = $request->url();
                // 从 URL 中解析模块名：admin/api/{module}/{action}
                $parts = explode('/', trim($request->pathinfo(), '/'));
                $module = $parts[2] ?? 'unknown';
                $action = $parts[3] ?? 'unknown';

                $params = $this->sanitize((array)$request->post());
                $payload = $this->responsePayload($response);
                $resultCode = isset($payload['code']) && is_numeric($payload['code']) ? (int)$payload['code'] : $response->getCode();
                $target = $this->target($module, $params);

                Db::table('admin_logs')->insert([
                    'admin_id' => $request->admin_id ?? 0,
                    'module' => $module,
                    'action' => $action,
                    'target_type' => $target['type'],
                    'target_id' => $target['id'],
                    'reason' => mb_substr(trim((string)($params['reason'] ?? '')), 0, 255),
                    'method' => $request->method(true),
                    'url' => $url,
                    'params' => json_encode($params, JSON_UNESCAPED_UNICODE),
                    'result_code' => $resultCode,
                    'success' => ($response->getCode() < 400 && $resultCode === 0) ? 1 : 0,
                    'duration_ms' => max(0, (int)round((microtime(true) - $startedAt) * 1000)),
                    'ip' => $request->ip(),
                    'user_agent' => mb_substr((string)$request->header('User-Agent'), 0, 500),
                ]);
            } catch (\Exception $e) {
                // 日志记录失败不影响主流程
                \think\facade\Log::error('AdminLog write failed: ' . $e->getMessage());
            }
        }

        return $response;
    }

    private function sanitize(array $params): array
    {
        $sensitive = ['password', 'old_password', 'new_password', 'token', 'authorization', 'secret', 'api_key'];
        foreach ($params as $key => $value) {
            if (in_array(strtolower((string)$key), $sensitive, true)) {
                $params[$key] = '[REDACTED]';
            } elseif (is_array($value)) {
                $params[$key] = $this->sanitize($value);
            }
        }
        return $params;
    }

    private function responsePayload(Response $response): array
    {
        $content = $response->getContent();
        if (!is_string($content) || $content === '') return [];
        $decoded = json_decode($content, true);
        return is_array($decoded) ? $decoded : [];
    }

    private function target(string $module, array $params): array
    {
        $candidates = [
            'user' => ['user_id', 'id'], 'group' => ['group_id', 'id'],
            'invite' => ['code', 'id'], 'client' => ['id', 'build_number'],
            'discover' => ['id', 'source_id'], 'admin' => ['id', 'admin_id'],
            'role' => ['role_id', 'id'], 'content' => ['id', 'report_id', 'feedback_id'],
        ];
        foreach ($candidates[$module] ?? ['id'] as $key) {
            if (isset($params[$key]) && is_scalar($params[$key])) {
                return ['type' => $module, 'id' => mb_substr((string)$params[$key], 0, 128)];
            }
        }
        return ['type' => $module, 'id' => null];
    }
}
