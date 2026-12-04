<?php

namespace app\command;

use app\service\OpenImService;
use think\console\Command;
use think\console\Input;
use think\console\Output;
use think\facade\Db;
use think\facade\Log;

class ResendMessages extends Command
{
    protected function configure()
    {
        $this->setName('resend:messages')
            ->setDescription('Resend failed messages');
    }

    protected function execute(Input $input, Output $output)
    {
        $messages = Db::table('messages')
            ->where('status', 0)
            ->where('retry_count', '<', 3)
            ->where('created_at', '>', date('Y-m-d H:i:s', time() - 86400))
            ->select();

        foreach ($messages as $msg) {
            try {
                $senderUser = \app\model\User::find($msg['sender_id']);
                $recvUser = \app\model\User::find($msg['recv_id']);

                OpenImService::sendMessage(
                    $senderUser->user_id,
                    $recvUser->user_id,
                    $msg['group_id'],
                    json_decode($msg['content']),
                    $msg['msg_type']
                );

                Db::table('messages')->where('id', $msg['id'])->update(['status' => 1]);
                $output->writeln("Message {$msg['id']} sent successfully");
            } catch (\Exception $e) {
                Db::table('messages')
                    ->where('id', $msg['id'])
                    ->inc('retry_count')
                    ->update();

                Log::error("Resend message {$msg['id']} failed: " . $e->getMessage());
            }
        }

        $output->writeln('Resend messages completed');
    }
}
