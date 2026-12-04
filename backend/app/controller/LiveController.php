<?php

namespace app\controller;

use app\service\I18nService;
use app\service\LiveAudience;
use app\service\LiveViewerStats;
use app\service\LivePermissionService;
use app\service\LiveReservationService;
use app\service\ProjectFeatureService;
use app\service\ProjectScope;
use app\service\SystemNoticeService;
use app\service\LiveInteractionService;
use app\service\RealtimeEventService;
use app\service\TencentLiveService;
use app\service\TencentRtcService;
use think\Request;
use think\facade\Db;

/** Standalone live broadcaster and viewer API. It has no meeting dependency. */
class LiveController
{
    public function list(Request $request)
    {
        $uid = (string)$request->userId;
        if (!ProjectFeatureService::allowsIm($uid, ProjectFeatureService::LIVE)) {
            return I18nService::ok($request, []);
        }
        $viewer = ProjectScope::userByIm($uid);
        $projectId = (int)($viewer['project_id'] ?? 0);
        if ($projectId < 1) {
            return I18nService::ok($request, []);
        }
        $query = Db::table('live_streams')->alias('s')
            ->leftJoin('users u', 'u.user_id = s.creator_id')
            ->where('s.status', 'live')
            ->where('u.project_id', $projectId)
            ->field('s.*')
            ->order('s.started_at', 'desc')
            ->order('s.id', 'desc')
            ->limit(50);
        $rows = $this->attachCreators($query->select()->toArray());
        $counts = $this->viewerCounts(array_map(static fn (array $row) => (string)($row['stream_id'] ?? ''), $rows));
        return I18nService::ok($request, array_map(function (array $stream) use ($counts) {
            $data = $this->snapshot($stream);
            $data['viewer_count'] = $counts[(string)$stream['stream_id']] ?? 0;
            return $data;
        }, $rows));
    }

    public function reservations(Request $request)
    {
        if (!ProjectFeatureService::allowsIm((string)$request->userId, ProjectFeatureService::LIVE)) {
            return I18nService::ok($request, ['upcoming' => [], 'started' => []]);
        }
        return I18nService::ok($request, LiveReservationService::listFor((string)$request->userId));
    }

    public function systemNotice(Request $request)
    {
        return I18nService::ok($request, SystemNoticeService::current((string)$request->userId));
    }

    public function markSystemNotices(Request $request)
    {
        $raw = $request->post('ids', $request->post('id', []));
        if (!is_array($raw)) $raw = [$raw];
        try {
            return I18nService::ok($request, SystemNoticeService::markRead((string)$request->userId, $raw));
        } catch (\InvalidArgumentException $e) {
            return I18nService::fail($request, 1001, 'common.invalid_params');
        }
    }

    public function reservationCreate(Request $request)
    {
        $uid = (string)$request->userId;
        $user = Db::table('users')->where('user_id', $uid)->field('id')->find();
        if (!$user) return I18nService::fail($request, 404, 'auth.user_not_found');
        if (!ProjectFeatureService::allowsIm($uid, ProjectFeatureService::LIVE)) return I18nService::fail($request, 403, 'project.live_forbidden');
        if (!LivePermissionService::current((int)$user['id'])['can_start']) return I18nService::fail($request, 403, 'live.permission_required');
        try {
            return I18nService::ok($request, LiveReservationService::create($uid, (string)$request->post('title', ''), (string)$request->post('starts_at', ''), $this->pushFarm($request)));
        } catch (\InvalidArgumentException $e) {
            return I18nService::fail($request, 400, $e->getMessage());
        }
    }

    public function reservationCancel(Request $request)
    {
        try {
            return I18nService::ok($request, LiveReservationService::cancel((string)$request->userId, (int)$request->post('reservation_id', 0)));
        } catch (\InvalidArgumentException $e) {
            return I18nService::fail($request, 404, $e->getMessage());
        }
    }

    public function reservationSubscribe(Request $request)
    {
        return $this->reservationSet($request, true);
    }

    public function reservationUnsubscribe(Request $request)
    {
        return $this->reservationSet($request, false);
    }

