<?php

namespace app\service;

use OpenImSdk\Core\Config;
use think\facade\Db;

final class OrdinaryPublication
{
    private const PREFIX = 'ordinary';
    private const REJECTED = [1001, 1002, 1101, 1201, 1203, 1204, 1302, 1303, 1402, 1403, 80000];

    public static function publish(string $id): void
    {
        $packet = OrdinaryPackets::packet($id);
        if ($packet['status'] !== 'publishing' || $packet['attempted_at']) return;
        $token = null;
        if (!($packet['group_id'] && OrdinaryPackets::dismissed($packet['group_id']))) {
            try {
                $token = MinePublication::token();
            } catch (\Throwable) {
                // Before contacting OpenIM, this request is safe to try again.
            }
            if (!$token && strtotime($packet['created_at'] . ' UTC') > time() - MinePublication::RETRY_SECONDS) return;
        }
        $started = MinePackets::now();
        $changed = Db::table('ordinary_packets')->where('id', $id)->where('status', 'publishing')
            ->whereNull('attempted_at')->update(['attempted_at' => $started, 'last_checked_at' => $started]);
        if (!$changed) return;
        if (!$token) {
            self::fail($id, '红包卡片未发送');
            return;
        }
        $card = [
            'type' => 'ordinary_red_packet', 'packet_id' => $id, 'greeting' => $packet['greeting'],
            'signature' => self::signature($packet),
        ];
        $payload = [
            'sendID' => $packet['sender_id'], 'senderNickname' => $packet['sender_name'],
            'groupID' => $packet['group_id'] ?? '', 'recvID' => $packet['recipient_id'] ?? '',
            'sessionType' => $packet['group_id'] ? 3 : 1, 'senderPlatformID' => 5, 'contentType' => 110,
            'content' => ['data' => json_encode($card, JSON_THROW_ON_ERROR), 'description' => 'USDT红包'],
            'offlinePushInfo' => ['title' => 'USDT红包', 'desc' => '收到一个USDT红包'],
        ];
        try {
            $result = MinePublication::call('/msg/send_msg', $id, $token, $payload, self::PREFIX);
            $code = $result['errCode'] ?? null;
            if ($code === 1303 && !$packet['group_id'] && $packet['recipient_id']) {
                OpenImService::ensureFriends($packet['sender_id'], $packet['recipient_id']);
                $result = MinePublication::call('/msg/send_msg', $id, $token, $payload, self::PREFIX);
                $code = $result['errCode'] ?? null;
            }
            if ($code === 0) {
                self::confirm($packet, (int)($result['data']['sendTime'] ?? 0), $started);
                return;
            }
            if (in_array($code, self::REJECTED, true)) {
                self::fail($id, '当前会话无法发送红包');
                return;
            }
        } catch (\Throwable $error) {
            if (in_array($error->getCode(), [CURLE_COULDNT_RESOLVE_HOST, CURLE_COULDNT_CONNECT], true)) {
                self::fail($id, '未连接到消息服务');
                return;
            }
        }
        Db::table('ordinary_packets')->where('id', $id)->where('status', 'publishing')->update([
            'status' => 'publish_unknown', 'publish_error' => '卡片发送结果待核对',
        ]);
    }

    public static function reconcile(string $id, bool $allowSend = true): void
    {
        $packet = OrdinaryPackets::packet($id);
        if (!in_array($packet['status'], ['publishing', 'publish_unknown'], true)) return;
        if (!$packet['attempted_at']) {
            if ($allowSend) self::publish($id);
            return;
        }
        Db::table('ordinary_packets')->where('id', $id)->update(['last_checked_at' => MinePackets::now()]);
        $result = MinePublication::call('/msg/check_msg_is_send_success', $id, MinePublication::token(), [], self::PREFIX);
        if (($result['errCode'] ?? null) === 0 && (int)($result['data']['status'] ?? 0) === 2) {
            self::confirm($packet, (int)($result['data']['sendTime'] ?? 0), $packet['attempted_at']);
        } else {
            Db::table('ordinary_packets')->where('id', $id)->where('status', 'publishing')->update([
                'status' => 'publish_unknown', 'publish_error' => '卡片发送结果待核对',
            ]);
        }
    }

    public static function observe(array $payload): void
    {
        if ((int)($payload['contentType'] ?? 0) !== 110) return;
        $content = json_decode((string)($payload['content'] ?? ''), true);
        $card = json_decode((string)($content['data'] ?? $content['Data'] ?? ''), true);
        $id = $card['packet_id'] ?? '';
        if (($card['type'] ?? '') !== 'ordinary_red_packet' || !is_string($id) || !preg_match('/^[a-f0-9]{32}$/D', $id)) return;
        $packet = Db::table('ordinary_packets')->where('id', $id)->find();
        if (!$packet || !$packet['attempted_at'] || $packet['sender_id'] !== ($payload['sendID'] ?? '')
            || ($packet['group_id'] ? $packet['group_id'] !== ($payload['groupID'] ?? '')
                : $packet['recipient_id'] !== ($payload['recvID'] ?? ''))
            || !hash_equals(self::signature($packet), (string)($card['signature'] ?? ''))) return;
        self::confirm($packet, (int)($payload['sendTime'] ?? 0), $packet['attempted_at']);
    }

    private static function signature(array $packet): string
    {
        OpenImService::init();
        return hash_hmac('sha256', implode(':', [$packet['id'], $packet['sender_id'], $packet['group_id'], $packet['recipient_id']]), Config::getSecret());
    }

    private static function confirm(array $packet, int $milliseconds, string $fallback): void
    {
        $timestamp = $milliseconds > 0 ? intdiv($milliseconds, 1000) : strtotime($fallback . ' UTC');
        Db::table('ordinary_packets')->where('id', $packet['id'])->whereIn('status', ['publishing', 'publish_unknown'])
            ->update([
                'status' => 'open', 'publish_error' => null, 'published_at' => gmdate('Y-m-d H:i:s', $timestamp),
                'expires_at' => gmdate('Y-m-d H:i:s', $timestamp + OrdinaryPackets::TTL),
            ]);
    }

    private static function fail(string $id, string $message): void
    {
        Db::table('ordinary_packets')->where('id', $id)->whereIn('status', ['publishing', 'publish_unknown'])
            ->update(['status' => 'publish_failed', 'publish_error' => $message]);
        OrdinaryPackets::refund($id);
    }
}
