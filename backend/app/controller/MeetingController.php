<?php

namespace app\controller;

use app\service\I18nService;
use app\service\ProjectFeatureService;
use app\service\ProjectScope;
use app\service\TencentRtcService;
use app\service\TencentLiveService;
use app\service\RealtimeEventService;
use app\util\LiveKitUtil;
use think\Request;
use think\facade\Config;
use think\facade\Db;

/** Meeting-code based multi-party rooms. Media bytes never pass through PHP. */
class MeetingController
{
    private const DEFAULT_EXPIRY = 7200;
    private const DEFAULT_LIMIT = 20;

    public function config(Request $request)
    {
        $uid = (string)$request->userId;
        $defaults = $this->meetingDefaults();
        $permission = $this->meetingPermission($uid);
        return I18nService::ok($request, ['defaults' => $defaults, 'permissions' => $permission]);
    }

    public function create(Request $request)
    {
        $userId = (string)$request->userId;
        $permission = $this->meetingPermission($userId);
        $defaults = $this->meetingDefaults();
        if (!$permission['can_start']) return I18nService::fail($request, 403, 'meeting.quick_forbidden');
        $type = strtolower(trim((string)$request->post('meeting_type', 'video')));
        if (!in_array($type, ['audio', 'video'], true)) return I18nService::fail($request, 400, 'meeting.invalid_type');
        $max = $this->effectiveLimit($request->post('max_participants'), $permission, $defaults);
        $duration = $this->effectiveDuration($request->post('duration_minutes'), $permission, $defaults);
        $expiresIn = $duration * 60;
        $title = mb_substr(trim((string)$request->post('title', '')), 0, 120);
        $password = trim((string)$request->post('password', ''));
        if (strlen($password) > 64) return I18nService::fail($request, 400, 'meeting.invalid_password');
        $now = date('Y-m-d H:i:s'); $expiresAt = date('Y-m-d H:i:s', time() + $expiresIn);
        for ($attempt = 0; $attempt < 8; $attempt++) {
            try {
                $code = (string)random_int(100000000, 999999999); $room = 'meeting_' . bin2hex(random_bytes(12));
                $meetingId = Db::table('meetings')->insertGetId(['meeting_code'=>$code,'title'=>$title,'creator_id'=>$userId,'meeting_type'=>$type,'room_name'=>$room,'password_hash'=>$password===''?null:password_hash($password,PASSWORD_DEFAULT),'status'=>'created','max_participants'=>$max,'effective_max_participants'=>$max,'effective_duration_minutes'=>$duration,'expires_at'=>$expiresAt,'created_mode'=>'quick','created_at'=>$now,'updated_at'=>$now]);
                Db::table('meeting_participants')->insert(['meeting_id'=>$meetingId,'user_id'=>$userId,'role'=>'host','status'=>'joined','joined_at'=>$now,'last_heartbeat_at'=>$now,'created_at'=>$now,'updated_at'=>$now]);
                $snapshot = $this->snapshot($meetingId, $userId);
                RealtimeEventService::publishMeeting($meetingId, 'meeting.participant_joined', [
                    'user_id' => $userId,
                    'role' => 'host',
                    'snapshot' => $this->publicSnapshot(Db::table('meetings')->where('id', $meetingId)->find()),
                ]);
                RealtimeEventService::publishUser($userId, 'meeting.created', [
                    'meeting_id' => (string)$meetingId,
                    'snapshot' => $this->publicSnapshot(Db::table('meetings')->where('id', $meetingId)->find()),
                ]);
                return I18nService::ok($request, $snapshot);
            } catch (\Throwable $e) { if ($attempt === 7) return I18nService::fail($request, 500, 'meeting.create_failed'); }
        }
        return I18nService::fail($request, 500, 'meeting.create_failed');
    }

    public function schedule(Request $request)
    {
        $userId = (string)$request->userId; $permission = $this->meetingPermission($userId); $defaults = $this->meetingDefaults();
        if (!$permission['can_schedule']) return I18nService::fail($request, 403, 'meeting.schedule_forbidden');
        $start = strtotime((string)$request->post('scheduled_start_at', '')); if (!$start || $start < time()) return I18nService::fail($request, 400, 'meeting.schedule_invalid');
        $duration = $this->effectiveDuration(null, $permission, $defaults); $max = $this->effectiveLimit(null, $permission, $defaults);
        $title = mb_substr(trim((string)$request->post('title', '')), 0, 120); $password = trim((string)$request->post('password', '')); if (strlen($password) > 64) return I18nService::fail($request, 400, 'meeting.invalid_password');
        $now = date('Y-m-d H:i:s'); $expiresAt = date('Y-m-d H:i:s', $start + $duration * 60);
        for ($attempt = 0; $attempt < 8; $attempt++) { try { $code=(string)random_int(100000000,999999999); $room='meeting_'.bin2hex(random_bytes(12)); $id=Db::table('meetings')->insertGetId(['meeting_code'=>$code,'title'=>$title,'creator_id'=>$userId,'meeting_type'=>'video','room_name'=>$room,'password_hash'=>$password===''?null:password_hash($password,PASSWORD_DEFAULT),'status'=>'scheduled','max_participants'=>$max,'effective_max_participants'=>$max,'effective_duration_minutes'=>$duration,'scheduled_start_at'=>date('Y-m-d H:i:s',$start),'scheduled_duration_minutes'=>$duration,'expires_at'=>$expiresAt,'created_mode'=>'scheduled','created_at'=>$now,'updated_at'=>$now]); $snapshot=$this->publicSnapshot(Db::table('meetings')->where('id',$id)->find()); RealtimeEventService::publishMeeting((int)$id,'meeting.snapshot',['snapshot'=>$snapshot]); RealtimeEventService::publishUser($userId,'meeting.scheduled',['meeting_id'=>(string)$id,'snapshot'=>$snapshot]); return I18nService::ok($request, $snapshot + ['meeting_id'=>(string)$id,'role'=>'host']); } catch (\Throwable $e) { if ($attempt===7) return I18nService::fail($request,500,'meeting.create_failed'); } }
        return I18nService::fail($request, 500, 'meeting.create_failed');
    }

