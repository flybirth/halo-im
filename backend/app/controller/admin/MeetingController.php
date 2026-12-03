<?php

namespace app\controller\admin;

use app\attribute\RequirePermission;
use app\config\Permission;
use app\service\RealtimeEventService;
use think\Request;
use think\facade\Db;

/** Administrative controls for the meeting center. */
class MeetingController
{
    private const CONFIG_DEFAULTS = [
        'meeting_default_max_participants' => ['20', 'int'],
        'meeting_default_duration_minutes' => ['120', 'int'],
        'meeting_max_duration_minutes' => ['1440', 'int'],
        'meeting_advance_minutes' => ['15', 'int'],
        'meeting_allow_quick' => ['1', 'bool'],
        'meeting_allow_schedule' => ['1', 'bool'],
        'meeting_allow_join' => ['1', 'bool'],
        'meeting_allow_early_join' => ['0', 'bool'],
    ];

    #[RequirePermission(Permission::MEETING_VIEW)]
    public function config(Request $request)
    {
        $rows = $this->configRows();
        return json(['code'=>0,'msg'=>'Success','data'=>['configs'=>$rows,'defaults'=>array_map(static fn($r)=>(int)$r['value'], $rows)]]);
    }

    #[RequirePermission(Permission::MEETING_CONFIG)]
    public function saveConfig(Request $request)
    {
        $values = (array)$request->post('configs', $request->post());
        $adminId = (int)($request->admin_id ?? 0);
        foreach (self::CONFIG_DEFAULTS as $key => [$fallback, $type]) {
            if (!array_key_exists($key, $values)) continue;
            $value = $values[$key];
            if ($type === 'bool') $value = $this->parseBool($value) ? '1' : '0';
            else {
                $value = (string)(int)$value;
                if ($key === 'meeting_default_max_participants') $value = (string)max(2, min(500, (int)$value));
                if (str_contains($key, 'duration')) $value = (string)max(5, min(1440, (int)$value));
                if ($key === 'meeting_advance_minutes') $value = (string)max(0, min(120, (int)$value));
            }
            $existing = Db::table('meeting_configs')->where('config_key',$key)->find();
            if ($existing) Db::table('meeting_configs')->where('config_key',$key)->update(['config_value'=>$value,'updated_by'=>$adminId,'updated_at'=>date('Y-m-d H:i:s')]);
            else Db::table('meeting_configs')->insert(['config_key'=>$key,'config_value'=>$value,'value_type'=>$type,'updated_by'=>$adminId,'created_at'=>date('Y-m-d H:i:s'),'updated_at'=>date('Y-m-d H:i:s')]);
        }
        RealtimeEventService::publish('system.config_changed', 'system', ['scope'=>'meeting']);
        return $this->config($request);
    }