    public function reservationPushFarm(Request $request)
    {
        try {
            return I18nService::ok($request, LiveReservationService::setPushFarm(
                (string)$request->userId,
                (int)$request->post('reservation_id', 0),
                $this->pushFarm($request),
            ));
        } catch (\InvalidArgumentException $e) {
            return I18nService::fail($request, 404, $e->getMessage());
        }
    }

    private function reservationSet(Request $request, bool $on)
    {
        if (!ProjectFeatureService::allowsIm((string)$request->userId, ProjectFeatureService::LIVE)) {
            return I18nService::fail($request, 403, 'project.live_forbidden');
        }
        try {
            return I18nService::ok($request, LiveReservationService::subscribe((string)$request->userId, (int)$request->post('reservation_id', 0), $on));
        } catch (\InvalidArgumentException $e) {
            $code = $e->getMessage() === 'live.reservation_self' ? 400 : 404;
            return I18nService::fail($request, $code, $e->getMessage());
        }
    }

    public function virtualViewers(Request $request)
    {
        if (!$this->canSetVirtual($request)) return I18nService::fail($request, 403, 'live.permission_required');
        return I18nService::ok($request, ['virtual_viewers' => LiveAudience::virtual()]);
    }

    public function saveVirtualViewers(Request $request)
    {
        if (!$this->canSetVirtual($request)) return I18nService::fail($request, 403, 'live.permission_required');
        try {
            $n = LiveAudience::save($request->post('virtual_viewers', ''));
        } catch (\InvalidArgumentException $e) {
            return I18nService::fail($request, 400, $e->getMessage());
        }
        return I18nService::ok($request, ['virtual_viewers' => $n]);
    }

    public function access(Request $request)
    {
        $user = Db::table('users')->where('user_id', (string)$request->userId)->field('id')->find();
        if (!$user) return I18nService::fail($request, 404, 'auth.user_not_found');
        $data = LivePermissionService::current((int)$user['id']);
        $active = Db::table('live_streams')->where('creator_id', (string)$request->userId)
            ->whereIn('status', ['starting', 'live'])->order('id', 'desc')->find();
        return I18nService::ok($request, [
            'can_start' => $data['can_start'], 'application' => $data['application'],
            'active' => $active && $data['can_start'] ? $this->withAudienceGate($active, $this->snapshot($active, true)) : null,
        ]);
    }

    /** Internal authorization endpoint used by the realtime gateway. */
    public function realtimeAuthorize(Request $request)
    {
        $channel = trim((string)$request->post('channel', ''));
        if (!preg_match('/^live:([A-Za-z0-9_.:-]+)$/', $channel, $match)) {
            return I18nService::ok($request, ['allowed' => false]);
        }
        $stream = Db::table('live_streams')->where('stream_id', $match[1])
            ->whereIn('status', ['starting', 'live'])->find();
        return I18nService::ok($request, ['allowed' => (bool)$stream]);
    }

    public function apply(Request $request)
    {
        $user = Db::table('users')->where('user_id', (string)$request->userId)->field('id')->find();
        if (!$user) return I18nService::fail($request, 404, 'auth.user_not_found');
        if (!ProjectFeatureService::allowsIm((string)$request->userId, ProjectFeatureService::LIVE)) return I18nService::fail($request, 403, 'project.live_forbidden');
        try { return I18nService::ok($request, LivePermissionService::submit((int)$user['id'], (string)$request->post('description', '')), 'live.apply_submitted'); }
        catch (\InvalidArgumentException $e) { return I18nService::fail($request, 400, $e->getMessage()); }
    }

    public function applications(Request $request)
    {
        $user = Db::table('users')->where('user_id', (string)$request->userId)->field('id')->find();
        if (!$user) return I18nService::fail($request, 404, 'auth.user_not_found');
        return I18nService::ok($request, LivePermissionService::myList((int)$user['id'], max(1, (int)$request->get('page', 1))));
    }

