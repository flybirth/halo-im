<?php

namespace app\service;

use InvalidArgumentException;
use OverflowException;
use think\db\Raw;

final class MineMoney
{
    public static function parse(mixed $value, int $scale = 2): int
    {
        if (!is_string($value) && !is_int($value)) throw new InvalidArgumentException('请输入十进制金额');
        if (!preg_match('/^(0|[1-9]\d*)(?:\.(\d{1,' . $scale . '}))?$/D', (string)$value, $parts)) {
            throw new InvalidArgumentException('金额或比例格式无效');
        }
        $digits = ltrim($parts[1] . str_pad($parts[2] ?? '', $scale, '0'), '0');
        $limit = (string)PHP_INT_MAX;
        if (strlen($digits) > strlen($limit) || (strlen($digits) === strlen($limit) && strcmp($digits, $limit) > 0)) {
            throw new InvalidArgumentException('金额超出可记账范围');
        }
        return (int)$digits;
    }

    public static function add(int $left, int $right): int
    {
        if ($right > 0 && $left > PHP_INT_MAX - $right) throw new OverflowException('余额超出可记账范围');
        return $left + $right;
    }

    /** Convert a fixed-point database value to integer hundredths for settlement. */
    public static function fromStorage(string|int|null $value): int
    {
        $decimal = (string)($value ?? '0.00');
        return str_starts_with($decimal, '-') ? -self::parse(substr($decimal, 1)) : self::parse($decimal);
    }

    public static function storageValue(int $amount): Raw
    {
        // ThinkORM otherwise binds DECIMAL fields through a PHP float.
        // The expression is generated exclusively from a validated integer.
        return new Raw(self::format($amount));
    }

    public static function rate(int $amount, int $ratio, bool $round = false): int
    {
        $whole = intdiv($amount, 10000);
        if ($ratio !== 0 && $whole > intdiv(PHP_INT_MAX, $ratio)) throw new OverflowException('赔付超出可记账范围');
        return self::add($whole * $ratio, intdiv(($amount % 10000) * $ratio + ($round ? 5000 : 0), 10000));
    }

    public static function format(int $amount, int $scale = 2): string
    {
        $digits = str_pad((string)abs($amount), $scale + 1, '0', STR_PAD_LEFT);
        return ($amount < 0 ? '-' : '') . substr($digits, 0, -$scale) . '.' . substr($digits, -$scale);
    }

    public static function split(int $amount, int $count, int $deduction): array
    {
        if ($count < 1 || $deduction < 1 || $deduction > 9 || $amount < $count + 9) {
            throw new InvalidArgumentException('金额不足以分包');
        }
        $sum = $amount - $deduction;
        $base = 5 * $count;
        $average = intdiv($sum, $base);
        $fraction = $sum % $base;
        $low = max(1, 4 * $average + intdiv(4 * $fraction, $base));
        $high = $count === 1 ? $sum : 6 * $average + intdiv(6 * $fraction + $base - 1, $base);
        $left = $sum;
        $parts = [];
        for ($n = $count; $n > 1; $n--) {
            $rest = $n - 1;
            $minimum = $high > intdiv($left, $rest) ? $low : max($low, $left - $rest * $high);
            $value = random_int($minimum, min($high, $left - $rest * $low));
            $parts[] = $value;
            $left -= $value;
        }
        $parts[] = $left;
        for ($i = count($parts) - 1; $i > 0; $i--) {
            $j = random_int(0, $i);
            [$parts[$i], $parts[$j]] = [$parts[$j], $parts[$i]];
        }
        return $parts;
    }
}