    public function startScheduled(Request $request)
    {
        $meeting = Db::table('meetings')->where('id',(int)$request->post('meeting_id',0))->find(); if (!$meeting || $meeting['created_mode'] !== 'scheduled') return I18nService::fail($request,404,'meeting.not_found');
        if ((string)$meeting['creator_id'] !== (string)$request->userId) return I18nService::fail($request,403,'meeting.start_forbidden');
        if (!$this->meetingPermission((string)$request->userId)['can_start']) return I18nService::fail($request,403,'meeting.start_forbidden');
        $now=date('Y-m-d H:i:s'); $userId=(string)$request->userId; $existing=Db::table('meeting_participants')->where(['meeting_id'=>$meeting['id'],'user_id'=>$userId])->find(); $payload=['role'=>'host','status'=>'joined','joined_at'=>$now,'left_at'=>null,'removed_at'=>null,'last_heartbeat_at'=>$now,'updated_at'=>$now]; if ($existing) { Db::table('meeting_participants')->where('id',$existing['id'])->update($payload); } else { Db::table('meeting_participants')->insert($payload+['meeting_id'=>$meeting['id'],'user_id'=>$userId,'created_at'=>$now]); } $this->applyScheduledLifecycle((int)$meeting['id']); return I18nService::ok($request,$this->snapshot((int)$meeting['id'],$userId));
    }

    public function scheduleCancel(Request $request) { $meetingId=(int)$request->post('meeting_id',$request->post('id',0)); $meeting=$meetingId>0?Db::table('meetings')->where(['id'=>$meetingId,'creator_id'=>(string)$request->userId])->find():null; if(!$meeting || $meeting['created_mode']!=='scheduled' || $meeting['status']!=='scheduled') return I18nService::fail($request,404,'meeting.not_found'); Db::table('meetings')->where('id',$meeting['id'])->update(['status'=>'cancelled','cancelled_at'=>date('Y-m-d H:i:s'),'updated_at'=>date('Y-m-d H:i:s')]); $snapshot=$this->publicSnapshot(Db::table('meetings')->where('id',$meeting['id'])->find()); RealtimeEventService::publishMeeting((int)$meeting['id'], 'meeting.cancelled', ['cancelled_by'=>(string)$request->userId,'snapshot'=>$snapshot]); RealtimeEventService::publishUser((string)$request->userId,'meeting.cancelled',['meeting_id'=>(string)$meeting['id'],'snapshot'=>$snapshot]); return I18nService::ok($request,$snapshot); }
    public function scheduleUpdate(Request $request) { $meeting=$this->ownedMeeting($request); if(!$meeting || $meeting['created_mode']!=='scheduled' || $meeting['status']!=='scheduled') return I18nService::fail($request,404,'meeting.not_found'); $start=strtotime((string)$request->post('scheduled_start_at','')); $permission=$this->meetingPermission((string)$request->userId); $defaults=$this->meetingDefaults(); if(!$permission['can_schedule']) return I18nService::fail($request,403,'meeting.schedule_forbidden'); if(!$start || $start<time()) return I18nService::fail($request,400,'meeting.schedule_invalid'); $duration=$this->effectiveDuration($request->post('duration_minutes'),$permission,$defaults); $max=$this->effectiveLimit($request->post('max_participants'),$permission,$defaults); Db::table('meetings')->where('id',$meeting['id'])->update(['title'=>mb_substr(trim((string)$request->post('title',$meeting['title'])),0,120),'scheduled_start_at'=>date('Y-m-d H:i:s',$start),'scheduled_duration_minutes'=>$duration,'effective_duration_minutes'=>$duration,'max_participants'=>$max,'effective_max_participants'=>$max,'expires_at'=>date('Y-m-d H:i:s',$start+$duration*60),'updated_at'=>date('Y-m-d H:i:s')]); $snapshot=$this->publicSnapshot(Db::table('meetings')->where('id',$meeting['id'])->find()); RealtimeEventService::publishMeeting((int)$meeting['id'],'meeting.snapshot',['snapshot'=>$snapshot]); RealtimeEventService::publishUser((string)$request->userId,'meeting.updated',['meeting_id'=>(string)$meeting['id'],'snapshot'=>$snapshot]); return I18nService::ok($request,$snapshot); }

    public function myRooms(Request $request) {
        $uid = (string)$request->userId;
        $this->reconcileExpired();
        $page = max(1, (int)$request->get('page', 1));
        $size = max(1, min(50, (int)$request->get('page_size', 20)));
        $rows = Db::table('meetings')
            ->where('creator_id', $uid)
            ->field('id,meeting_code,title,creator_id,meeting_type,status,created_mode,max_participants,effective_max_participants,effective_duration_minutes,expires_at,started_at,ended_at,cancelled_at,scheduled_start_at,scheduled_duration_minutes,created_at,updated_at,IF(password_hash IS NOT NULL AND password_hash <> "", 1, 0) as has_password')
            ->order('id', 'desc')
            ->paginate($size, false, ['page' => $page]);
        return I18nService::ok($request, $rows);
    }

    public function status(Request $request)
    {
        $code = trim((string)$request->get('meeting_code', ''));
        if (!preg_match('/^\d{6,9}$/', $code)) return I18nService::fail($request, 400, 'meeting.invalid_code');
        $meeting = Db::table('meetings')->where('meeting_code', $code)->find();
        if ($meeting) $meeting = $this->applyScheduledLifecycle((int)$meeting['id']) ?: $meeting;
        if (!$meeting || $this->isExpired($meeting)) return I18nService::fail($request, 404, 'meeting.not_found');
        $denied = $this->guardMeetingProject($request, $meeting);
        if ($denied) return $denied;
        return I18nService::ok($request, $this->publicSnapshot($meeting));
    }