    public function start(Request $request)
    {
        $uid = (string)$request->userId;
        $user = Db::table('users')->where('user_id', $uid)->field('id')->find();
        if (!$user) return I18nService::fail($request, 404, 'auth.user_not_found');
        if (!ProjectFeatureService::allowsIm($uid, ProjectFeatureService::LIVE)) return I18nService::fail($request, 403, 'project.live_forbidden');
        if (!LivePermissionService::current((int)$user['id'])['can_start']) return I18nService::fail($request, 403, 'live.permission_required');
        $rtc = new TencentRtcService(); $live = new TencentLiveService();
        if (!$rtc->isAvailable() || !$live->isAvailable()) return I18nService::fail($request, 503, 'live.unavailable');
        $title = mb_substr(trim((string)$request->post('title', '')), 0, 120) ?: 'Halo 直播';
        $pushFarm = $this->pushFarm($request) ? 1 : 0;
        $streamId = 'live_' . strtolower(bin2hex(random_bytes(10)));
        $roomName = 'linkx_live_' . strtolower(bin2hex(random_bytes(10)));
        $now = date('Y-m-d H:i:s');
        $stream = Db::transaction(function () use ($uid, $title, $streamId, $roomName, $now, $pushFarm) {
            Db::table('users')->where('user_id', $uid)->lock(true)->find();
            $active = Db::table('live_streams')->where('creator_id', $uid)->whereIn('status', ['starting', 'live'])->order('id', 'desc')->find();
            if ($active) {
                $resumed = LiveInteractionService::touchHost($active);
                if ($resumed) return $resumed;
                // Stop/expiry may have committed after the candidate read.
                // A new start gets a new room; never reuse that terminal row.
            }
            $id = Db::table('live_streams')->insertGetId(['stream_id'=>$streamId,'room_name'=>$roomName,'creator_id'=>$uid,'title'=>$title,'status'=>'starting','push_farm'=>$pushFarm,'host_last_seen_at'=>$now,'created_at'=>$now,'updated_at'=>$now]);
            return Db::table('live_streams')->where('id', $id)->find();
        });
        $actualStreamId = (string)$stream['stream_id'];
        $snapshot = $this->snapshot($stream, true);
        RealtimeEventService::publishLive($actualStreamId, 'live.started', [
            'snapshot' => $this->snapshot($stream),
            'creator_id' => (string)$stream['creator_id'],
        ]);
        if ($actualStreamId === $streamId) {
            try { LiveReservationService::claim($uid, $actualStreamId); } catch (\Throwable $e) {}
            $this->adoptReservationFarmFlag($uid, $actualStreamId);
        }
        return I18nService::ok($request, $this->withAudienceGate($stream, $snapshot));
    }

    /** Missing or any other value stays off. Only an explicit check reaches the farm. */
    private function pushFarm(Request $request): bool
    {
        $value = $request->post('push_farm', 0);
        if (is_string($value)) $value = strtolower(trim($value));
        return in_array($value, [1, '1', true, 'true'], true);
    }

    /** A preview that was already checked still publishes when the host starts it. */
    private function adoptReservationFarmFlag(string $uid, string $streamId): void
    {
        $flagged = Db::table('live_reservations')->where('creator_id', $uid)->where('stream_id', $streamId)->where('push_farm', 1)->find();
        if (!$flagged) return;
        Db::table('live_streams')->where('stream_id', $streamId)->where('creator_id', $uid)->update([
            'push_farm' => 1, 'updated_at' => date('Y-m-d H:i:s'),
        ]);
    }

