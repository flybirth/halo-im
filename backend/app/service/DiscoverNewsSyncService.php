<?php

namespace app\service;

use RuntimeException;
use SimpleXMLElement;
use think\facade\Db;
use think\facade\Log;

class DiscoverNewsSyncService
{
    private const LOCK_NAME = 'linkx_discover_news_sync';

    public function sync(?int $sourceId = null, bool $respectSchedule = false): array
    {
        if (!$this->acquireLock()) {
            return ['locked' => true, 'sources_ok' => 0, 'sources_failed' => 0, 'inserted' => 0, 'updated' => 0];
        }

        $stats = ['locked' => false, 'sources_ok' => 0, 'sources_failed' => 0, 'inserted' => 0, 'updated' => 0];
        try {
            $sources = $this->configuredSources($sourceId, $respectSchedule);
            if (!$sources) {
                if ($respectSchedule && $sourceId === null) return $stats + ['no_due_sources' => true];
                throw new RuntimeException($sourceId ? 'The selected discover news source is unavailable' : 'No discover news source is enabled');
            }
            foreach ($sources as $source) {
                try {
                    foreach ($this->fetchSource((array)$source) as $article) {
                        $this->persistArticle($article, $stats);
                    }
                    $stats['sources_ok']++;
                    $this->markSourceResult($source, true, null);
                } catch (\Throwable $error) {
                    $stats['sources_failed']++;
                    $this->markSourceResult($source, false, $error->getMessage());
                    Log::warning(sprintf(
                        'Discover news feed sync failed: source=%s reason=%s',
                        (string)($source['name'] ?? 'unknown'),
                        $error->getMessage()
                    ));
                }
            }

            if ($stats['sources_ok'] === 0) {
                throw new RuntimeException('All configured discover news feeds failed');
            }
            $this->pruneOldArticles();
            return $stats;
        } finally {
            $this->releaseLock();
        }
    }

    public function testSource(array $source): array
    {
        $articles = $this->fetchSource($source);
        return ['ok' => true, 'count' => count($articles), 'preview' => array_slice($articles, 0, 3)];
    }

    private function acquireLock(): bool
    {
        $result = Db::query("SELECT GET_LOCK('" . self::LOCK_NAME . "', 0) AS acquired");
        return (int)($result[0]['acquired'] ?? 0) === 1;
    }

    private function releaseLock(): void
    {
        try {
            Db::query("SELECT RELEASE_LOCK('" . self::LOCK_NAME . "') AS released");
        } catch (\Throwable $error) {
            Log::warning('Discover news sync lock release failed', ['reason' => $error->getMessage()]);
        }
    }

    private function fetchSource(array $source): array
    {
        $name = trim((string)($source['name'] ?? ''));
        $feedUrl = trim((string)($source['feed_url'] ?? ''));
        $allowedHosts = array_values(array_filter(array_map(
            static fn($host) => strtolower(trim((string)$host)),
            (array)($source['allowed_hosts'] ?? [])
        )));
        if ($name === '' || !$this->isHttpsUrl($feedUrl) || !$allowedHosts) {
            throw new RuntimeException('Invalid news source configuration');
        }
        $feedHost = strtolower((string)parse_url($feedUrl, PHP_URL_HOST));
        if (!in_array($feedHost, $allowedHosts, true)) throw new RuntimeException('Feed host is not in the allowlist');
        $resolvedAddress = $this->assertPublicHost($feedHost);
        $limit = max(1, min(10, (int)($source['per_sync_limit'] ?? config('discover_news.per_source_limit', 3))));
        return $this->parseRss($this->downloadFeed($feedUrl, $feedHost, $resolvedAddress), $name, $allowedHosts, $limit);
    }