    public function join(Request $request)
    {
        $userId = (string)$request->userId; $code = trim((string)$request->post('meeting_code', ''));
        if (!preg_match('/^\d{6,9}$/', $code)) return I18nService::fail($request, 400, 'meeting.invalid_code');
        $meeting = Db::table('meetings')->where('meeting_code', $code)->find();
        if (!$meeting || $this->isExpired($meeting) || in_array($meeting['status'], ['ended','cancelled'], true)) return I18nService::fail($request, 404, 'meeting.not_found');
        $denied = $this->guardMeetingProject($request, $meeting);
        if ($denied) return $denied;
        $joinPermission = $this->meetingPermission($userId);
        $defaults = $this->meetingDefaults();
        if ($userId !== (string)$meeting['creator_id'] && !$joinPermission['can_join']) return I18nService::fail($request, 403, 'meeting.join_forbidden');
        $password = trim((string)$request->post('password', ''));
        if (!$this->acceptMeetingPassword($meeting, $userId, $password)) {
            return I18nService::fail($request, 403, $password === '' ? 'meeting.password_required' : 'meeting.password_invalid');
        }
        // A guest must not take a seat before the appointment. That used to
        // mark the room active and start the duration clock early. The host
        // can still enter; the clock stays on scheduled_start_at.
        if (($meeting['created_mode'] ?? '') === 'scheduled'
            && ($meeting['status'] ?? '') === 'scheduled'
            && $userId !== (string)$meeting['creator_id']) {
            $startAt = strtotime((string)($meeting['scheduled_start_at'] ?? ''));
            if ($startAt && time() < $startAt) {
                return I18nService::fail($request, 403, 'meeting.not_started');
            }
        }
        $existing = Db::table('meeting_participants')->where(['meeting_id'=>$meeting['id'],'user_id'=>$userId])->find();
        $active = Db::table('meeting_participants')->where('meeting_id',$meeting['id'])->whereIn('status',['joining','joined'])->count();
        if (!$existing && $active >= (int)$meeting['max_participants']) return I18nService::fail($request, 409, 'meeting.full');
        $displayName = trim((string)$request->post('display_name', '')); if ($displayName !== '' && (function_exists('mb_strlen') ? mb_strlen($displayName, 'UTF-8') > 80 : strlen($displayName) > 240)) return I18nService::fail($request, 400, 'meeting.display_name_too_long');
        $now = date('Y-m-d H:i:s'); $payload = ['role'=>$userId===(string)$meeting['creator_id']?'host':'participant','status'=>'joined','joined_at'=>$now,'left_at'=>null,'removed_at'=>null,'last_heartbeat_at'=>$now,'updated_at'=>$now]; if ($displayName !== '') $payload['display_name']=$displayName;
        if ($existing) Db::table('meeting_participants')->where('id',$existing['id'])->update($payload); else Db::table('meeting_participants')->insert($payload+['meeting_id'=>$meeting['id'],'user_id'=>$userId,'created_at'=>$now]);
        if ($meeting['status'] === 'created') {
            $duration = max(5, (int)($meeting['effective_duration_minutes'] ?? $meeting['scheduled_duration_minutes'] ?? self::DEFAULT_EXPIRY / 60));
            Db::table('meetings')->where('id', $meeting['id'])->where('status', 'created')->update([
                'status' => 'active',
                'started_at' => $now,
                'expires_at' => date('Y-m-d H:i:s', time() + $duration * 60),
                'updated_at' => $now,
            ]);
        } elseif (($meeting['created_mode'] ?? '') === 'scheduled' && $meeting['status'] === 'scheduled') {
            $this->applyScheduledLifecycle((int)$meeting['id']);
        }
        $snapshot = $this->snapshot((int)$meeting['id'], $userId);
        RealtimeEventService::publishMeeting((int)$meeting['id'], 'meeting.participant_joined', [
            'user_id' => $userId,
            'role' => $payload['role'],
            'snapshot' => $this->publicSnapshot(Db::table('meetings')->where('id', $meeting['id'])->find()),
        ]);
        return I18nService::ok($request, $snapshot);
    }

    public function leave(Request $request) {
        $meetingId = (int)$request->post('meeting_id', $request->get('meeting_id', 0));
        $code = trim((string)$request->post('meeting_code', $request->get('meeting_code', '')));
        $query = Db::table('meetings');
        if ($meetingId > 0) $query->where('id', $meetingId);
        elseif ($code !== '') $query->where('meeting_code', $code);
        else return I18nService::fail($request, 404, 'meeting.not_found');
        $meeting = $query->find();
        if (!$meeting || $this->isExpired($meeting) || in_array($meeting['status'], ['ended', 'cancelled'], true)) {
            return I18nService::fail($request, 404, 'meeting.not_found');
        }
        $participant = Db::table('meeting_participants')
            ->where(['meeting_id' => $meeting['id'], 'user_id' => (string)$request->userId])
            ->find();
        if (!$participant || $participant['status'] === 'removed') {
            return I18nService::fail($request, 404, 'meeting.not_found');
        }
        $now = date('Y-m-d H:i:s');
        Db::table('meeting_participants')
            ->where(['meeting_id' => $meeting['id'], 'user_id' => (string)$request->userId])
            ->whereIn('status', ['joining', 'joined'])
            ->update(['status' => 'left', 'left_at' => $now, 'updated_at' => $now]);
        // A departing publisher must not leave a stale screen-share marker
        // behind. This only clears the marker when it belongs to this user;
        // another participant's active share is untouched.
        Db::table('meetings')
            ->where(['id' => $meeting['id'], 'screen_share_user_id' => (string)$request->userId])
            ->update([
                'screen_share_user_id' => null,
                'screen_share_started_at' => null,
                'screen_share_event' => Db::raw('screen_share_event + 1'),
                'updated_at' => $now,
            ]);
        // Leaving is deliberately not an end operation. In particular, the
        // creator remains the only host and the room stays joinable until
        // explicit end or expires_at.
        $fresh = Db::table('meetings')->where('id', $meeting['id'])->find();
        RealtimeEventService::publishMeeting((int)$meeting['id'], 'meeting.participant_left', [
            'user_id' => (string)$request->userId,
            'role' => $participant['role'] ?? 'participant',
            'reason' => (string)$request->userId === (string)$meeting['creator_id'] ? 'creator_left' : 'left',
            'meeting_continues' => true,
            'snapshot' => $this->publicSnapshot($fresh),
        ]);
        RealtimeEventService::publishUser((string)$request->userId, 'meeting.participant_left', [
            'meeting_id' => (string)$meeting['id'],
            'snapshot' => $this->publicSnapshot($fresh),
        ]);
        return I18nService::ok($request, $this->publicSnapshot($fresh));
    }

