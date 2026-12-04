<?php

namespace app\service;

use app\model\Admin;
use app\config\Permission;
use think\facade\Db;

class AdminAuthService
{
    public static function assertLoginRate(string $ip): void
    {
        if ($ip === '') return;
        $failed = Db::table('admin_login_logs')->where('ip', $ip)->where('success', 0)
            ->where('created_at', '>=', date('Y-m-d H:i:s', time() - 900))->count();
        if ($failed >= 30) throw new \Exception('登录尝试过于频繁，请稍后再试');
    }

    public static function validatePassword(string $password): void
    {
        if (strlen($password) < 10 || !preg_match('/[A-Za-z]/', $password) || !preg_match('/\d/', $password)) {
            throw new \InvalidArgumentException('密码至少10位，且必须同时包含字母和数字');
        }
    }

    public static function login($username, $password, $ip = '', $userAgent = '')
    {
        $username = trim((string)$username);
        $admin = Db::table('admins')->where('username', $username)->find();
        if (!$admin) {
            self::recordLogin(null, $username, false, 'invalid_credentials', $ip, $userAgent);
            throw new \Exception('用户名或密码错误');
        }

        if (!empty($admin['locked_until']) && strtotime((string)$admin['locked_until']) > time()) {
            self::recordLogin((int)$admin['id'], $username, false, 'locked', $ip, $userAgent);
            throw new \Exception('登录失败次数过多，请稍后再试');
        }
        if (!password_verify($password, $admin['password'])) {
            $failures = (int)($admin['failed_login_count'] ?? 0) + 1;
            Db::table('admins')->where('id', $admin['id'])->update([
                'failed_login_count' => $failures,
                'locked_until' => $failures >= 5 ? date('Y-m-d H:i:s', time() + 900) : null,
            ]);
            self::recordLogin((int)$admin['id'], $username, false, 'invalid_credentials', $ip, $userAgent);
            throw new \Exception('用户名或密码错误');
        }

        if ($admin['status'] != 1) {
            self::recordLogin((int)$admin['id'], $username, false, 'disabled', $ip, $userAgent);
            throw new \Exception('管理员账号已停用');
        }

        // 更新登录信息
        Db::table('admins')->where('id', $admin['id'])->update([
            'last_login_at' => date('Y-m-d H:i:s'),
            'last_login_ip' => $ip,
            'failed_login_count' => 0,
            'locked_until' => null,
        ]);

        // 获取管理员的角色
        $roles = Db::table('admin_roles')
            ->join('roles', 'roles.id = admin_roles.role_id')
            ->where('admin_roles.admin_id', $admin['id'])
            ->field('roles.id, roles.name')
            ->select();

        $sessionId = self::uuid();
        $token = JwtService::adminEncode([
            'admin_id' => $admin['id'],
            'username' => $admin['username'],
            'role' => $admin['role'],
            'token_version' => (int)($admin['token_version'] ?? 0),
            'session_id' => $sessionId,
        ]);
        $ttl = (int)env('admin_jwt.expire', 28800);
        Db::table('admin_sessions')->insert([
            'id' => $sessionId,
            'admin_id' => $admin['id'],
            'token_hash' => hash('sha256', $token),
            'ip' => $ip,
            'user_agent' => mb_substr((string)$userAgent, 0, 500),
            'expires_at' => date('Y-m-d H:i:s', time() + max(60, $ttl)),
            'created_at' => date('Y-m-d H:i:s'),
        ]);
        self::recordLogin((int)$admin['id'], $username, true, null, $ip, $userAgent);

        // 获取权限列表
        $permissions = [];
        if ($admin['role'] == 1) {
            // 超级管理员拥有所有权限
            $permissions = Permission::all();
        } else {
            $permissions = PermissionService::getAdminPermissions($admin['id']);
        }

        $projectId = isset($admin['project_id']) && $admin['project_id'] !== null ? (int)$admin['project_id'] : null;
        return [
            'token' => $token,
            'admin_id' => $admin['id'],
            'username' => $admin['username'],
            'nickname' => $admin['nickname'],
            'role' => $admin['role'],
            'roles' => $roles,
            'permissions' => $permissions,
            'project_id' => (int)$admin['role'] === 1 ? null : $projectId,
            'project' => ProjectService::summary($projectId),
        ];
    }