    public function ready(Request $request)
    {
        $stream = $this->ownedStream($request); if (!$stream) return I18nService::fail($request, 404, 'live.not_found');
        $user = Db::table('users')->where('user_id', (string)$request->userId)->field('id')->find();
        if (!$user || !LivePermissionService::current((int)$user['id'])['can_start']) return I18nService::fail($request, 403, 'live.permission_required');
        if (!in_array($stream['status'], ['starting', 'live'], true)) return I18nService::fail($request, 409, 'live.not_found');
        $opens = LiveReservationService::audienceOpensAt((string)$stream['creator_id'], (string)$stream['stream_id']);
        if ($opens !== '') {
            $waiting = $this->snapshot($stream);
            $waiting['audience_opens_at'] = $opens;
            return I18nService::ok($request, $waiting);
        }
        $now = date('Y-m-d H:i:s');
        Db::table('live_streams')->where('id', $stream['id'])->whereIn('status', ['starting', 'live'])->update(['status'=>'live','started_at'=>$stream['started_at'] ?: $now,'host_last_seen_at'=>$now,'updated_at'=>$now]);
        $fresh = Db::table('live_streams')->where('id', $stream['id'])->find();
        if (!$fresh || $fresh['status'] !== 'live') return I18nService::fail($request, 409, 'live.not_found');
        $this->publishAudienceOpen($fresh);
        return I18nService::ok($request, $this->snapshot($fresh));
    }

    /** Viewers, reservation notices, and the farm catalog follow this row. */
    private function publishAudienceOpen(array $fresh): void
    {
        $snapshot = $this->snapshot($fresh);
        RealtimeEventService::publishLive((string)$fresh['stream_id'], 'live.ready', ['snapshot' => $snapshot]);
        try { LiveReservationService::attach((string)$fresh['creator_id'], (string)$fresh['stream_id']); } catch (\Throwable $e) {}
        try { SystemNoticeService::liveStarted($fresh); } catch (\Throwable $e) {}
    }

    public function stop(Request $request)
    {
        $stream = $this->ownedStream($request); if (!$stream) return I18nService::fail($request, 404, 'live.not_found');
        Db::transaction(function () use ($stream) {
            Db::table('live_streams')->where('id', $stream['id'])->lock(true)->find();
            Db::table('live_streams')->where('id', $stream['id'])->update(['status'=>'stopped','screen_presenter_id'=>'','stopped_at'=>date('Y-m-d H:i:s'),'updated_at'=>date('Y-m-d H:i:s')]);
            Db::table('live_cohosts')->where('stream_id', (string)$stream['stream_id'])->whereNull('left_at')->update(['status'=>'none','screen_status'=>'none','left_at'=>date('Y-m-d H:i:s')]);
        });
        $fresh = Db::table('live_streams')->where('id', $stream['id'])->find();
        $snapshot = $this->snapshot($fresh);
        RealtimeEventService::publishLive((string)$fresh['stream_id'], 'live.stopped', ['snapshot' => $snapshot]);
        try { SystemNoticeService::liveEnded((string)$fresh['stream_id']); } catch (\Throwable $e) {}
        return I18nService::ok($request, $snapshot);
    }

    public function heartbeat(Request $request)
    {
        $stream = $this->ownedStream($request);
        if (!$stream || !in_array($stream['status'], ['starting', 'live'], true)) return I18nService::fail($request, 404, 'live.not_found');
        // The host page calls ready when viewers may enter. A background tab
        // can keep this heartbeat alive and still miss that call. Open here
        // once the reserved time has passed. A future reservation stays starting.
        $due = ($stream['status'] ?? '') === 'starting'
            && LiveReservationService::audienceOpensAt((string)$stream['creator_id'], (string)$stream['stream_id']) === '';
        $opened = false;
        $fresh = LiveInteractionService::touchHost($stream, $due, $opened);
        if (!$fresh) return I18nService::fail($request, 404, 'live.not_found');
        if ($opened) $this->publishAudienceOpen($fresh);
        return I18nService::ok($request, [
            'ok' => true,
            'status' => (string)$fresh['status'],
            'viewer_count' => $this->viewerCount((string)$fresh['stream_id']),
        ]);
    }