    /** Internal authorization endpoint used by the realtime gateway. */
    public function realtimeAuthorize(Request $request)
    {
        $channel = trim((string)$request->post('channel', ''));
        if (!preg_match('/^meeting:(\d+)$/', $channel, $match)) {
            return I18nService::ok($request, ['allowed' => false]);
        }
        $meeting = Db::table('meetings')->where('id', (int)$match[1])->find();
        if (!$meeting) {
            return I18nService::ok($request, ['allowed' => false]);
        }
        $participant = Db::table('meeting_participants')
            ->where(['meeting_id' => $meeting['id'], 'user_id' => (string)$request->userId])
            ->when(!in_array($meeting['status'], ['ended', 'expired', 'cancelled'], true), function ($query) {
                return $query->whereIn('status', ['invited', 'joining', 'joined']);
            })->find();
        return I18nService::ok($request, ['allowed' => (bool)$participant]);
    }

    public function end(Request $request) {
        $meetingId = (int)$request->post('meeting_id', $request->get('meeting_id', 0));
        $meeting = $meetingId > 0
            ? Db::table('meetings')->where(['id' => $meetingId, 'creator_id' => (string)$request->userId])->find()
            : null;
        if (!$meeting || $this->isExpired($meeting) || in_array($meeting['status'], ['ended', 'cancelled'], true)) {
            return I18nService::fail($request, 404, 'meeting.not_found');
        }
        $now = date('Y-m-d H:i:s');
        Db::table('meetings')->where('id', $meeting['id'])->update([
            'status' => 'ended',
            'ended_at' => $now,
            'updated_at' => $now,
            'screen_share_user_id' => null,
            'live_status' => 'stopped',
            'live_stopped_at' => $now,
        ]);
        Db::table('meeting_participants')
            ->where('meeting_id', $meeting['id'])
            ->whereIn('status', ['joining', 'joined'])
            ->update(['status' => 'left', 'left_at' => $now, 'updated_at' => $now]);
        $fresh = Db::table('meetings')->where('id', $meeting['id'])->find();
        RealtimeEventService::publishMeeting((int)$meeting['id'], 'meeting.ended', [
            'reason' => 'host_ended',
            'ended_by' => (string)$request->userId,
            'snapshot' => $this->publicSnapshot($fresh),
        ]);
        $participantIds = Db::table('meeting_participants')->where('meeting_id', $meeting['id'])->column('user_id');
        foreach ($participantIds as $participantId) {
            RealtimeEventService::publishUser((string)$participantId, 'meeting.ended', [
                'meeting_id' => (string)$meeting['id'],
                'reason' => 'host_ended',
            ]);
        }
        RealtimeEventService::publishUser((string)$request->userId, 'meeting.ended', [
            'meeting_id' => (string)$meeting['id'],
            'snapshot' => $this->publicSnapshot($fresh),
        ]);
        return I18nService::ok($request, $this->publicSnapshot($fresh));
    }
    public function participants(Request $request) { $id=(int)$request->get('meeting_id',0); $participant=$id>0?Db::table('meeting_participants')->where(['meeting_id'=>$id,'user_id'=>(string)$request->userId])->find():null; if($participant&&$participant['status']==='removed') return I18nService::ok($request,['participants'=>[],'removed'=>true]); $meeting=$this->memberMeeting($request); if(!$meeting) return I18nService::fail($request,404,'meeting.not_found'); $rows=Db::table('meeting_participants')->alias('p')->leftJoin('users u','u.user_id = p.user_id')->where('p.meeting_id',$meeting['id'])->whereIn('p.status',['invited','joining','joined'])->field('p.user_id,p.display_name,p.role,p.status,p.joined_at,p.last_heartbeat_at,u.nickname,u.username,u.avatar')->orderRaw("FIELD(p.role,'host','participant')")->order('p.joined_at','asc')->select()->toArray(); return I18nService::ok($request,['participants'=>array_map(static function($row){ return ['user_id'=>(string)$row['user_id'],'nickname'=>(string)($row['display_name'] ?: ($row['nickname'] ?: ($row['username'] ?: $row['user_id']))),'avatar'=>(string)($row['avatar'] ?? ''),'faceURL'=>(string)($row['avatar'] ?? ''),'role'=>$row['role'],'status'=>$row['status'],'joined_at'=>$row['joined_at'],'last_heartbeat_at'=>$row['last_heartbeat_at']]; },$rows),'removed'=>false]); }
    public function discussion(Request $request) { $meeting=$this->memberMeeting($request); if(!$meeting) return I18nService::fail($request,404,'meeting.not_found'); $limit=max(1,min(100,(int)$request->get('limit',100))); $after=max(0,(int)$request->get('after_id',0)); $query=Db::table('meeting_discussion_messages')->alias('d')->leftJoin('users u','u.user_id = d.user_id')->where('d.meeting_id',$meeting['id']); if($after>0)$query->where('d.id','>',$after); $rows=$query->field('d.id,d.user_id,d.content,d.created_at,u.nickname,u.username')->order('d.id','asc')->limit($limit)->select()->toArray(); return I18nService::ok($request,['messages'=>array_map(static function($row){ return ['id'=>(int)$row['id'],'user_id'=>(string)$row['user_id'],'user_name'=>(string)($row['nickname'] ?: ($row['username'] ?: $row['user_id'])),'content'=>(string)$row['content'],'created_at'=>$row['created_at']]; },$rows)]); }
    public function discussionSend(Request $request) { $meeting=$this->memberMeeting($request); if(!$meeting) return I18nService::fail($request,404,'meeting.not_found'); $content=trim((string)$request->post('content','')); if($content==='') return I18nService::fail($request,400,'meeting.discussion_empty'); if(function_exists('mb_strlen') ? mb_strlen($content,'UTF-8')>500 : strlen($content)>2000) return I18nService::fail($request,400,'meeting.discussion_too_long'); $now=date('Y-m-d H:i:s'); $userId=(string)$request->userId; $id=Db::table('meeting_discussion_messages')->insertGetId(['meeting_id'=>$meeting['id'],'user_id'=>$userId,'content'=>$content,'created_at'=>$now]); $user=Db::table('users')->where('user_id',$userId)->field('nickname,username')->find() ?: []; $message=['id'=>(int)$id,'user_id'=>$userId,'user_name'=>(string)($user['nickname'] ?? ($user['username'] ?? $userId)),'content'=>$content,'created_at'=>$now]; RealtimeEventService::publishMeeting((int)$meeting['id'],'meeting.discussion_message_created',['message'=>$message]); return I18nService::ok($request,$message); }
    public function kick(Request $request) { $meeting=$this->memberMeeting($request,true); if(!$meeting) return I18nService::fail($request,404,'meeting.not_found'); $target=trim((string)$request->post('user_id','')); if($target===''||$target===(string)$request->userId||$target===(string)$meeting['creator_id']) return I18nService::fail($request,403,'meeting.permission_denied'); $now=date('Y-m-d H:i:s'); $changed=Db::table('meeting_participants')->where(['meeting_id'=>$meeting['id'],'user_id'=>$target])->whereIn('status',['invited','joining','joined'])->update(['status'=>'removed','removed_at'=>$now,'left_at'=>$now,'updated_at'=>$now]); if(!$changed) return I18nService::fail($request,404,'meeting.participant_not_found'); $nodes=Config::get('livekit.nodes',[]); if(is_array($nodes)&&!empty($nodes[0])) { try { (new LiveKitUtil($nodes[0]))->removeParticipant($meeting['room_name'],$target); } catch (\Throwable $e) {} } RealtimeEventService::publishMeeting((int)$meeting['id'], 'meeting.participant_removed', ['user_id'=>$target, 'removed_by'=>(string)$request->userId]); return I18nService::ok($request); }
    public function muteAll(Request $request) { $meeting=$this->memberMeeting($request,true); if(!$meeting) return I18nService::fail($request,404,'meeting.not_found'); $event=(int)round(microtime(true)*1000); $muted=filter_var($request->post('muted',true),FILTER_VALIDATE_BOOLEAN); Db::table('meetings')->where('id',$meeting['id'])->update(['mute_all_event'=>$event,'updated_at'=>date('Y-m-d H:i:s')]); RealtimeEventService::publishMeeting((int)$meeting['id'], $muted ? 'meeting.mute_all' : 'meeting.mute_all_cleared', ['event_id'=>$event, 'by'=>(string)$request->userId]); return I18nService::ok($request,['event_id'=>$event,'muted'=>$muted]); }
    public function applyPermission(Request $request)
    {
        $user = Db::table('users')->where('user_id', (string)$request->userId)->field('id')->find();
        if (!$user) return I18nService::fail($request, 404, 'auth.user_not_found');
        if (!ProjectFeatureService::allowsIm((string)$request->userId, ProjectFeatureService::MEETING)) {
            return I18nService::fail($request, 403, 'project.meeting_forbidden');
        }
        try {
            $row = \app\service\MeetingPermissionApplyService::submit((int)$user['id'], [
                'want_start' => (int)$request->post('want_start', 0),
                'want_join' => (int)$request->post('want_join', 0),
                'want_schedule' => (int)$request->post('want_schedule', 0),
            ], (string)$request->post('description', ''));
            return I18nService::ok($request, $row, 'meeting.apply_submitted');
        } catch (\InvalidArgumentException $e) {
            return json(['code' => 400, 'msg' => $e->getMessage()]);
        } catch (\Throwable $e) {
            return I18nService::fail($request, 500, 'common.server_error');
        }
    }

