<?php

namespace app\command;

use app\service\LiveReservationService;
use app\service\SystemNoticeService;
use think\console\Command;
use think\console\Input;
use think\console\Output;

class TickLiveReservations extends Command
{
    protected function configure()
    {
        $this->setName('live:reservations')->setDescription('Remind reserved viewers and expire previews that never started.');
    }

    protected function execute(Input $input, Output $output)
    {
        try {
            try { SystemNoticeService::reconcile(); } catch (\Throwable $ignored) {}
            $counts = LiveReservationService::tick();
            $output->writeln(json_encode(['job' => 'live:reservations', 'status' => 'PASS', 'counts' => $counts]));
            return 0;
        } catch (\Throwable $error) {
            $output->writeln(json_encode(['job' => 'live:reservations', 'status' => 'FAILED', 'error_class' => get_class($error)]));
            return 1;
        }
    }
}