    public function join(Request $request)
    {
        $id = trim((string)$request->post('stream_id', ''));
        $stream = $this->chatStream($id);
        if (!$stream) return I18nService::fail($request, 404, 'live.not_found');
        $denied = $this->guardLive($request, $stream);
        if ($denied) return $denied;
        $rtc = new TencentRtcService();
        if (!$rtc->isAvailable()) return I18nService::fail($request, 503, 'live.unavailable');
        $uid = (string)$request->userId;
        $mode = (string)$request->post('mode', 'viewer');
        try {
            if ($mode === 'cohost') {
                if ($uid === $stream['creator_id']) throw new \DomainException('live.creator_cohost');
                LiveInteractionService::act($id, $uid, 'activate');
                $this->publishInteractionEvent($id, 'activate', $uid, '');
            }
            $this->touchViewer($stream, $uid);
            return I18nService::ok($request, [
                'is_creator' => $uid === $stream['creator_id'],
                'can_cohost' => $uid !== $stream['creator_id'],
                // Passive viewers only need logger identity, never a publishing ticket.
                'tencent_credentials' => $mode === 'cohost'
                    ? $rtc->credentials($stream['room_name'], $uid)
                    : $rtc->publicIdentity($uid),
            ]);
        } catch (\DomainException $e) { return I18nService::fail($request, 409, $e->getMessage()); }
    }

    public function interactionState(Request $request)
    {
        try { return I18nService::ok($request, LiveInteractionService::state(trim((string)$request->get('stream_id', '')), (string)$request->userId)); }
        catch (\DomainException $e) { return I18nService::fail($request, 409, $e->getMessage()); }
    }

    public function interaction(Request $request)
    {
        try {
            $streamId = trim((string)$request->post('stream_id', ''));
            $actor = (string)$request->userId;
            $action = trim((string)$request->post('action', ''));
            $target = trim((string)$request->post('user_id', ''));
            $previousPresenter = '';
            if ($action === 'screen_stop') {
                $previousPresenter = (string)(Db::table('live_streams')->where('stream_id', $streamId)->value('screen_presenter_id') ?: '');
            }
            $snapshot = LiveInteractionService::act(
                $streamId, $actor, $action, $target
            );
            if ($action !== 'heartbeat') $this->publishInteractionEvent($streamId, $action, $actor, $target ?: $previousPresenter);
            return I18nService::ok($request, $snapshot);
        } catch (\DomainException $e) { return I18nService::fail($request, 409, $e->getMessage()); }
    }

    public function cohostHeartbeat(Request $request)
    {
        try { return I18nService::ok($request, LiveInteractionService::act(trim((string)$request->post('stream_id', '')), (string)$request->userId, 'heartbeat')); }
        catch (\DomainException $e) { return I18nService::fail($request, 409, $e->getMessage()); }
    }

    public function cohostLeave(Request $request)
    {
        try {
            $streamId = trim((string)$request->post('stream_id', ''));
            $actor = (string)$request->userId;
            $result = LiveInteractionService::act($streamId, $actor, 'leave');
            $this->publishInteractionEvent($streamId, 'leave', $actor, '');
            return I18nService::ok($request, $result);
        }
        catch (\DomainException $e) { return I18nService::fail($request, 409, $e->getMessage()); }
    }

    public function status(Request $request)
    {
        $streamId = trim((string)$request->get('stream_id', ''));
        if ($streamId === '' || str_starts_with($streamId, 'meeting_')) return I18nService::fail($request, 404, 'live.not_found');
        $stream = Db::table('live_streams')->where('stream_id', $streamId)->find();
        if (!$stream) return I18nService::fail($request, 404, 'live.not_found');
        $denied = $this->guardLive($request, $stream);
        if ($denied) return $denied;
        $stream = $this->attachCreators([$stream])[0];
        $this->touchViewer($stream, (string)$request->userId);
        $data = $this->hideUntilAudience($stream, $this->snapshot($stream, false, true));
        $data['can_cohost'] = (string)$request->userId !== '' && (string)$request->userId !== (string)$stream['creator_id'];
        $data['viewer_count'] = $this->viewerCount($streamId);
        return I18nService::ok($request, $data);
    }