    public function applyRecords(Request $request)
    {
        $user = Db::table('users')->where('user_id', (string)$request->userId)->field('id')->find();
        if (!$user) return I18nService::fail($request, 404, 'auth.user_not_found');
        $page = max(1, (int)$request->get('page', 1));
        $size = max(1, min(50, (int)$request->get('page_size', 20)));
        return I18nService::ok($request, \app\service\MeetingPermissionApplyService::myList((int)$user['id'], $page, $size));
    }

    public function records(Request $request) { $this->reconcileExpired(); $page=max(1,(int)$request->get('page',1)); $size=max(1,min(50,(int)$request->get('page_size',20))); $rows=Db::table('meeting_participants')->alias('p')->join('meetings m','m.id=p.meeting_id')->where('p.user_id',(string)$request->userId)->field('m.id,m.meeting_code,m.title,m.meeting_type,m.created_mode,m.status,m.max_participants,m.effective_max_participants,m.effective_duration_minutes,m.scheduled_start_at,m.scheduled_duration_minutes,m.expires_at,m.started_at,m.ended_at,m.cancelled_at,m.created_at,p.role')->order('m.id','desc')->paginate($size,false,['page'=>$page]); return I18nService::ok($request,$rows); }
    public function screenShareStart(Request $request){return $this->screenShare($request,true,false);} public function screenShareStop(Request $request){return $this->screenShare($request,false,false);} public function screenShareForceStop(Request $request){return $this->screenShare($request,false,true);}

    /** Legacy meeting-to-CDN relay. Kept for older App builds; standalone live uses /front/api/live/*. */
    public function liveStart(Request $request)
    {
        $meeting = $this->memberMeeting($request, true);
        $live = new TencentLiveService();
        if (!$meeting || in_array($meeting['status'], ['ended', 'expired', 'cancelled'], true)) return I18nService::fail($request, 404, 'meeting.not_found');
        if (!$live->isAvailable()) return I18nService::fail($request, 503, 'meeting.live_unavailable');
        $now = date('Y-m-d H:i:s');
        $streamId = trim((string)($meeting['live_stream_id'] ?? '')) ?: $live->streamId($meeting);
        if (!in_array((string)($meeting['live_status'] ?? 'idle'), ['starting', 'live'], true)) {
            Db::table('meetings')->where('id', $meeting['id'])->update([
                'live_status' => 'starting',
                'live_stream_id' => $streamId,
                'live_started_at' => null,
                'live_stopped_at' => null,
                'updated_at' => $now,
            ]);
        }
        $fresh = Db::table('meetings')->where('id', $meeting['id'])->find();
        $snapshot = $live->snapshot($fresh);
        RealtimeEventService::publishMeeting((int)$meeting['id'], 'meeting.live_changed', ['live' => $snapshot]);
        return I18nService::ok($request, $snapshot);
    }