    private function downloadFeed(string $url, string $host, string $resolvedAddress): string
    {
        if (!function_exists('curl_init')) {
            throw new RuntimeException('PHP cURL extension is unavailable');
        }

        $maxBytes = max(262144, (int)config('discover_news.max_feed_bytes', 2097152));
        $body = '';
        $handle = curl_init($url);
        curl_setopt_array($handle, [
            CURLOPT_RETURNTRANSFER => false,
            CURLOPT_FOLLOWLOCATION => false,
            CURLOPT_CONNECTTIMEOUT => 5,
            CURLOPT_TIMEOUT => max(5, (int)config('discover_news.http_timeout_seconds', 15)),
            CURLOPT_SSL_VERIFYPEER => true,
            CURLOPT_SSL_VERIFYHOST => 2,
            CURLOPT_USERAGENT => 'LINKX-NewsBot/1.0 (+https://linkx.buzz)',
            CURLOPT_HTTPHEADER => ['Accept: application/rss+xml, application/xml, text/xml;q=0.9'],
            // Pin the validated DNS result for this request to close the
            // validation/request DNS-rebinding window.
            CURLOPT_RESOLVE => [$host . ':443:' . $resolvedAddress],
            CURLOPT_WRITEFUNCTION => static function ($curl, string $chunk) use (&$body, $maxBytes) {
                if (strlen($body) + strlen($chunk) > $maxBytes) return 0;
                $body .= $chunk;
                return strlen($chunk);
            },
        ]);

        $completed = curl_exec($handle);
        $status = (int)curl_getinfo($handle, CURLINFO_RESPONSE_CODE);
        $error = curl_error($handle);
        curl_close($handle);
        if ($completed === false || $status < 200 || $status >= 300) {
            throw new RuntimeException(sprintf('Feed request failed (HTTP %d%s)', $status, $error ? ': ' . $error : ''));
        }
        if ($body === '') throw new RuntimeException('Feed response was empty');
        return $body;
    }

    private function parseRss(string $body, string $source, array $allowedHosts, int $limit): array
    {
        if (!function_exists('simplexml_load_string')) {
            throw new RuntimeException('PHP SimpleXML extension is unavailable');
        }

        $previous = libxml_use_internal_errors(true);
        libxml_clear_errors();
        $xml = simplexml_load_string($body, SimpleXMLElement::class, LIBXML_NONET | LIBXML_NOCDATA);
        $errors = libxml_get_errors();
        libxml_clear_errors();
        libxml_use_internal_errors($previous);
        if (!$xml || !isset($xml->channel->item)) {
            $reason = $errors ? trim((string)$errors[0]->message) : 'RSS channel is missing';
            throw new RuntimeException('Invalid RSS document: ' . $reason);
        }

        $articles = [];
        foreach ($xml->channel->item as $item) {
            $article = $this->normalizeItem($item, $source, $allowedHosts);
            if ($article !== null) $articles[] = $article;
            if (count($articles) >= $limit) break;
        }
        if (!$articles) throw new RuntimeException('RSS feed contained no valid articles');
        return $articles;
    }

    private function normalizeItem(SimpleXMLElement $item, string $source, array $allowedHosts): ?array
    {
        $title = $this->plainText((string)$item->title, 500);
        $targetUrl = $this->canonicalUrl((string)$item->link);
        if ($title === '' || !$this->isAllowedArticleUrl($targetUrl, $allowedHosts)) return null;

        $description = (string)$item->description;
        $published = strtotime(trim((string)$item->pubDate));
        $now = time();
        if (!$published || $published > $now + 86400 || $published < 1262304000) $published = $now;
        return [
            'source' => $source,
            'title' => $title,
            'summary' => $this->plainText($description, 1000),
            'image_url' => $this->extractImageUrl($item, $description),
            'target_url' => $targetUrl,
            'url_hash' => hash('sha256', $targetUrl),
            'published_at' => date('Y-m-d H:i:s', $published),
            'fetched_at' => date('Y-m-d H:i:s'),
            'status' => 1,
        ];
    }

    private function extractImageUrl(SimpleXMLElement $item, string $description): string
    {
        $candidates = [];
        $namespaces = $item->getNameSpaces(true);
        if (isset($namespaces['media'])) {
            $media = $item->children($namespaces['media']);
            if (isset($media->content)) $candidates[] = (string)$media->content->attributes()->url;
            if (isset($media->thumbnail)) $candidates[] = (string)$media->thumbnail->attributes()->url;
        }
        if (isset($item->enclosure)) {
            $attributes = $item->enclosure->attributes();
            $type = strtolower((string)($attributes->type ?? ''));
            if ($type === '' || str_starts_with($type, 'image/')) $candidates[] = (string)($attributes->url ?? '');
        }
        if (preg_match('~<img[^>]+src=["\']([^"\']+)["\']~i', $description, $match)) {
            $candidates[] = html_entity_decode($match[1], ENT_QUOTES | ENT_HTML5, 'UTF-8');
        }
        foreach ($candidates as $candidate) {
            $url = trim((string)$candidate);
            if ($this->isHttpsUrl($url)) return mb_substr($url, 0, 1000, 'UTF-8');
        }
        return '';
    }

