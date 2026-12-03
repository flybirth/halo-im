<?php

require __DIR__ . '/../app/service/MineMoney.php';

use app\service\MineMoney;

function verify(bool $condition, string $message): void
{
    if (!$condition) throw new RuntimeException($message);
}

$checked = 0;
foreach ([1, 2, 7, 30, 100] as $count) {
    foreach ([1, 9] as $deduction) {
        foreach ([$count + 9, 1000, 99999, PHP_INT_MAX] as $original) {
            $sum = $original - $deduction;
            for ($i = 0; $i < 20; $i++) {
                $parts = MineMoney::split($original, $count, $deduction);
                $minimum = max(1, floor($sum / $count * .8));
                $maximum = ceil($sum / $count * 1.2);
                verify(count($parts) === $count && array_sum($parts) === $sum, 'Invalid packet sum');
                verify(min($parts) >= 1, 'A share is below one cent');
                if ($count > 1 && $original < PHP_INT_MAX) verify(min($parts) >= $minimum && max($parts) <= $maximum, 'Share is out of bounds');
                $checked++;
            }
        }
    }
}
verify(MineMoney::parse('100.00') === 10000, 'Failed amount parse');
verify(MineMoney::rate(10000, 12000, true) === 12000, 'Wrong original-total payout');
verify(MineMoney::rate(12000, 500) === 600 && MineMoney::rate(12000, 200) === 240, 'Wrong split basis');
verify(MineMoney::rate(1, 15000, true) === 2 && MineMoney::rate(1, 9999) === 0, 'Wrong rounding');
verify(MineMoney::parse(MineMoney::format(PHP_INT_MAX)) === PHP_INT_MAX, 'Maximum balance failed round trip');
verify(MineMoney::fromStorage('22.12') === 2212 && MineMoney::fromStorage('-22.12') === -2212, 'Failed signed decimal storage conversion');
verify(MineMoney::fromStorage(MineMoney::format(PHP_INT_MAX)) === PHP_INT_MAX, 'Maximum decimal balance failed round trip');
verify(MineMoney::rate(PHP_INT_MAX, 10000, true) === PHP_INT_MAX, 'Maximum balance overflow at one-times rate');
foreach (['92233720368547758.08', '1e2', '-1.00', '1.001'] as $amount) {
    try {
        MineMoney::parse($amount);
        throw new RuntimeException('Accepted invalid amount ' . $amount);
    } catch (InvalidArgumentException) {
        // Invalid inputs must fail before any financial operation.
    }
}
try {
    MineMoney::add(PHP_INT_MAX, 1);
    throw new RuntimeException('Accepted balance overflow');
} catch (OverflowException) {
    // A credit cannot pass the internal integer boundary.
}
echo "Mine money passed ($checked randomized splits).\n";