    /** Legacy meeting-to-CDN relay. Kept for older App builds; standalone live uses /front/api/live/*. */
    public function liveReady(Request $request)
    {
        $meeting = $this->memberMeeting($request, true);
        if (!$meeting || in_array($meeting['status'], ['ended', 'expired', 'cancelled'], true)) return I18nService::fail($request, 404, 'meeting.not_found');
        $streamId = trim((string)$request->post('stream_id', ''));
        if ($streamId === '' || $streamId !== trim((string)($meeting['live_stream_id'] ?? ''))) return I18nService::fail($request, 400, 'meeting.live_invalid');
        if (!in_array((string)($meeting['live_status'] ?? 'idle'), ['starting', 'live'], true)) return I18nService::fail($request, 400, 'meeting.live_invalid');
        $now = date('Y-m-d H:i:s');
        Db::table('meetings')->where('id', $meeting['id'])->update(['live_status' => 'live', 'live_started_at' => $meeting['live_started_at'] ?: $now, 'live_stopped_at' => null, 'updated_at' => $now]);
        $fresh = Db::table('meetings')->where('id', $meeting['id'])->find();
        $snapshot = (new TencentLiveService())->snapshot($fresh);
        RealtimeEventService::publishMeeting((int)$meeting['id'], 'meeting.live_changed', ['live' => $snapshot]);
        return I18nService::ok($request, $snapshot);
    }

    /** Legacy meeting-to-CDN relay. Kept for older App builds; standalone live uses /front/api/live/*. */
    public function liveStop(Request $request)
    {
        $meeting = $this->memberMeeting($request, true);
        if (!$meeting) return I18nService::fail($request, 404, 'meeting.not_found');
        $now = date('Y-m-d H:i:s');
        Db::table('meetings')->where('id', $meeting['id'])->update(['live_status' => 'stopped', 'live_stopped_at' => $now, 'updated_at' => $now]);
        $fresh = Db::table('meetings')->where('id', $meeting['id'])->find();
        $snapshot = (new TencentLiveService())->snapshot($fresh);
        RealtimeEventService::publishMeeting((int)$meeting['id'], 'meeting.live_changed', ['live' => $snapshot]);
        return I18nService::ok($request, $snapshot);
    }

    /** Legacy meeting-to-CDN relay. Kept for older App builds; standalone live uses /front/api/live/*. */
    public function liveStatus(Request $request)
    {
        $id = (int)$request->get('meeting_id', 0);
        $code = trim((string)$request->get('meeting_code', ''));
        $query = Db::table('meetings');
        if ($id > 0) $query->where('id', $id);
        elseif ($code !== '') $query->where('meeting_code', $code);
        else return I18nService::fail($request, 400, 'meeting.invalid_code');
        $meeting = $query->find();
        if (!$meeting || $this->isExpired($meeting) || in_array($meeting['status'], ['ended', 'cancelled'], true)) return I18nService::fail($request, 404, 'meeting.not_found');
        return I18nService::ok($request, (new TencentLiveService())->snapshot($meeting));
    }

    private function screenShare(Request $request,bool $start,bool $force){$meeting=$this->memberMeeting($request); if(!$meeting||in_array($meeting['status'],['ended','expired'],true)) return I18nService::fail($request,404,'meeting.not_found'); $uid=(string)$request->userId; if($force&&(string)$meeting['creator_id']!==$uid)return I18nService::fail($request,403,'meeting.permission_denied'); $current=(string)($meeting['screen_share_user_id']??''); if($start){if($current!==''&&$current!==$uid)return I18nService::fail($request,409,'meeting.screen_busy'); Db::table('meetings')->where('id',$meeting['id'])->where(function($q)use($uid){$q->whereNull('screen_share_user_id')->whereOr('screen_share_user_id',$uid);})->update(['screen_share_user_id'=>$uid,'screen_share_started_at'=>date('Y-m-d H:i:s'),'screen_share_event'=>(int)$meeting['screen_share_event']+1,'updated_at'=>date('Y-m-d H:i:s')]);}else{if(!$force&&$current!==''&&$current!==$uid)return I18nService::fail($request,403,'meeting.permission_denied'); Db::table('meetings')->where('id',$meeting['id'])->update(['screen_share_user_id'=>null,'screen_share_started_at'=>null,'screen_share_event'=>(int)$meeting['screen_share_event']+1,'updated_at'=>date('Y-m-d H:i:s')]);} $fresh=Db::table('meetings')->where('id',$meeting['id'])->find(); RealtimeEventService::publishMeeting((int)$meeting['id'], 'meeting.screen_share_changed', ['active'=>!empty($fresh['screen_share_user_id']), 'user_id'=>$fresh['screen_share_user_id']?:null, 'event_id'=>(int)$fresh['screen_share_event']]); return I18nService::ok($request,['active'=>!empty($fresh['screen_share_user_id']),'user_id'=>$fresh['screen_share_user_id']?:null,'event_id'=>(int)$fresh['screen_share_event']]);}