    public function chat(Request $request)
    {
        $stream = $this->chatStream((string)$request->get('stream_id', ''));
        if (!$stream) return I18nService::fail($request, 404, 'live.not_found');
        $denied = $this->guardLive($request, $stream);
        if ($denied) return $denied;
        $this->touchViewer($stream, (string)$request->userId);
        $limit = max(1, min(100, (int)$request->get('limit', 100)));
        $after = max(0, (int)$request->get('after_id', 0));
        $query = Db::table('live_chat_messages')->alias('c')
            ->leftJoin('users u', 'u.user_id = c.user_id')
            ->where('c.stream_id', (string)$stream['stream_id'])
            ->field('c.id,c.user_id,c.content,c.created_at,u.nickname,u.username');
        if ($after > 0) {
            $rows = $query->where('c.id', '>', $after)->order('c.id', 'asc')->limit($limit)->select()->toArray();
        } else {
            $rows = array_reverse($query->order('c.id', 'desc')->limit($limit)->select()->toArray());
        }
        return I18nService::ok($request, ['messages' => array_map(static function ($row) {
            return [
                'id' => (int)$row['id'],
                'user_id' => (string)$row['user_id'],
                'user_name' => (string)($row['nickname'] ?: ($row['username'] ?: $row['user_id'])),
                'content' => (string)$row['content'],
                'created_at' => $row['created_at'],
            ];
        }, $rows)]);
    }

    public function chatSend(Request $request)
    {
        $stream = $this->chatStream((string)$request->post('stream_id', ''));
        if (!$stream || $stream['status'] !== 'live') return I18nService::fail($request, 404, 'live.not_found');
        $denied = $this->guardLive($request, $stream);
        if ($denied) return $denied;
        $this->touchViewer($stream, (string)$request->userId);
        $content = trim((string)$request->post('content', ''));
        if ($content === '') return I18nService::fail($request, 400, 'live.chat_empty');
        if ((function_exists('mb_strlen') ? mb_strlen($content, 'UTF-8') : strlen($content)) > 500) {
            return I18nService::fail($request, 400, 'live.chat_too_long');
        }
        if ($this->chatBlockedBySensitive($content)) return I18nService::fail($request, 400, 'live.chat_sensitive');
        $userId = (string)$request->userId;
        $now = date('Y-m-d H:i:s');
        $id = Db::transaction(function () use ($stream, $userId, $content, $now) {
            Db::table('users')->where('user_id', $userId)->lock(true)->find();
            $last = Db::table('live_chat_messages')->where(['stream_id'=>$stream['stream_id'], 'user_id'=>$userId])->order('id', 'desc')->find();
            if ($last && strtotime($last['created_at']) >= time() - 1) return 0;
            return Db::table('live_chat_messages')->insertGetId([
            'stream_id' => (string)$stream['stream_id'],
            'user_id' => $userId,
            'content' => $content,
            'created_at' => $now,
            ]);
        });
        if (!$id) return I18nService::fail($request, 429, 'live.chat_rate_limit');
        $user = Db::table('users')->where('user_id', $userId)->field('nickname,username')->find() ?: [];
        $message = [
            'id' => (int)$id,
            'user_id' => $userId,
            'user_name' => (string)($user['nickname'] ?? ($user['username'] ?? $userId)),
            'content' => $content,
            'created_at' => $now,
        ];
        RealtimeEventService::publishLive((string)$stream['stream_id'], 'live.chat.message', ['message' => $message]);
        return I18nService::ok($request, $message);
    }

    private function guardLive(Request $request, array $stream)
    {
        $uid = (string)$request->userId;
        if (!ProjectFeatureService::allowsIm($uid, ProjectFeatureService::LIVE)) {
            return I18nService::fail($request, 403, 'project.live_forbidden');
        }
        $viewer = ProjectScope::userByIm($uid);
        $creator = ProjectScope::userByIm((string)($stream['creator_id'] ?? ''));
        if (!$viewer || !$creator || !ProjectScope::sameProject($viewer, $creator)) {
            return I18nService::fail($request, 404, 'live.not_found');
        }
        return null;
    }

    private function chatStream(string $streamId): ?array
    {
        $streamId = trim($streamId);
        if ($streamId === '' || str_starts_with($streamId, 'meeting_')) return null;
        $stream = Db::table('live_streams')->where('stream_id', $streamId)
            ->whereIn('status', ['starting', 'live'])->find();
        return $stream ?: null;
    }

