<?php

namespace app\controller\admin;

use app\attribute\RequirePermission;
use app\config\Permission;
use app\service\LiveAudience;
use app\service\LivePermissionService;
use app\service\LiveViewerStats;
use think\facade\Db;
use think\Request;

class LiveController
{
    /** Rooms that have not ended. Includes a host who is still preparing. */
    #[RequirePermission(Permission::MEETING_VIEW)]
    public function active()
    {
        $rows = Db::table('live_streams')->alias('s')
            ->leftJoin('users u', 'u.user_id = s.creator_id')
            ->whereIn('s.status', ['starting', 'live'])
            ->field('s.id,s.stream_id,s.title,s.status,s.creator_id,s.push_farm,s.started_at,s.stopped_at,s.created_at,s.host_last_seen_at,u.username,u.nickname')
            ->order('s.id', 'desc')
            ->limit(50)
            ->select()
            ->toArray();
        return json(['code' => 0, 'msg' => 'Success', 'data' => ['list' => $this->presentRooms($rows)]]);
    }

    /** Recent rooms, including ones that already ended, with audience totals. */
    #[RequirePermission(Permission::MEETING_VIEW)]
    public function sessions()
    {
        $rows = Db::table('live_streams')->alias('s')
            ->leftJoin('users u', 'u.user_id = s.creator_id')
            ->field('s.id,s.stream_id,s.title,s.status,s.creator_id,s.push_farm,s.started_at,s.stopped_at,s.created_at,s.host_last_seen_at,u.username,u.nickname')
            ->order('s.id', 'desc')
            ->limit(30)
            ->select()
            ->toArray();
        return json(['code' => 0, 'msg' => 'Success', 'data' => ['list' => $this->presentRooms($rows)]]);
    }

    private function presentRooms(array $rows): array
    {
        $stats = LiveViewerStats::summarize(array_map(static fn (array $row) => (string)($row['stream_id'] ?? ''), $rows));
        $virtual = LiveAudience::virtual();
        $list = [];
        foreach ($rows as $row) {
            $streamId = (string)$row['stream_id'];
            $audience = $stats[$streamId] ?? ['online' => 0, 'uv' => 0, 'pv' => 0];
            $list[] = [
                'id' => (int)$row['id'],
                'stream_id' => $streamId,
                'title' => (string)$row['title'],
                'status' => (string)$row['status'],
                'creator_id' => (string)$row['creator_id'],
                'username' => (string)($row['username'] ?? ''),
                'nickname' => (string)($row['nickname'] ?? ''),
                'push_farm' => (int)($row['push_farm'] ?? 0) === 1 ? 1 : 0,
                'started_at' => $row['started_at'] ?? null,
                'stopped_at' => $row['stopped_at'] ?? null,
                'created_at' => $row['created_at'] ?? null,
                'host_last_seen_at' => $row['host_last_seen_at'] ?? null,
                'online' => $audience['online'],
                'uv' => $audience['uv'],
                'pv' => $audience['pv'],
                'viewer_count' => LiveAudience::shown($audience['online'], $virtual),
            ];
        }
        return $list;
    }

    #[RequirePermission(Permission::MEETING_VIEW)]
    public function applications(Request $request)
    {
        return json(['code'=>0,'msg'=>'Success','data'=>LivePermissionService::adminList(['status'=>$request->get('status',''),'keyword'=>$request->get('keyword','')], max(1,(int)$request->get('page',1)), max(1,min(100,(int)$request->get('page_size',20))))]);
    }

    #[RequirePermission(Permission::MEETING_USER_EDIT)]
    public function review(Request $request)
    {
        try {
            $row=LivePermissionService::review((int)$request->post('id',0),(string)$request->post('status',''),(int)($request->admin_id??0),(string)$request->post('admin_remark',''));
            $msg = $row['status']==='approved' ? '已通过并授权' : ($row['status']==='revoked' ? '已收回直播权限' : '已拒绝');
            return json(['code'=>0,'msg'=>$msg,'data'=>$row]);
        }
        catch (\Throwable $e) { return json(['code'=>400,'msg'=>$e->getMessage()]); }
    }

    #[RequirePermission(Permission::MEETING_VIEW)]
    public function virtualViewers()
    {
        return json(['code' => 0, 'msg' => 'Success', 'data' => ['virtual_viewers' => LiveAudience::virtual()]]);
    }

    #[RequirePermission(Permission::MEETING_USER_EDIT)]
    public function saveVirtualViewers(Request $request)
    {
        try {
            $n = LiveAudience::save($request->post('virtual_viewers', ''));
            return json(['code' => 0, 'msg' => '已保存', 'data' => ['virtual_viewers' => $n]]);
        } catch (\InvalidArgumentException $e) {
            return json(['code' => 400, 'msg' => $e->getMessage()]);
        }
    }
}