    private function meetingDefaults(): array { $get=function($key,$default){ try { $value=Db::table('meeting_configs')->where('config_key',$key)->value('config_value'); return $value===null?$default:$value; } catch(\Throwable $e) { return $default; } }; $max=max(2,min(500,(int)$get('meeting_default_max_participants',self::DEFAULT_LIMIT))); $duration=max(5,min(1440,(int)$get('meeting_default_duration_minutes',120))); return ['max_participants'=>$max,'duration_minutes'=>$duration,'max_duration_minutes'=>max($duration,min(1440,(int)$get('meeting_max_duration_minutes',1440))),'advance_minutes'=>max(0,min(120,(int)$get('meeting_advance_minutes',15))),'allow_quick'=>(bool)(int)$get('meeting_allow_quick',1),'allow_schedule'=>(bool)(int)$get('meeting_allow_schedule',1),'allow_join'=>(bool)(int)$get('meeting_allow_join',1),'allow_early_join'=>(bool)(int)$get('meeting_allow_early_join',0)]; }
    private function meetingPermission(string $uid): array {
        $user = Db::table('users')->where('user_id', $uid)->field('id,project_id')->find();
        $row = [];
        try { if ($user) $row = Db::table('meeting_user_permissions')->where('user_id', $user['id'])->find() ?: []; } catch (\Throwable $e) {}
        $defaults = $this->meetingDefaults();
        $keys = ['can_start','can_schedule','can_join','can_invite','can_manage','can_share_screen'];
        $system = ['can_start'=>(bool)$defaults['allow_quick'],'can_schedule'=>(bool)$defaults['allow_schedule'],'can_join'=>(bool)$defaults['allow_join'],'can_invite'=>true,'can_manage'=>false,'can_share_screen'=>true];
        $modes = [];
        $permissions = [];
        foreach ($keys as $key) {
            $mode = (string)($row[$key.'_mode'] ?? '');
            if (!in_array($mode, ['disabled','system','enabled'], true)) {
                $mode = array_key_exists($key, $row) ? ($this->boolValue($row[$key]) ? 'enabled' : 'disabled') : 'system';
            }
            $modes[$key] = $mode;
            $permissions[$key] = $mode === 'enabled' || ($mode === 'system' && $system[$key]);
        }
        $projectAllowed = !empty(ProjectFeatureService::flagsForProjectId((int)($user['project_id'] ?? 0))['meeting']);
        if (!$projectAllowed) {
            foreach ($keys as $key) $permissions[$key] = false;
        }
        return $permissions + [
            'permission_modes' => $modes,
            'project_allowed' => $projectAllowed,
            'max_participants' => array_key_exists('max_participants', $row) && $row['max_participants'] !== null ? (int)$row['max_participants'] : null,
            'max_duration_minutes' => array_key_exists('max_duration_minutes', $row) && $row['max_duration_minutes'] !== null ? (int)$row['max_duration_minutes'] : null,
        ];
    }
    private function guardMeetingProject(Request $request, array $meeting)
    {
        $uid = (string)$request->userId;
        if (!ProjectFeatureService::allowsIm($uid, ProjectFeatureService::MEETING)) {
            return I18nService::fail($request, 403, 'project.meeting_forbidden');
        }
        $viewer = ProjectScope::userByIm($uid);
        $creator = ProjectScope::userByIm((string)($meeting['creator_id'] ?? ''));
        if (!$viewer || !$creator || !ProjectScope::sameProject($viewer, $creator)) {
            return I18nService::fail($request, 404, 'meeting.not_found');
        }
        return null;
    }
    private function effectiveLimit($requested,array $permission,array $defaults): int { $cap=$permission['max_participants'] ?: $defaults['max_participants']; return max(2,min(500,$requested!==null && $requested!=='' ? min((int)$requested,$cap) : $cap)); }
    private function effectiveDuration($requested,array $permission,array $defaults): int { $cap=$permission['max_duration_minutes'] ?: $defaults['max_duration_minutes']; return max(5,min(1440,$requested!==null && $requested!=='' ? min((int)$requested,$cap) : min($defaults['duration_minutes'],$cap))); }
    private function boolValue($value): bool { if (is_bool($value)) return $value; return in_array(strtolower(trim((string)$value)), ['1','true','yes','on'], true); }
    private function reconcileExpired(): void {
        $this->reconcileScheduledMeetings();
        $now = date('Y-m-d H:i:s');
        $ids = Db::table('meetings')->whereIn('status', ['created', 'scheduled', 'active'])->where('expires_at', '<=', $now)->column('id');
        foreach ($ids as $id) {
            $changed = Db::table('meetings')->where('id', $id)->whereIn('status', ['created', 'scheduled', 'active'])->update([
                'status' => 'expired',
                'updated_at' => $now,
                'screen_share_user_id' => null,
                'screen_share_started_at' => null,
                'live_status' => 'stopped',
                'live_stopped_at' => $now,
            ]);
            if (!$changed) continue;
            Db::table('meeting_participants')->where('meeting_id', $id)->whereIn('status', ['invited', 'joining', 'joined'])->update(['status' => 'left', 'left_at' => $now, 'updated_at' => $now]);
            $meeting = Db::table('meetings')->where('id', $id)->field('creator_id,expires_at')->find() ?: [];
            $payload = ['reason' => 'expired', 'meeting_id' => (string)$id, 'expires_at_ms' => strtotime((string)($meeting['expires_at'] ?? $now)) * 1000];
            RealtimeEventService::publishMeeting((int)$id, 'meeting.expired', $payload);
            if (!empty($meeting['creator_id'])) RealtimeEventService::publishUser((string)$meeting['creator_id'], 'meeting.expired', $payload);
        }
    }
    private function ownedMeeting(Request $request): ?array { $id=(int)$request->post('meeting_id',0); if($id<1)return null; $m=Db::table('meetings')->where(['id'=>$id,'creator_id'=>(string)$request->userId])->find(); return $m ?: null; }
    private function snapshot(int $id,string $uid):array{$m=Db::table('meetings')->where('id',$id)->find();$p=Db::table('meeting_participants')->where(['meeting_id'=>$id,'user_id'=>$uid])->find();return $this->publicSnapshot($m)+['meeting_id'=>(string)$m['id'],'role'=>$p['role']??'host','room_name'=>$m['room_name']]+$this->mediaCredentials($m,$uid);}
    private function acceptMeetingPassword(array $meeting, string $userId, string $password): bool
    {
        if (empty($meeting['password_hash'])) return true;
        if ($password !== '') return password_verify($password, $meeting['password_hash']);
        // Hosts may re-enter their own room without retyping the password they
        // just set. Guests must supply it before any participant row or token.
        return $userId === (string)$meeting['creator_id'];
    }
    private function publicSnapshot(array $m):array{$count=Db::table('meeting_participants')->where('meeting_id',$m['id'])->whereIn('status',['joining','joined'])->count();$expiresAtMs=!empty($m['expires_at'])?(int)strtotime((string)$m['expires_at'])*1000:null;return ['meeting_id'=>(string)$m['id'],'meeting_code'=>$m['meeting_code'],'title'=>$m['title'],'meeting_type'=>$m['meeting_type'],'created_mode'=>$m['created_mode']??'quick','status'=>$m['status'],'creator_id'=>(string)$m['creator_id'],'has_password'=>!empty($m['password_hash']),'max_participants'=>(int)($m['effective_max_participants']??$m['max_participants']),'participant_count'=>(int)$count,'expires_at'=>$m['expires_at'],'expires_at_ms'=>$expiresAtMs,'server_time_ms'=>(int)round(microtime(true)*1000),'scheduled_start_at'=>$m['scheduled_start_at']??null,'scheduled_duration_minutes'=>isset($m['scheduled_duration_minutes'])?(int)$m['scheduled_duration_minutes']:null,'started_at'=>$m['started_at'],'ended_at'=>$m['ended_at'],'cancelled_at'=>$m['cancelled_at']??null,'mute_all_event'=>(int)($m['mute_all_event']??0),'screen_share'=>['active'=>!empty($m['screen_share_user_id']),'user_id'=>$m['screen_share_user_id']?:null,'started_at'=>$m['screen_share_started_at'],'event_id'=>(int)$m['screen_share_event']],'live'=>(new TencentLiveService())->snapshot($m)];}
    private function mediaCredentials(array $m,string $uid):array{$result=['media_provider'=>'none','server_url'=>'','token'=>''];$rtc=new TencentRtcService();if($rtc->isAvailable()){$c=$rtc->credentials($m['room_name'],$uid);$screen=$rtc->credentials($m['room_name'],$rtc->screenIdentity($uid),$c['roomID']);$result=$c+['media_provider'=>'tencent','server_url'=>''];$result['tencent_credentials']=$c;$result['tencent_screen_credentials']=$screen;return $result;}$nodes=Config::get('livekit.nodes',[]);if(is_array($nodes)&&!empty($nodes[0])){$u=new LiveKitUtil($nodes[0]);$result=['media_provider'=>'livekit','server_url'=>$u->getServerURL(),'token'=>$u->getToken($m['room_name'],$uid,$uid)];}return $result;}
    private function memberMeeting(Request $request,bool $hostOnly=false):?array{$id=(int)$request->post('meeting_id',$request->get('meeting_id',0));$code=trim((string)$request->post('meeting_code',$request->get('meeting_code','')));$q=Db::table('meetings');if($id>0)$q->where('id',$id);elseif($code!=='')$q->where('meeting_code',$code);else return null;$m=$q->find();if(!$m||$this->isExpired($m)||($hostOnly&&(string)$m['creator_id']!==(string)$request->userId))return null;$p=Db::table('meeting_participants')->where(['meeting_id'=>$m['id'],'user_id'=>(string)$request->userId])->whereIn('status',['joining','joined'])->find();return $p?$m:null;}
    public function renameParticipant(Request $request) { $meeting=$this->memberMeeting($request); if(!$meeting) return I18nService::fail($request,404,'meeting.not_found'); $name=trim((string)$request->post('display_name','')); if($name==='') return I18nService::fail($request,400,'meeting.display_name_required'); if(function_exists('mb_strlen') ? mb_strlen($name,'UTF-8')>80 : strlen($name)>240) return I18nService::fail($request,400,'meeting.display_name_too_long'); Db::table('meeting_participants')->where(['meeting_id'=>$meeting['id'],'user_id'=>(string)$request->userId])->whereIn('status',['joining','joined'])->update(['display_name'=>$name,'updated_at'=>date('Y-m-d H:i:s')]); RealtimeEventService::publishMeeting((int)$meeting['id'],'meeting.participant_renamed',['user_id'=>(string)$request->userId,'display_name'=>$name]); return I18nService::ok($request,['display_name'=>$name]); }
    /** Start or close a scheduled room from the current headcount and appointment time. */
    private function reconcileScheduledMeetings(): void {
        $ids = Db::table('meetings')->where('status', 'scheduled')->where('created_mode', 'scheduled')->where('scheduled_start_at', '<=', date('Y-m-d H:i:s'))->column('id');
        foreach ($ids as $id) $this->applyScheduledLifecycle((int)$id);
    }

