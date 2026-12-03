<?php

namespace app\service;

use Aws\SesV2\SesV2Client;
use TencentCloud\Common\Credential;
use TencentCloud\Ses\V20201002\Models\SendEmailRequest;
use TencentCloud\Ses\V20201002\SesClient;
use think\facade\Db;
use think\facade\Log;

class EmailVerificationService
{
    private const TTL_SECONDS = 300;
    private const RESEND_SECONDS = 60;
    private const MAX_ATTEMPTS = 5;
    private const IP_WINDOW_SECONDS = 3600;
    private const IP_MAX_CODES = 30;

    public static function normalizeEmail(string $email): string
    {
        $email = strtolower(trim($email));
        if ($email === '' || strlen($email) > 100 || !filter_var($email, FILTER_VALIDATE_EMAIL)) {
            throw new \InvalidArgumentException('请输入有效邮箱');
        }
        return $email;
    }

    public static function sendRegistrationCode(string $email, string $requestIp = ''): array
    {
        $email = self::normalizeEmail($email);
        self::assertRateLimit($email, $requestIp);

        $code = (string)random_int(100000, 999999);
        $id = Db::table('email_verification_codes')->insertGetId([
            'email' => $email,
            'purpose' => 'registration',
            'code_hash' => password_hash($code, PASSWORD_DEFAULT),
            'attempts' => 0,
            'request_ip' => $requestIp !== '' ? mb_substr($requestIp, 0, 45) : null,
            'expires_at' => date('Y-m-d H:i:s', time() + self::TTL_SECONDS),
            'created_at' => date('Y-m-d H:i:s'),
        ]);

        try {
            $configured = self::deliver($email, 'registration', $code);
            if (!$configured) {
                throw new \RuntimeException('邮箱服务尚未配置，请联系管理员');
            }
        } catch (\Throwable $e) {
            Db::table('email_verification_codes')->where('id', $id)->update([
                'used_at' => date('Y-m-d H:i:s'),
            ]);
            throw $e;
        }

        return [
            'sent' => true,
            'delivery_configured' => true,
            'expires_in' => self::TTL_SECONDS,
        ];
    }

    public static function verifyRegistrationCode(string $email, string $code): void
    {
        $email = self::normalizeEmail($email);
        $code = trim($code);
        if (!preg_match('/^\d{6}$/', $code)) {
            throw new \InvalidArgumentException('验证码格式错误');
        }

        $row = Db::table('email_verification_codes')
            ->where('email', $email)
            ->where('purpose', 'registration')
            ->whereNull('used_at')
            ->order('id', 'desc')
            ->lock(true)
            ->find();
        if (!$row || strtotime((string)$row['expires_at']) < time()) {
            throw new \InvalidArgumentException('验证码无效或已过期');
        }
        if ((int)$row['attempts'] >= self::MAX_ATTEMPTS) {
            throw new \InvalidArgumentException('验证码尝试次数过多，请重新获取');
        }
        if (!password_verify($code, (string)$row['code_hash'])) {
            Db::table('email_verification_codes')->where('id', $row['id'])->update([
                'attempts' => Db::raw('attempts + 1'),
            ]);
            throw new \InvalidArgumentException('验证码错误');
        }

        Db::table('email_verification_codes')->where('id', $row['id'])->update([
            'used_at' => date('Y-m-d H:i:s'),
        ]);
    }

    public static function isDeliveryConfigured(): bool
    {
        $provider = self::provider();
        if ($provider === 'tencent') return self::tencentConfigured();
        if ($provider === 'aws') return self::sesRegion() !== '' && self::fromAddress() !== '';
        return self::webhookUrl() !== '';
    }