    private function chatBlockedBySensitive(string $content): bool
    {
        try {
            $words = Db::table('sensitive_words')->where('status', 1)->select()->toArray();
        } catch (\Throwable $e) {
            return false;
        }
        foreach ($words as $word) {
            $pattern = trim((string)($word['word'] ?? ''));
            if ($pattern === '') continue;
            $hit = ((int)($word['match_type'] ?? 1) === 2)
                ? (@preg_match('~' . str_replace('~', '\\~', $pattern) . '~iu', $content) === 1)
                : (function_exists('mb_stripos') ? mb_stripos($content, $pattern) !== false : stripos($content, $pattern) !== false);
            if (!$hit) continue;
            if ((int)($word['action'] ?? 1) === 2) continue;
            return true;
        }
        return false;
    }

    private function publishInteractionEvent(string $streamId, string $action, string $actor, string $target = ''): void
    {
        $stream = Db::table('live_streams')->where('stream_id', $streamId)->field('creator_id,screen_presenter_id')->find() ?: [];
        $notify = array_values(array_unique(array_filter([(string)($stream['creator_id'] ?? ''), $actor, $target])));
        RealtimeEventService::publishLive($streamId, 'live.interaction.changed', [
            'action' => $action,
            'actor_user_id' => $actor,
            'target_user_id' => $target,
            'notify_user_ids' => $notify,
            'screen_presenter_id' => (string)($stream['screen_presenter_id'] ?? ''),
        ]);
    }


    private function ownedStream(Request $request): ?array
    {
        $id = (int)$request->post('live_id', 0); $streamId = trim((string)$request->post('stream_id', ''));
        $q = Db::table('live_streams')->where('creator_id', (string)$request->userId);
        if ($id > 0) $q->where('id', $id); elseif ($streamId !== '') $q->where('stream_id', $streamId); else return null;
        $row = $q->find(); return $row ?: null;
    }

    /** A healthy realtime client only hits status about every 30 seconds. */
    private const VIEWER_WINDOW_SECONDS = 70;

    private function touchViewer(array $stream, string $userId): void
    {
        if ($userId === '' || $userId === (string)($stream['creator_id'] ?? '')) return;
        if (!in_array((string)($stream['status'] ?? ''), ['starting', 'live'], true)) return;
        $streamId = (string)($stream['stream_id'] ?? '');
        if ($streamId === '') return;
        LiveViewerStats::record($streamId, $userId);
    }

    private function canSetVirtual(Request $request): bool
    {
        $user = Db::table('users')->where('user_id', (string)$request->userId)->field('id')->find();
        return (bool)($user && LivePermissionService::current((int)$user['id'])['can_start']);
    }

    private function viewerCount(string $streamId): int
    {
        if ($streamId === '') return LiveAudience::virtual();
        return $this->viewerCounts([$streamId])[$streamId] ?? LiveAudience::virtual();
    }

    /** One grouped count for a list. A missing viewer table must not fail the list. */
    private function viewerCounts(array $streamIds): array
    {
        $ids = array_values(array_filter(array_unique(array_map('strval', $streamIds))));
        if (!$ids) return [];
        $virtual = LiveAudience::virtual();
        $counts = [];
        foreach ($ids as $id) $counts[$id] = $virtual;
        try {
            $rows = Db::table('live_viewers')->whereIn('stream_id', $ids)
                ->where('last_seen_at', '>=', date('Y-m-d H:i:s', time() - self::VIEWER_WINDOW_SECONDS))
                ->field('stream_id, COUNT(*) as viewers')
                ->group('stream_id')
                ->select()->toArray();
        } catch (\Throwable $e) {
            return $counts;
        }
        foreach ($rows as $row) {
            $id = (string)$row['stream_id'];
            if (!isset($counts[$id])) continue;
            $counts[$id] = LiveAudience::shown((int)$row['viewers'], $virtual);
        }
        return $counts;
    }