    private function applyScheduledLifecycle(int $id): ?array {
        $meeting = Db::table('meetings')->where('id', $id)->find();
        if (!$meeting || ($meeting['status'] ?? '') !== 'scheduled' || ($meeting['created_mode'] ?? '') !== 'scheduled') return $meeting ?: null;
        $start = strtotime((string)($meeting['scheduled_start_at'] ?? ''));
        if (!$start) return $meeting;
        $count = (int)Db::table('meeting_participants')->where('meeting_id', $id)->whereIn('status', ['joining', 'joined'])->count();
        $nowTs = time();
        $now = date('Y-m-d H:i:s', $nowTs);
        // Nobody in the room yet must not end the appointment. Opening the
        // meeting list at the start time used to do that before the host
        // could enter. The original window still expires on expires_at.
        // Do not start early when a second person arrives before the appointment.
        $shouldStart = $nowTs >= $start && $count >= 1;
        if (!$shouldStart) return $meeting;
        $duration = max(5, (int)($meeting['effective_duration_minutes'] ?? $meeting['scheduled_duration_minutes'] ?? self::DEFAULT_EXPIRY / 60));
        $changed = Db::table('meetings')->where('id', $id)->where('status', 'scheduled')->update([
            'status' => 'active',
            'started_at' => $now,
            'expires_at' => date('Y-m-d H:i:s', $nowTs + $duration * 60),
            'updated_at' => $now,
        ]);
        $fresh = Db::table('meetings')->where('id', $id)->find();
        if ($changed && $fresh) {
            $snapshot = $this->publicSnapshot($fresh);
            RealtimeEventService::publishMeeting($id, 'meeting.snapshot', ['snapshot' => $snapshot]);
            if (!empty($fresh['creator_id'])) RealtimeEventService::publishUser((string)$fresh['creator_id'], 'meeting.started', ['meeting_id' => (string)$id, 'snapshot' => $snapshot]);
        }
        return $fresh ?: $meeting;
    }

    private function isExpired(array $m): bool {
        if (in_array($m['status'], ['ended', 'expired'], true)) return $m['status'] === 'expired';
        if (empty($m['expires_at']) || strtotime($m['expires_at']) > time()) return false;
        $now = date('Y-m-d H:i:s');
        $changed = Db::table('meetings')->where('id', $m['id'])->whereIn('status', ['created', 'scheduled', 'active'])->update([
            'status' => 'expired',
            'updated_at' => $now,
            'screen_share_user_id' => null,
            'screen_share_started_at' => null,
            'live_status' => 'stopped',
            'live_stopped_at' => $now,
        ]);
        if ($changed) {
            Db::table('meeting_participants')->where('meeting_id', $m['id'])->whereIn('status', ['invited', 'joining', 'joined'])->update(['status' => 'left', 'left_at' => $now, 'updated_at' => $now]);
            $payload = ['reason' => 'expired', 'meeting_id' => (string)$m['id'], 'expires_at_ms' => strtotime((string)$m['expires_at']) * 1000];
            RealtimeEventService::publishMeeting((int)$m['id'], 'meeting.expired', $payload);
            if (!empty($m['creator_id'])) RealtimeEventService::publishUser((string)$m['creator_id'], 'meeting.expired', $payload);
        }
        return true;
    }
}
