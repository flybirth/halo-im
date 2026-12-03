<?php

namespace app\command;

use app\controller\CallController;
use think\console\Command;
use think\console\Input;
use think\console\Output;

/** Reclaims unanswered single calls even when neither browser remains alive. */
class ExpireCalls extends Command
{
    protected function configure()
    {
        $this->setName('call:expire')->setDescription('Expire unanswered calls and persist terminal records.');
    }

    protected function execute(Input $input, Output $output)
    {
        try {
            $counts = (new CallController())->expireUnansweredCalls();
            $output->writeln(sprintf('Call expiry complete. indexed=%d expired=%d records=%d failed=%d',
                $counts['indexed'], $counts['expired'], $counts['records'], $counts['failed']));
            return $counts['failed'] > 0 ? 1 : 0;
        } catch (\Throwable $error) {
            // Never print provider URLs, Redis/DB credentials or auth payloads.
            $output->writeln('Call expiry failed; pending work retained for the next pass.');
            return 1;
        }
    }
}
