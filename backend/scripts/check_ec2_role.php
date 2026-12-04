<?php

declare(strict_types=1);

function metadataRequest(string $url, string $method, array $headers): string
{
    $context = stream_context_create([
        'http' => [
            'method' => $method,
            'header' => implode("\r\n", $headers) . "\r\n",
            'timeout' => 2,
            'ignore_errors' => true,
        ],
    ]);
    $response = @file_get_contents($url, false, $context);
    if (!is_string($response) || $response === '') {
        throw new RuntimeException('EC2 instance metadata is unavailable');
    }
    return trim($response);
}

$base = 'http://169.254.169.254/latest/';
$token = metadataRequest($base . 'api/token', 'PUT', [
    'X-aws-ec2-metadata-token-ttl-seconds: 60',
]);
$headers = ['X-aws-ec2-metadata-token: ' . $token];
$role = metadataRequest($base . 'meta-data/iam/security-credentials/', 'GET', $headers);
$credentials = json_decode(metadataRequest(
    $base . 'meta-data/iam/security-credentials/' . rawurlencode($role),
    'GET',
    $headers
), true);

foreach (['AccessKeyId', 'SecretAccessKey', 'Token', 'Expiration'] as $required) {
    if (empty($credentials[$required])) {
        throw new RuntimeException('EC2 instance role credentials are incomplete');
    }
}

echo "EC2 instance role credential chain: PASS\n";
