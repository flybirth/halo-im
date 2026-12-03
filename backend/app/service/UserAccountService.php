<?php

namespace app\service;

use app\model\User;
use think\facade\Db;

class UserAccountService
{
    private const RESET_TTL_SECONDS = 600;
    private const RESET_RESEND_SECONDS = 60;
    private const RESET_MAX_ATTEMPTS = 5;

    public static function ensureIdentity(User $user): User
    {
        $updates = [];
        if (empty($user->registration_no)) {
            $updates['registration_no'] = self::generateUniqueValue('registration_no', function () {
                return (string)random_int(1000000000, 9999999999);
            });
        }
        if (empty($user->invite_code)) {
            $updates['invite_code'] = self::generateUniqueValue('invite_code', function () {
                return strtoupper(substr(bin2hex(random_bytes(6)), 0, 8));
            });
        }

        if ($updates) {
            $user->save($updates);
            $user->refresh();
        }

        self::ensurePrivacy((int)$user->id);
        $exists = Db::table('invite_codes')->where('code', $user->invite_code)->find();
        if (!$exists) {
            Db::table('invite_codes')->insert([
                'code' => $user->invite_code,
                'owner_user_id' => $user->id,
                'type' => (string)$user->phone === '13888888888' ? 'root' : 'personal',
                'status' => 1,
                'used_count' => 0,
                'created_at' => date('Y-m-d H:i:s'),
                'updated_at' => date('Y-m-d H:i:s'),
            ]);
        }
        return $user;
    }

    public static function resolveInvitation(?string $code): ?User
    {
        $code = strtoupper(trim((string)$code));
        if ($code === '') {
            return null;
        }

        $invite = Db::table('invite_codes')->alias('ic')
            ->join('users u', 'u.id=ic.owner_user_id')
            ->where('ic.code', $code)->where('ic.status', 1)->where('u.status', 1)
            ->field('ic.*,u.id as user_db_id')->find();
        if ($invite && (!empty($invite['expires_at']) && strtotime((string)$invite['expires_at']) <= time())) $invite = null;
        if ($invite && $invite['max_uses'] !== null && (int)$invite['used_count'] >= (int)$invite['max_uses']) $invite = null;
        $inviter = $invite ? User::find((int)$invite['user_db_id']) : null;
        if (!$inviter) {
            throw new \InvalidArgumentException('邀请码无效');
        }
        return $inviter;
    }

    public static function recordInvitation(?User $inviter, User $invitee): void
    {
        if (!$inviter) {
            return;
        }
        $invite = Db::table('invite_codes')->where('code', $inviter->invite_code)->lock(true)->find();
        if (!$invite || (int)$invite['status'] !== 1) throw new \InvalidArgumentException('邀请码已停用');
        if (!empty($invite['expires_at']) && strtotime((string)$invite['expires_at']) <= time()) throw new \InvalidArgumentException('邀请码已过期');
        if ($invite['max_uses'] !== null && (int)$invite['used_count'] >= (int)$invite['max_uses']) throw new \InvalidArgumentException('邀请码使用次数已达上限');
        Db::table('user_invitations')->insert([
            'inviter_id' => $inviter->id,
            'invitee_id' => $invitee->id,
            'invite_code' => $inviter->invite_code,
            'created_at' => date('Y-m-d H:i:s'),
        ]);
        Db::table('invite_codes')->where('id', $invite['id'])->inc('used_count')->update();
    }

    public static function ensurePrivacy(int $userId): array
    {
        $row = Db::table('user_privacy_settings')->where('user_id', $userId)->find();
        if (!$row) {
            Db::table('user_privacy_settings')->insert([
                'user_id' => $userId,
                'online_visibility' => 0,
                'group_invite_permission' => 1,
                'allow_group_friend_add' => 1,
                'created_at' => date('Y-m-d H:i:s'),
                'updated_at' => date('Y-m-d H:i:s'),
            ]);
            $row = Db::table('user_privacy_settings')->where('user_id', $userId)->find();
        }
        return $row;
    }

    public static function updatePrivacy(int $userId, array $input): array
    {
        $current = self::ensurePrivacy($userId);
        $updates = [];
        foreach (['online_visibility', 'group_invite_permission'] as $field) {
            if (array_key_exists($field, $input)) {
                $value = (int)$input[$field];
                if (!in_array($value, [0, 1, 2], true)) {
                    throw new \InvalidArgumentException('隐私设置参数无效');
                }
                $updates[$field] = $value;
            }
        }
        if (array_key_exists('allow_group_friend_add', $input)) {
            $value = filter_var(
                $input['allow_group_friend_add'],
                FILTER_VALIDATE_BOOLEAN,
                FILTER_NULL_ON_FAILURE
            );
            if ($value === null) {
                throw new \InvalidArgumentException('隐私设置参数无效');
            }
            $updates['allow_group_friend_add'] = $value ? 1 : 0;
        }

        if ($updates) {
            $updates['updated_at'] = date('Y-m-d H:i:s');
            Db::table('user_privacy_settings')->where('id', $current['id'])->update($updates);
        }
        return self::ensurePrivacy($userId);
    }