    public static function logout(int $adminId, string $sessionId): void
    {
        if ($sessionId === '') return;
        Db::table('admin_sessions')->where('id', $sessionId)->where('admin_id', $adminId)
            ->update(['revoked_at' => date('Y-m-d H:i:s')]);
    }

    public static function getProfile($adminId)
    {
        $admin = Admin::find($adminId);
        if (!$admin) {
            throw new \Exception('管理员不存在');
        }
        $adminData = $admin->toArray();

        // 获取权限列表
        if ($admin->role == 1) {
            $adminData['permissions'] = Permission::all();
        } else {
            $adminData['permissions'] = PermissionService::getAdminPermissions($adminId);
        }

        $projectId = isset($adminData['project_id']) && $adminData['project_id'] !== null ? (int)$adminData['project_id'] : null;
        $adminData['project'] = ProjectService::summary($projectId);
        return $adminData;
    }

    public static function changePassword($adminId, $oldPassword, $newPassword)
    {
        self::validatePassword((string)$newPassword);
        $admin = Db::table('admins')->where('id', $adminId)->find();
        if (!$admin) {
            throw new \Exception('管理员不存在');
        }

        if (!password_verify($oldPassword, $admin['password'])) {
            throw new \Exception('旧密码错误');
        }

        Db::table('admins')->where('id', $adminId)->update([
            'password' => password_hash($newPassword, PASSWORD_DEFAULT),
            'token_version' => Db::raw('token_version + 1'),
        ]);
        self::revokeSessions((int)$adminId);
    }

    public static function getAdminList($page = 1, $pageSize = 20)
    {
        $paginator = Admin::order('id', 'asc')
            ->paginate($pageSize, false, ['page' => $page]);

        // 附加每个管理员的角色信息
        $items = $paginator->items();
        foreach ($items as &$admin) {
            $roles = Db::table('admin_roles')
                ->join('roles', 'roles.id = admin_roles.role_id')
                ->where('admin_roles.admin_id', $admin['id'])
                ->field('roles.id, roles.name')
                ->select()
                ->toArray();
            $admin['roles'] = $roles;
            $projectId = isset($admin['project_id']) && $admin['project_id'] !== null ? (int)$admin['project_id'] : null;
            $project = ProjectService::summary($projectId);
            $admin['project_name'] = $project['name'] ?? null;
            $admin['project_invite_code'] = $project['invite_code'] ?? null;
        }

        return $paginator;
    }

    public static function createAdmin($data)
    {
        self::validatePassword((string)($data['password'] ?? ''));
        $username = trim((string)($data['username'] ?? ''));
        if ($username === '' || mb_strlen($username) > 50) throw new \InvalidArgumentException('管理员账号格式不正确');
        $roleIds = self::validateRoleIds($data['role_ids'] ?? [$data['role'] ?? 2]);
        $exists = Db::table('admins')->where('username', $username)->find();
        if ($exists) {
            throw new \Exception('用户名已存在');
        }
        $role = in_array(1, $roleIds, true) ? 1 : 2;
        $projectId = self::resolveProjectId($data, $role);

        Db::startTrans();
        try {
            $admin = Admin::create([
                'username' => $username,
                'nickname' => trim((string)($data['nickname'] ?? '')) ?: $username,
                'password' => password_hash($data['password'], PASSWORD_DEFAULT),
                'role' => $role,
                'project_id' => $projectId,
                'status' => isset($data['status']) ? ((int)$data['status'] === 1 ? 1 : 0) : 1,
            ]);

            // 创建 admin_roles 关联
            foreach ($roleIds as $roleId) {
                Db::table('admin_roles')->insert([
                    'admin_id' => $admin->id,
                    'role_id' => $roleId,
                ]);
            }

            Db::commit();
            return $admin;
        } catch (\Exception $e) {
            Db::rollback();
            throw $e;
        }
    }

