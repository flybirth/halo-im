<?php

namespace app\controller;

use app\service\OpenImWebhookService;
use think\facade\Log;
use think\Request;

class OpenImWebhookController
{
    public function handle(Request $request)
    {
        $command = (string)$request->param('command', '');
        $body = $request->getContent();
        $payload = json_decode($body, true);

        if (!$command) {
            return json(['errCode' => 1001, 'errMsg' => 'missing command']);
        }

        if (!is_array($payload)) {
            return json(['errCode' => 1002, 'errMsg' => 'invalid json payload']);
        }

        if (!$this->verifySecret($request)) {
            Log::warning('OpenIM webhook secret verification failed', ['command' => $command]);
            return json(['errCode' => 1003, 'errMsg' => 'unauthorized'], 403);
        }

        $event = null;
        try {
            $operationId = (string)($request->header('operationID') ?: ($payload['operationID'] ?? ''));
            $payloadHash = hash('sha256', $command . '|' . $body);
            $event = OpenImWebhookService::beginEvent($command, $operationId, $payloadHash, $body);

            $isBeforeCallback = str_starts_with($command, 'callbackBefore');
            if (!$event['should_process'] && !$isBeforeCallback) {
                return json(['errCode' => 0, 'errMsg' => 'ok']);
            }

            $response = OpenImWebhookService::handle($command, $payload);
            OpenImWebhookService::markDone((int)$event['id']);

            return json($response);
        } catch (\Throwable $e) {
            if (isset($event['id'])) {
                OpenImWebhookService::markFailed((int)$event['id'], $e->getMessage());
            }
            Log::error('OpenIM webhook failed: ' . $e->getMessage(), [
                'command' => $command,
                'payload' => $payload,
            ]);

            return json(['errCode' => 500, 'errMsg' => $e->getMessage()]);
        }
    }

    private function verifySecret(Request $request): bool
    {
        $secret = (string)env('openim.webhook_secret', '');
        if ($secret === '') {
            return true;
        }

        $given = (string)(
            $request->header('X-OpenIM-Webhook-Secret')
            ?: $request->get('token', '')
        );

        return $given !== '' && hash_equals($secret, $given);
    }
}
