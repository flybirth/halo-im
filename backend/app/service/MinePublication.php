<?php

namespace app\service;

use OpenImSdk\Core\Config;
use OpenImSdk\Core\Utils;
use think\facade\Db;
use think\facade\Log;

final class MinePublication
{
    public const RETRY_SECONDS = 120;

    public static function publish(string $id, bool $manualRetry = false): void
    {
        $packet = MinePackets::packet($id);
        if (!in_array($packet['status'], ['publishing', 'publish_failed'], true) || (int)$packet['publish_attempted'] !== 0) return;
        if (!$manualRetry && $packet['created_at'] <= self::retryCutoff()) return;
        try {
            $token = self::token();
        } catch (\Throwable $error) {
            Db::table('mine_packets')->where('id', $id)->where('publish_attempted', 0)
                ->whereIn('status', ['publishing', 'publish_failed'])->update(['publish_error' => '等待 OpenIM 授权']);
            return;
        }
        $attempt = Db::table('mine_packets')->where('id', $id)->whereIn('status', ['publishing', 'publish_failed'])
            ->where('publish_attempted', 0);
        if (!$manualRetry) $attempt->where('created_at', '>', self::retryCutoff());
        $changed = $attempt->update(['status' => 'publishing', 'publish_attempted' => 1,
                'attempted_at' => MinePackets::now(), 'publish_error' => null]);
        if (!$changed) return;

        $rule = json_decode($packet['rule_snapshot'], true, 512, JSON_THROW_ON_ERROR);
        $card = [
            'type' => 'mine_red_packet', 'packet_id' => $id, 'group_id' => $packet['group_id'],
            'amount' => (string)$packet['original'], 'shares' => $rule['shares'],
            'mines' => json_decode($packet['mines'], true), 'odds' => $rule['odds'],
            'signature' => self::signature($packet),
        ];
        try {
            $result = self::call('/msg/send_msg', $id, $token, [
                'sendID' => $packet['sender_id'], 'senderNickname' => $packet['sender_name'],
                'groupID' => $packet['group_id'], 'sessionType' => 3, 'senderPlatformID' => 5, 'contentType' => 110,
                'content' => ['data' => json_encode($card, JSON_THROW_ON_ERROR), 'description' => '群红包'],
                'offlinePushInfo' => ['title' => '群红包', 'desc' => '收到一个群红包'],
            ]);
            if (($result['errCode'] ?? null) === 0 && is_array($result['data'] ?? null)) {
                self::confirm($id, (int)($result['data']['sendTime'] ?? 0));
                return;
            }
            self::error($id, 'OpenIM 未确认卡片发布，等待核对', true);
        } catch (\Throwable $error) {
            $notSent = in_array($error->getCode(), [CURLE_COULDNT_RESOLVE_HOST, CURLE_COULDNT_CONNECT], true);
            self::error($id, $notSent ? '未连接到 OpenIM' : '发送超时或结果未知，等待核对', !$notSent);
        }
    }

    public static function token(): string
    {
        OpenImService::init();
        $token = Utils::getAdminToken();
        if (!$token) throw new \RuntimeException('OpenIM unavailable');
        return $token;
    }

    public static function call(string $path, string $id, string $token, array $data, string $prefix = 'mines'): array
    {
        $curl = curl_init(rtrim(Config::getHost(), '/') . $path);
        curl_setopt_array($curl, [
            CURLOPT_POST => true, CURLOPT_RETURNTRANSFER => true, CURLOPT_CONNECTTIMEOUT => 2, CURLOPT_TIMEOUT => 6,
            CURLOPT_HTTPHEADER => ['Content-Type: application/json', "token: $token", "operationID: $prefix-$id"],
            CURLOPT_POSTFIELDS => json_encode((object)$data, JSON_THROW_ON_ERROR),
        ]);
        try {
            $body = curl_exec($curl);
            if ($body === false) throw new \RuntimeException('OpenIM request failed', curl_errno($curl));
            return json_decode($body, true, 512, JSON_THROW_ON_ERROR);
        } finally {
            curl_close($curl);
        }
    }