    public static function updateAdmin($id, $data, $currentAdminId = null)
    {
        $admin = Admin::find($id);
        if (!$admin) {
            throw new \Exception('管理员不存在');
        }

        Db::startTrans();
        try {
            $invalidateSessions = false;
            if ((int)$id === (int)$currentAdminId && isset($data['status']) && (int)$data['status'] !== 1) {
                throw new \Exception('不能停用当前登录账号');
            }
            if (isset($data['role_ids'])) {
                $data['role_ids'] = self::validateRoleIds($data['role_ids']);
                $data['role'] = in_array(1, $data['role_ids'], true) ? 1 : 2;
            }
            if (isset($data['nickname'])) {
                $admin->nickname = trim((string)$data['nickname']);
            }
            if (isset($data['role'])) {
                if ($admin->role == 1 && $data['role'] != 1) {
                    throw new \Exception('不能修改超级管理员角色');
                }
                $admin->role = $data['role'];
                $invalidateSessions = true;
                if (!isset($data['role_ids'])) {
                    $data['role_ids'] = [(int)$data['role'] === 1 ? 1 : 2];
                }
            }
            if (array_key_exists('project_id', $data) || isset($data['role']) || isset($data['role_ids'])) {
                $role = (int)$admin->role;
                $admin->project_id = self::resolveProjectId(array_merge($admin->toArray(), $data), $role);
                $invalidateSessions = true;
            }
            if (isset($data['status'])) {
                $admin->status = $data['status'];
                $invalidateSessions = true;
            }
            if (isset($data['password']) && $data['password']) {
                self::validatePassword((string)$data['password']);
                $admin->password = password_hash($data['password'], PASSWORD_DEFAULT);
                $invalidateSessions = true;
            }
            if ($invalidateSessions) $admin->token_version = (int)($admin->token_version ?? 0) + 1;
            $admin->save();

            // 同步 admin_roles
            if (isset($data['role_ids'])) {
                $invalidateSessions = true;
                Db::table('admin_roles')->where('admin_id', $id)->delete();
                foreach ($data['role_ids'] as $roleId) {
                    Db::table('admin_roles')->insert([
                        'admin_id' => $id,
                        'role_id' => $roleId,
                    ]);
                }
            }

            if ($invalidateSessions) self::revokeSessions((int)$id);

            Db::commit();
            return $admin;
        } catch (\Exception $e) {
            Db::rollback();
            throw $e;
        }
    }

    private static function resolveProjectId(array $data, int $role): ?int
    {
        if ($role === 1) {
            return null;
        }
        $projectId = isset($data['project_id']) && $data['project_id'] !== '' ? (int)$data['project_id'] : 0;
        if ($projectId < 1 || !Db::table('projects')->where('id', $projectId)->find()) {
            throw new \InvalidArgumentException('请选择所属项目');
        }
        return $projectId;
    }

    private static function validateRoleIds($roleIds): array
    {
        $roleIds = array_values(array_unique(array_filter(array_map('intval', (array)$roleIds), fn($id) => $id > 0)));
        if (!$roleIds) throw new \InvalidArgumentException('必须选择一个管理员角色');
        $existing = array_map('intval', Db::table('roles')->whereIn('id', $roleIds)->column('id'));
        sort($roleIds);
        sort($existing);
        if ($roleIds !== $existing) throw new \InvalidArgumentException('选择的管理员角色不存在');
        return $roleIds;
    }

    public static function deleteAdmin($id, $currentAdminId)
    {
        if ($id == $currentAdminId) {
            throw new \Exception('不能删除自己');
        }

        $admin = Admin::find($id);
        if (!$admin) {
            throw new \Exception('管理员不存在');
        }

        if ($admin->role == 1) {
            // 检查是否是最后一个超级管理员
            $superCount = Admin::where('role', 1)->count();
            if ($superCount <= 1) {
                throw new \Exception('不能删除最后一个超级管理员');
            }
        }

        $admin->delete();
    }

    private static function revokeSessions(int $adminId): void
    {
        Db::table('admin_sessions')->where('admin_id', $adminId)->whereNull('revoked_at')
            ->update(['revoked_at' => date('Y-m-d H:i:s')]);
    }

    private static function recordLogin(?int $adminId, string $username, bool $success, ?string $reason, string $ip, string $userAgent): void
    {
        try {
            Db::table('admin_login_logs')->insert([
                'admin_id' => $adminId,
                'username' => mb_substr($username, 0, 50),
                'success' => $success ? 1 : 0,
                'reason' => $reason,
                'ip' => $ip,
                'user_agent' => mb_substr($userAgent, 0, 500),
                'created_at' => date('Y-m-d H:i:s'),
            ]);
        } catch (\Throwable $ignored) {}
    }

    private static function uuid(): string
    {
        $data = random_bytes(16);
        $data[6] = chr((ord($data[6]) & 0x0f) | 0x40);
        $data[8] = chr((ord($data[8]) & 0x3f) | 0x80);
        return vsprintf('%s%s-%s-%s-%s-%s%s%s', str_split(bin2hex($data), 4));
    }
}