    public static function maskRegistrationNo(?string $number): string
    {
        $number = trim((string)$number);
        $length = strlen($number);
        if ($length <= 4) {
            return str_repeat('*', $length);
        }
        if ($length < 8) {
            return substr($number, 0, 1) . str_repeat('*', $length - 2) . substr($number, -1);
        }
        $left = (int)floor(($length - 4) / 2);
        return substr($number, 0, $left) . '****' . substr($number, $left + 4);
    }

    public static function sendResetCode(string $email, string $requestIp = ''): array
    {
        $email = EmailVerificationService::normalizeEmail($email);
        $user = User::where('email', $email)->find();

        // Keep the public response generic to avoid account enumeration.
        if (!$user) {
            return [
                'sent' => true,
                'delivery_configured' => EmailVerificationService::isDeliveryConfigured(),
            ];
        }

        $latest = Db::table('password_reset_codes')
            ->where('user_id', $user->id)
            ->order('id', 'desc')
            ->find();
        if ($latest && strtotime($latest['created_at']) > time() - self::RESET_RESEND_SECONDS) {
            throw new \RuntimeException('验证码发送过于频繁，请稍后再试');
        }

        $code = (string)random_int(100000, 999999);
        $resetCodeId = Db::table('password_reset_codes')->insertGetId([
            'user_id' => $user->id,
            'account' => $email,
            'channel' => 'email',
            'code_hash' => password_hash($code, PASSWORD_DEFAULT),
            'attempts' => 0,
            'expires_at' => date('Y-m-d H:i:s', time() + self::RESET_TTL_SECONDS),
            'created_at' => date('Y-m-d H:i:s'),
        ]);

        try {
            $configured = EmailVerificationService::deliver($email, 'password_reset', $code, (string)$user->user_id);
            if (!$configured) {
                throw new \RuntimeException('邮箱服务尚未配置，请联系管理员');
            }
        } catch (\Throwable $e) {
            Db::table('password_reset_codes')
                ->where('id', $resetCodeId)
                ->update(['used_at' => date('Y-m-d H:i:s')]);
            throw $e;
        }

        $result = ['sent' => true, 'delivery_configured' => true, 'expires_in' => self::RESET_TTL_SECONDS];
        if (filter_var(env('password_reset.debug_code', false), FILTER_VALIDATE_BOOLEAN)) {
            $result['debug_code'] = $code;
        }
        return $result;
    }

    public static function resetPassword(string $email, string $code, string $newPassword): void
    {
        $email = EmailVerificationService::normalizeEmail($email);
        $code = trim($code);
        if (strlen($newPassword) < 6) {
            throw new \InvalidArgumentException('新密码至少6位');
        }

        $row = Db::table('password_reset_codes')
            ->where('account', $email)
            ->whereNull('used_at')
            ->order('id', 'desc')
            ->find();
        if (!$row || strtotime($row['expires_at']) < time()) {
            throw new \InvalidArgumentException('验证码无效或已过期');
        }
        if ((int)$row['attempts'] >= self::RESET_MAX_ATTEMPTS) {
            throw new \InvalidArgumentException('验证码尝试次数过多，请重新获取');
        }
        if (!password_verify($code, $row['code_hash'])) {
            Db::table('password_reset_codes')->where('id', $row['id'])->update([
                'attempts' => Db::raw('attempts + 1'),
            ]);
            throw new \InvalidArgumentException('验证码错误');
        }

        Db::startTrans();
        try {
            Db::table('users')->where('id', $row['user_id'])->update([
                'password' => password_hash($newPassword, PASSWORD_DEFAULT),
                'token_version' => Db::raw('token_version + 1'),
                'updated_at' => date('Y-m-d H:i:s'),
            ]);
            Db::table('password_reset_codes')->where('id', $row['id'])->update([
                'used_at' => date('Y-m-d H:i:s'),
            ]);
            Db::table('password_reset_codes')
                ->where('user_id', $row['user_id'])
                ->whereNull('used_at')
                ->where('id', '<>', $row['id'])
                ->update(['used_at' => date('Y-m-d H:i:s')]);
            Db::commit();
        } catch (\Throwable $e) {
            Db::rollback();
            throw $e;
        }

        $user = User::find((int)$row['user_id']);
        if ($user) {
            AuthSessionService::revokeAll((int)$user->id);
            OpenImService::clearUserTokenCache((string)$user->user_id);
            OpenImService::forceLogoutAllPlatforms((string)$user->user_id);
        }
    }

    private static function generateUniqueValue(string $field, callable $generator): string
    {
        for ($i = 0; $i < 20; $i++) {
            $value = $generator();
            if (!User::where($field, $value)->find()) {
                return $value;
            }
        }
        throw new \RuntimeException('无法生成唯一账号标识');
    }

}