    private function persistArticle(array $article, array &$stats): void
    {
        $existing = Db::table('discover_news')->where('url_hash', $article['url_hash'])->find();
        if ($existing) {
            if (!empty($existing['blocked_from_reimport'])) return;
            // Editorial state belongs to the operator. A feed refresh may update
            // metadata, but it must never republish or unpin an article.
            unset($article['status'], $article['is_pinned'], $article['blocked_from_reimport']);
            Db::table('discover_news')->where('id', $existing['id'])->update($article);
            $stats['updated']++;
            return;
        }
        Db::table('discover_news')->insert($article);
        $stats['inserted']++;
    }

    private function pruneOldArticles(): void
    {
        $retain = max(20, min(200, (int)config('discover_news.retained_articles', 80)));
        $keepIds = Db::table('discover_news')->where('status', 1)->order('is_pinned', 'desc')
            ->order('published_at', 'desc')->order('id', 'desc')->limit($retain)->column('id');
        if ($keepIds) {
            // Retention is an editorial soft-hide, never a physical delete.
            Db::table('discover_news')->where('status', 1)->where('is_pinned', 0)
                ->where('blocked_from_reimport', 0)->whereNotIn('id', $keepIds)->update(['status' => 0]);
        }
    }

    private function configuredSources(?int $sourceId = null, bool $respectSchedule = false): array
    {
        try {
            $query = Db::table('discover_news_sources')->where('status', 1);
            if ($sourceId !== null) $query->where('id', $sourceId);
            $rows = $query->order('id', 'asc')->select()->toArray();
            if ($respectSchedule) {
                $now = time();
                $rows = array_values(array_filter($rows, static function (array $row) use ($now) {
                    $last = !empty($row['last_sync_at']) ? strtotime((string)$row['last_sync_at']) : 0;
                    return !$last || $last + max(300, (int)($row['poll_interval'] ?? 86400)) <= $now;
                }));
            }
            if ($rows) return array_map(static function (array $row) {
                $row['allowed_hosts'] = json_decode((string)$row['allowed_hosts'], true) ?: [];
                return $row;
            }, $rows);
        } catch (\Throwable $ignored) {}
        if ($sourceId !== null || $respectSchedule) return [];
        return (array)config('discover_news.sources', []);
    }

    private function markSourceResult(array $source, bool $ok, ?string $error): void
    {
        if (empty($source['id'])) return;
        $updates = ['last_sync_at' => date('Y-m-d H:i:s')];
        if ($ok) {
            $updates += ['last_success_at' => date('Y-m-d H:i:s'), 'last_error' => null, 'consecutive_failures' => 0];
        } else {
            $updates += ['last_error' => mb_substr((string)$error, 0, 500), 'consecutive_failures' => Db::raw('consecutive_failures + 1')];
        }
        try { Db::table('discover_news_sources')->where('id', $source['id'])->update($updates); } catch (\Throwable $ignored) {}
    }

    private function assertPublicHost(string $host): string
    {
        if ($host === '' || $host === 'localhost' || filter_var($host, FILTER_VALIDATE_IP)) {
            throw new RuntimeException('Feed host must be a public domain');
        }
        $addresses = gethostbynamel($host) ?: [];
        if (!$addresses) throw new RuntimeException('Feed host could not be resolved');
        foreach ($addresses as $address) {
            if (filter_var($address, FILTER_VALIDATE_IP, FILTER_FLAG_NO_PRIV_RANGE | FILTER_FLAG_NO_RES_RANGE) === false) {
                throw new RuntimeException('Feed host resolved to a private or reserved address');
            }
        }
        return $addresses[0];
    }

    private function plainText(string $value, int $limit): string
    {
        $value = strip_tags(html_entity_decode($value, ENT_QUOTES | ENT_HTML5, 'UTF-8'));
        $value = preg_replace('/[\x{0000}-\x{001F}\x{007F}]+/u', ' ', $value) ?? '';
        $value = preg_replace('/\s+/u', ' ', $value) ?? '';
        return trim(mb_substr($value, 0, $limit, 'UTF-8'));
    }

    private function canonicalUrl(string $url): string
    {
        $url = trim(html_entity_decode($url, ENT_QUOTES | ENT_HTML5, 'UTF-8'));
        if (($fragmentAt = strpos($url, '#')) !== false) $url = substr($url, 0, $fragmentAt);
        return mb_substr($url, 0, 2000, 'UTF-8');
    }

    private function isAllowedArticleUrl(string $url, array $allowedHosts): bool
    {
        return $this->isHttpsUrl($url)
            && in_array(strtolower((string)parse_url($url, PHP_URL_HOST)), $allowedHosts, true);
    }

    private function isHttpsUrl(string $url): bool
    {
        return (bool)filter_var($url, FILTER_VALIDATE_URL)
            && strtolower((string)parse_url($url, PHP_URL_SCHEME)) === 'https';
    }
}