    /**
     * Sends a verification code through SES when configured, falling back to
     * the existing internal delivery webhook for installations that still use it.
     */
    public static function deliver(string $email, string $purpose, string $code, string $userId = ''): bool
    {
        if (self::provider() === 'tencent') {
            return self::deliverTencent($email, $purpose, $code);
        }

        $subject = $purpose === 'registration' ? 'LINKX 注册验证码' : 'LINKX 找回密码验证码';
        $purposeLabel = $purpose === 'registration' ? '注册账号' : '找回密码';
        $text = "您好，您的 LINKX {$purposeLabel}验证码是：{$code}\n验证码 5 分钟内有效。如非本人操作，请忽略此邮件。";
        $html = '<div style="font-family:Arial,sans-serif;line-height:1.7;color:#1e293b">'
            . '<h2>LINKX ' . htmlspecialchars($purposeLabel, ENT_QUOTES, 'UTF-8') . '</h2>'
            . '<p>您的验证码是：</p><p style="font-size:28px;font-weight:700;letter-spacing:6px">'
            . htmlspecialchars($code, ENT_QUOTES, 'UTF-8') . '</p>'
            . '<p>验证码 5 分钟内有效。如非本人操作，请忽略此邮件。</p></div>';

        $region = self::sesRegion();
        $from = self::fromAddress();
        if (self::provider() === 'aws' && $region !== '' && $from !== '') {
            $client = new SesV2Client([
                'version' => '2019-09-27',
                'region' => $region,
            ]);
            $client->sendEmail([
                'Destination' => ['ToAddresses' => [$email]],
                'FromEmailAddress' => $from,
                'Content' => [
                    'Simple' => [
                        'Subject' => ['Data' => $subject, 'Charset' => 'UTF-8'],
                        'Body' => [
                            'Text' => ['Data' => $text, 'Charset' => 'UTF-8'],
                            'Html' => ['Data' => $html, 'Charset' => 'UTF-8'],
                        ],
                    ],
                ],
            ]);
            return true;
        }

        $url = self::webhookUrl();
        if ($url === '') {
            Log::warning('Email delivery is not configured');
            return false;
        }

        $payload = json_encode([
            'event' => $purpose === 'registration' ? 'registration_code' : 'password_reset_code',
            'channel' => 'email',
            'destination' => $email,
            'code' => $code,
            'expires_in' => self::TTL_SECONDS,
            'user_id' => $userId,
        ], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
        $context = stream_context_create([
            'http' => [
                'method' => 'POST',
                'header' => "Content-Type: application/json\r\n",
                'content' => $payload,
                'timeout' => 8,
                'ignore_errors' => true,
            ],
        ]);
        $response = @file_get_contents($url, false, $context);
        if ($response === false) {
            Log::error('Email delivery webhook failed');
            throw new \RuntimeException('验证码发送失败，请稍后重试');
        }
        return true;
    }

    private static function assertRateLimit(string $email, string $requestIp): void
    {
        $latest = Db::table('email_verification_codes')
            ->where('email', $email)
            ->where('purpose', 'registration')
            ->order('id', 'desc')
            ->find();
        if ($latest && strtotime((string)$latest['created_at']) > time() - self::RESEND_SECONDS) {
            throw new \RuntimeException('验证码发送过于频繁，请稍后再试');
        }

        if ($requestIp !== '') {
            $ipCount = Db::table('email_verification_codes')
                ->where('purpose', 'registration')
                ->where('request_ip', mb_substr($requestIp, 0, 45))
                ->where('created_at', '>', date('Y-m-d H:i:s', time() - self::IP_WINDOW_SECONDS))
                ->count();
            if ((int)$ipCount >= self::IP_MAX_CODES) {
                throw new \RuntimeException('验证码请求次数过多，请稍后再试');
            }
        }
    }

    private static function sesRegion(): string
    {
        return trim((string)env('email.ses_region', ''));
    }

    private static function fromAddress(): string
    {
        return trim((string)env('EMAIL_FROM', env('email.from', '')));
    }

    private static function provider(): string
    {
        return strtolower(trim((string)env('EMAIL_PROVIDER', 'tencent')));
    }

    private static function tencentConfigured(): bool
    {
        return self::tencentRegion() !== ''
            && self::tencentSecretId() !== ''
            && self::tencentSecretKey() !== ''
            && self::fromAddress() !== ''
            && self::tencentTemplateId() > 0;
    }

    private static function deliverTencent(string $email, string $purpose, string $code): bool
    {
        if (!self::tencentConfigured()) {
            throw new \RuntimeException('腾讯云邮件服务尚未配置');
        }
        if (!class_exists(Credential::class) || !class_exists(SesClient::class) || !class_exists(SendEmailRequest::class)) {
            throw new \RuntimeException('腾讯云邮件 SDK 未安装');
        }

        $subject = $purpose === 'registration' ? 'LINKX Registration Verification Code' : 'LINKX Password Reset Code';
        $templateData = json_encode([
            self::tencentCodeVariable() => $code,
        ], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
        if ($templateData === false) {
            throw new \RuntimeException('腾讯云邮件模板参数生成失败');
        }

        try {
            $client = new SesClient(
                new Credential(self::tencentSecretId(), self::tencentSecretKey()),
                self::tencentRegion()
            );
            $request = new SendEmailRequest();
            $request->fromJsonString(json_encode([
                'FromEmailAddress' => self::fromAddress(),
                'Destination' => [$email],
                'Subject' => $subject,
                'Template' => [
                    'TemplateID' => self::tencentTemplateId(),
                    'TemplateData' => $templateData,
                ],
                'TriggerType' => 1,
            ], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES));
            $client->SendEmail($request);
            return true;
        } catch (\Throwable $e) {
            Log::error('Tencent email delivery failed: ' . $e->getMessage());
            throw new \RuntimeException('验证码发送失败，请稍后重试', 0, $e);
        }
    }

    private static function tencentRegion(): string
    {
        return trim((string)env('TENCENT_EMAIL_REGION', 'ap-singapore'));
    }

    private static function tencentSecretId(): string
    {
        return trim((string)env('TENCENT_EMAIL_SECRET_ID', ''));
    }

    private static function tencentSecretKey(): string
    {
        return trim((string)env('TENCENT_EMAIL_SECRET_KEY', ''));
    }

    private static function tencentTemplateId(): int
    {
        return max(0, (int)env('TENCENT_EMAIL_TEMPLATE_ID', 71560));
    }

    private static function tencentCodeVariable(): string
    {
        $variable = trim((string)env('TENCENT_EMAIL_CODE_VARIABLE', 'code'));
        return preg_match('/^[A-Za-z][A-Za-z0-9_]{0,63}$/', $variable) ? $variable : 'code';
    }

    private static function webhookUrl(): string
    {
        return trim((string)env('email.webhook_url', env('password_reset.webhook_url', '')));
    }
}