    /** Attach nickname and username in one query. Missing keys make snapshot look them up. */
    private function attachCreators(array $rows): array
    {
        $ids = [];
        foreach ($rows as $row) {
            $id = (string)($row['creator_id'] ?? '');
            if ($id !== '') $ids[$id] = true;
        }
        $users = [];
        if ($ids) {
            try {
                $found = Db::table('users')->whereIn('user_id', array_keys($ids))->field('user_id,nickname,username')->select()->toArray();
                foreach ($found as $user) $users[(string)$user['user_id']] = $user;
            } catch (\Throwable $e) {
                $users = [];
            }
        }
        foreach ($rows as &$row) {
            $user = $users[(string)($row['creator_id'] ?? '')] ?? [];
            $row['creator_nickname'] = (string)($user['nickname'] ?? '');
            $row['creator_username'] = (string)($user['username'] ?? '');
        }
        unset($row);
        return $rows;
    }

    private function creatorName(array $stream): string
    {
        if (!array_key_exists('creator_nickname', $stream)) {
            $attached = $this->attachCreators([$stream]);
            $stream = $attached[0];
        }
        $nick = trim((string)($stream['creator_nickname'] ?? ''));
        if ($nick !== '') return $nick;
        $name = trim((string)($stream['creator_username'] ?? ''));
        return $name !== '' ? $name : '主播';
    }

    /** Host setup keeps the room. Viewers stay out until the reserved clock. */
    private function withAudienceGate(array $stream, array $data): array
    {
        $opens = LiveReservationService::audienceOpensAt((string)$stream['creator_id'], (string)$stream['stream_id']);
        if ($opens !== '') $data['audience_opens_at'] = $opens;
        return $data;
    }

    private function hideUntilAudience(array $stream, array $data): array
    {
        $opens = LiveReservationService::audienceOpensAt((string)$stream['creator_id'], (string)$stream['stream_id']);
        if ($opens === '' || !in_array((string)($stream['status'] ?? ''), ['starting', 'live'], true)) return $data;
        $data['status'] = 'preparing';
        $data['audience_opens_at'] = $opens;
        $data['playback_url'] = '';
        $data['playback_hls_url'] = '';
        $data['playback_flv_url'] = '';
        return $data;
    }

    private function snapshot(array $stream, bool $withCredentials = false, bool $withSpeakers = false): array
    {
        $live = new TencentLiveService();
        $streamId = (string)$stream['stream_id'];
        $data = ['id'=>(int)$stream['id'],'stream_id'=>$streamId,'title'=>(string)$stream['title'],'creator_id'=>(string)$stream['creator_id'],'creator_name'=>$this->creatorName($stream),'status'=>(string)$stream['status'],'screen_presenter_id'=>(string)($stream['screen_presenter_id'] ?? ''),'playback_url'=>$live->playbackUrl($streamId,'webrtc'),'playback_hls_url'=>$live->playbackUrl($streamId,'hls'),'playback_flv_url'=>$live->playbackUrl($streamId,'flv'),'started_at'=>$stream['started_at'] ?? null];
        if ($withCredentials) $data['tencent_credentials'] = (new TencentRtcService())->credentials((string)$stream['room_name'], (string)$stream['creator_id']);
        if ($withSpeakers) $data['speakers'] = $this->activeSpeakers($streamId);
        return $data;
    }

    /** Active cohosts only. Pending requests stay off the public watch page. */
    private function activeSpeakers(string $streamId): array
    {
        try {
            $rows = Db::table('live_cohosts')->alias('c')->leftJoin('users u', 'u.user_id=c.user_id')->where('c.stream_id', $streamId)->where('c.status', 'active')->whereNull('c.left_at')->field('c.user_id,u.nickname,u.username')->order('c.created_at')->select()->toArray();
        } catch (\Throwable $e) {
            return [];
        }
        $speakers = [];
        foreach ($rows as $row) {
            $name = trim((string)($row['nickname'] ?: ($row['username'] ?? '')));
            $speakers[] = ['user_id' => (string)$row['user_id'], 'name' => $name !== '' ? $name : '连麦'];
        }
        return $speakers;
    }
}
