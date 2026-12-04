<?php

namespace app\controller;

use app\service\MineLedger;
use app\service\OrdinaryPackets;
use think\facade\Db;
use think\facade\Log;
use think\Request;

final class OrdinaryPacketController
{
    public function send(Request $request)
    {
        return $this->respond(fn () => OrdinaryPackets::send((string)$request->userId, $request->post()));
    }

    public function claim(Request $request)
    {
        return $this->respond(fn () => OrdinaryPackets::claim((string)$request->post('packet_id', ''), (string)$request->userId));
    }

    public function detail(Request $request)
    {
        return $this->respond(fn () => OrdinaryPackets::detail((string)$request->get('packet_id', ''),
            (string)$request->userId, (bool)$request->get('summary', false)));
    }

    public function balance(Request $request)
    {
        return $this->respond(fn () => [
            'balance' => (string)(Db::table('mine_accounts')->where('owner_key', MineLedger::user((string)$request->userId))
                ->value('balance') ?? '0.00'),
            'currency' => 'USDT',
        ]);
    }

    public function notices(Request $request)
    {
        return $this->respond(fn () => Db::table('ordinary_packets')->where('sender_id', (string)$request->userId)
            ->where('refund_reason', 'dismissed')->where('refunded', '>', 0)
            ->order('refunded_at', 'desc')->limit(20)->field('id,refunded,refunded_at')->select()->toArray());
    }

    private function respond(callable $action)
    {
        try {
            return json(['code' => 0, 'data' => $action()]);
        } catch (\DomainException|\InvalidArgumentException|\OverflowException $error) {
            return json(['code' => $error->getCode() === 429 ? 429 : 1001, 'msg' => $error->getMessage()]);
        } catch (\Throwable $error) {
            Log::error('Ordinary packet request failed', ['exception' => get_class($error), 'code' => $error->getCode()]);
            return json(['code' => 500, 'msg' => '红包服务暂不可用']);
        }
    }
}