    public static function reconcile(string $id, bool $retry = false, bool $allowSend = true): void
    {
        $packet = MinePackets::packet($id);
        if (!in_array($packet['status'], ['publishing','publish_failed','publish_unknown'], true)) return;
        if (!(int)$packet['publish_attempted']) {
            if ($allowSend && ($retry || $packet['created_at'] > self::retryCutoff())) {
                self::publish($id, $retry);
            } elseif ($packet['created_at'] <= self::retryCutoff()) {
                Db::table('mine_packets')->where('id', $id)->where('status', 'publishing')->where('publish_attempted', 0)
                    ->update(['status' => 'publish_failed', 'publish_error' => $packet['publish_error'] ?? '发布重试窗口结束']);
            }
            return;
        }
        try {
            $result = self::call('/msg/check_msg_is_send_success', $id, self::token(), []);
            if (($result['errCode'] ?? null) === 0 && (int)($result['data']['status'] ?? 0) === 2) {
                self::confirm($id, 0);
                return;
            }
        } catch (\Throwable $error) {
            Log::warning('Mine packet reconciliation unavailable', ['packet_id' => $id]);
        }
        if ($packet['created_at'] <= self::retryCutoff()) {
            Db::table('mine_packets')->where('id', $id)->where('status', 'publishing')->update([
                'status' => 'publish_unknown', 'publish_error' => '发布结果未知，请核对',
            ]);
        }
    }

    private static function retryCutoff(): string
    {
        return gmdate('Y-m-d H:i:s', time() - self::RETRY_SECONDS);
    }

    public static function observe(array $payload): void
    {
        if ((int)($payload['contentType'] ?? 0) !== 110) return;
        $content = json_decode((string)($payload['content'] ?? ''), true);
        $card = json_decode((string)($content['data'] ?? $content['Data'] ?? ''), true);
        $id = (string)($card['packet_id'] ?? '');
        if (($card['type'] ?? '') !== 'mine_red_packet' || !preg_match('/^[a-f0-9]{32}$/D', $id)) return;
        $packet = Db::table('mine_packets')->where('id', $id)->find();
        if (!$packet || $packet['group_id'] !== ($payload['groupID'] ?? '') ||
            $packet['sender_id'] !== ($payload['sendID'] ?? '') ||
            !hash_equals(self::signature($packet), (string)($card['signature'] ?? ''))) return;
        self::confirm($id, (int)($payload['sendTime'] ?? 0));
    }

    private static function signature(array $packet): string
    {
        OpenImService::init();
        return hash_hmac('sha256', implode(':', [$packet['id'], $packet['group_id'], $packet['sender_id']]), Config::getSecret());
    }

    private static function confirm(string $id, int $sent): void
    {
        $packet = MinePackets::packet($id);
        $rule = json_decode($packet['rule_snapshot'], true, 512, JSON_THROW_ON_ERROR);
        $published = $sent > 0 ? intdiv($sent, 1000) : strtotime(($packet['attempted_at'] ?? $packet['created_at']) . ' UTC');
        Db::table('mine_packets')->where('id', $id)->whereIn('status', ['publishing', 'publish_unknown'])->where('publish_attempted', 1)
            ->update(['status' => 'open', 'published_at' => gmdate('Y-m-d H:i:s', $published),
                'expires_at' => gmdate('Y-m-d H:i:s', $published + $rule['ttl_seconds']), 'publish_error' => null]);
    }

    private static function error(string $id, string $message, bool $unknown): void
    {
        $statuses = $unknown ? ['publishing'] : ['publishing', 'publish_unknown'];
        Db::table('mine_packets')->where('id', $id)->where('publish_attempted', 1)->whereIn('status', $statuses)->update([
            'status' => $unknown ? 'publishing' : 'publish_failed', 'publish_attempted' => (int)$unknown, 'publish_error' => $message,
        ]);
    }
}