    #[RequirePermission(Permission::MEETING_VIEW)]
    public function userPermissions(Request $request)
    {
        try {
            $keyword = trim((string)$request->get('keyword', ''));
            $page = max(1, (int)$request->get('page', 1));
            $size = max(1, min(100, (int)$request->get('page_size', 20)));
            $fieldsWithMode = 'u.id,u.user_id,u.username,u.nickname,u.phone,u.email,mp.can_start,mp.can_schedule,mp.can_join,mp.can_start_mode,mp.can_schedule_mode,mp.can_join_mode,mp.max_participants,mp.max_duration_minutes';
            $fieldsWithoutMode = 'u.id,u.user_id,u.username,u.nickname,u.phone,u.email,mp.can_start,mp.can_schedule,mp.can_join,mp.max_participants,mp.max_duration_minutes';
            $build = function (string $fields) use ($keyword, $page, $size) {
                $q = Db::name('users')->alias('u')
                    ->leftJoin('meeting_user_permissions mp', 'mp.user_id = u.id')
                    ->field($fields);
                if ($keyword !== '') {
                    $like = '%' . $keyword . '%';
                    $q->where(function ($w) use ($like) {
                        $w->whereLike('u.username', $like)
                            ->whereOr('u.user_id', 'like', $like)
                            ->whereOr('u.nickname', 'like', $like)
                            ->whereOr('u.phone', 'like', $like);
                    });
                }
                return $q->order('u.id', 'desc')->paginate($size, false, ['page' => $page]);
            };
            try {
                $result = $build($fieldsWithMode);
            } catch (\Throwable $columnError) {
                $result = $build($fieldsWithoutMode);
            }
            $resultArray = $result->toArray();
            $resultArray['data'] = array_map(fn($row) => $this->formatPermission((array)$row), $resultArray['data'] ?? []);
            return json(['code' => 0, 'msg' => 'Success', 'data' => $resultArray]);
        } catch (\Throwable $e) {
            \think\facade\Log::error('Admin meeting user-permissions error: ' . $e->getMessage());
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    #[RequirePermission(Permission::MEETING_USER_EDIT)]
    public function saveUserPermission(Request $request)
    {
        $userId=(int)$request->post('user_id',0);
        $userRow = $userId > 0 ? Db::table('users')->where('id',$userId)->find() : null;
        if(!$userRow) return json(['code'=>1001,'msg'=>'User not found']);
        $keys=['can_start','can_schedule','can_join']; $data=[];
        foreach($keys as $key) {
            $mode = $request->post($key . '_mode', null);
            if ($mode !== null && in_array((string)$mode, ['disabled','system','enabled'], true)) {
                $data[$key . '_mode'] = (string)$mode;
                $data[$key] = $mode === 'enabled' ? 1 : ($mode === 'disabled' ? 0 : 1);
            } elseif ($request->post($key)!==null) {
                $data[$key]=$this->parseBool($request->post($key)) ? 1 : 0;
                $data[$key . '_mode'] = $data[$key] ? 'enabled' : 'disabled';
            }
        }
        $data['max_participants']=($request->post('max_participants')!==null && $request->post('max_participants')!=='') ? max(2,min(500,(int)$request->post('max_participants'))) : null;
        $data['max_duration_minutes']=($request->post('max_duration_minutes')!==null && $request->post('max_duration_minutes')!=='') ? max(5,min(1440,(int)$request->post('max_duration_minutes'))) : null;
        $data['updated_by']=(int)($request->admin_id??0); $data['updated_at']=date('Y-m-d H:i:s');
        $exists=Db::table('meeting_user_permissions')->where('user_id',$userId)->find();
        if($exists) Db::table('meeting_user_permissions')->where('user_id',$userId)->update($data);
        else Db::table('meeting_user_permissions')->insert($data+['user_id'=>$userId,'created_at'=>date('Y-m-d H:i:s')]);
        $saved = Db::table('meeting_user_permissions')->where('user_id',$userId)->find();
        RealtimeEventService::publishUser((string)$userRow['user_id'], 'meeting.permission_changed', ['permission_modes'=>$this->formatPermission($saved ?: [])]);
        return json(['code'=>0,'msg'=>'Meeting permissions saved','data'=>$this->formatPermission($saved ?: [])]);
    }

    #[RequirePermission(Permission::MEETING_VIEW)]
    public function applications(Request $request)
    {
        $page = max(1, (int)$request->get('page', 1));
        $size = max(1, min(100, (int)$request->get('page_size', 20)));
        $data = \app\service\MeetingPermissionApplyService::adminList([
            'status' => $request->get('status', ''),
            'keyword' => $request->get('keyword', ''),
        ], $page, $size);
        return json(['code' => 0, 'msg' => 'Success', 'data' => $data]);
    }

    #[RequirePermission(Permission::MEETING_USER_EDIT)]
    public function reviewApplication(Request $request)
    {
        try {
            $row = \app\service\MeetingPermissionApplyService::review(
                (int)$request->post('id', 0),
                (string)$request->post('status', ''),
                (int)($request->admin_id ?? 0),
                (string)$request->post('admin_remark', '')
            );
            return json(['code' => 0, 'msg' => $row['status'] === 'approved' ? '已通过并授权' : '已拒绝', 'data' => $row]);
        } catch (\Throwable $e) {
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    #[RequirePermission(Permission::MEETING_VIEW)]
    public function list(Request $request)
    {
        $page=max(1,(int)$request->get('page',1)); $size=max(1,min(100,(int)$request->get('page_size',20)));
        $q=Db::table('meetings m')->leftJoin('users u','u.user_id = m.creator_id')->field('m.*,u.nickname as creator_nickname,u.username as creator_username');
        $status=trim((string)$request->get('status','')); if($status!=='')$q->where('m.status',$status);
        $keyword=trim((string)$request->get('keyword','')); if($keyword!=='')$q->where(function($w)use($keyword){$w->whereLike('m.meeting_code',"%$keyword%")->whereOrLike('m.title',"%$keyword%")->whereOrLike('m.creator_id',"%$keyword%");});
        return json(['code'=>0,'msg'=>'Success','data'=>$q->order('m.id','desc')->paginate($size,false,['page'=>$page])]);
    }

    #[RequirePermission(Permission::MEETING_VIEW)]
    public function detail(Request $request)
    {
        $id=(int)$request->get('id',0); $m=Db::table('meetings')->where('id',$id)->find(); if(!$m)return json(['code'=>404,'msg'=>'Meeting not found']);
        $members=Db::table('meeting_participants')->where('meeting_id',$id)->order('joined_at','asc')->select()->toArray();
        return json(['code'=>0,'msg'=>'Success','data'=>['meeting'=>$m,'participants'=>$members]]);
    }

    #[RequirePermission(Permission::MEETING_CONFIG)]
    public function end(Request $request)
    {
        $id=(int)$request->post('id',$request->post('meeting_id',0)); $m=$id>0?Db::table('meetings')->where('id',$id)->find():null;
        if(!$m || in_array($m['status'],['ended','expired','cancelled'],true)) return json(['code'=>404,'msg'=>'Meeting not found']);
        $now=date('Y-m-d H:i:s');
        Db::table('meetings')->where('id',$id)->update(['status'=>'ended','ended_at'=>$now,'updated_at'=>$now,'screen_share_user_id'=>null,'screen_share_started_at'=>null]);
        Db::table('meeting_participants')->where('meeting_id',$id)->whereIn('status',['invited','joining','joined'])->update(['status'=>'left','left_at'=>$now,'updated_at'=>$now]);
        RealtimeEventService::publishMeeting($id,'meeting.ended',['reason'=>'admin_ended','ended_by'=>(string)($request->admin_id??0)]);
        return json(['code'=>0,'msg'=>'Meeting ended']);
    }

    private function configRows(): array
    {
        $rows=[]; foreach(self::CONFIG_DEFAULTS as $key=>[$fallback,$type]) { $row=Db::table('meeting_configs')->where('config_key',$key)->find(); $rows[$key]=['key'=>$key,'value'=>(string)($row['config_value']??$fallback),'value_type'=>$type]; } return $rows;
    }

    private function parseBool($value): bool
    {
        if (is_bool($value)) return $value;
        if (is_int($value) || is_float($value)) return (int)$value === 1;
        return in_array(strtolower(trim((string)$value)), ['1', 'true', 'yes', 'on'], true);
    }

    private function formatPermission(array $row): array
    {
        $keys = ['can_start','can_schedule','can_join'];
        $result = $row;
        // Retain legacy database columns, but no longer expose them as admin permissions.
        foreach (['can_invite', 'can_manage', 'can_share_screen'] as $removedKey) {
            unset($result[$removedKey], $result[$removedKey . '_mode']);
        }
        foreach ($keys as $key) {
            $mode = (string)($row[$key . '_mode'] ?? '');
            if (!in_array($mode, ['disabled','system','enabled'], true)) {
                $mode = array_key_exists($key, $row) && $row[$key] !== null ? ((int)$row[$key] ? 'enabled' : 'disabled') : 'system';
            }
            $result[$key . '_mode'] = $mode;
            $result[$key] = $mode === 'enabled' ? 1 : ($mode === 'disabled' ? 0 : null);
        }
        return $result;
    }
}
