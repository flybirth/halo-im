<?php

$root = dirname(__DIR__);
$read = static function (string $path) use ($root): string {
    $content = file_get_contents($root . DIRECTORY_SEPARATOR . $path);
    if ($content === false) throw new RuntimeException('Cannot read ' . $path);
    return $content;
};
$assertContains = static function (string $needle, string $content, string $message): void {
    if (strpos($content, $needle) === false) throw new RuntimeException($message);
};

$routes = $read('route/app.php');
foreach ([
    'admin/api/user/ban', 'admin/api/user/unban', 'admin/api/user/force_logout',
    'admin/api/group/mute_member', 'admin/api/group/dissolve',
    'admin/api/invite/list', 'admin/api/client/releases',
    'admin/api/discover/news_sources', 'admin/api/system/login_logs',
    'admin/api/operations/health', 'admin/api/permission/save-role-permissions',
    'admin/api/role/create', 'admin/api/role/update', 'admin/api/role/delete',
] as $route) $assertContains($route, $routes, 'Missing admin route: ' . $route);

if (strpos($routes, "admin/api/user/delete") !== false || strpos($routes, "admin/api/user/set_status") !== false) {
    throw new RuntimeException('Legacy user deletion/status bypass route is still exposed');
}
if (strpos($routes, 'middleware(\\app\\middleware\\SuperAdminOnly::class)') !== false) {
    throw new RuntimeException('Legacy super-admin route gate bypasses action-level role permissions');
}

$migration = $read('database/migrations/20260823_admin_console.sql');
foreach (['admin_sessions', 'admin_login_logs', 'role_permissions', 'invite_codes', 'client_releases', 'discover_news_sources'] as $table) {
    $assertContains('`' . $table . '`', $migration, 'Missing migration table: ' . $table);
}

$wgtMigration = $read('database/migrations/20260825_android_wgt_update.sql');
foreach (['wgt_download_url', 'wgt_file_size', 'wgt_sha256', 'uk_client_release_platform_build_version'] as $field) {
    $assertContains($field, $wgtMigration, 'Missing Android WGT release field: ' . $field);
}

$audit = $read('app/middleware/AdminOperationLog.php');
foreach (['target_type', 'result_code', 'duration_ms', 'user_agent', '[REDACTED]'] as $field) {
    $assertContains($field, $audit, 'Missing audit field: ' . $field);
}

$permission = $read('app/config/Permission.php');
foreach (['USER_BAN', 'GROUP_DISSOLVE', 'CLIENT_PUBLISH', 'DISCOVER_SYNC', 'OPERATIONS_VIEW'] as $constant) {
    $assertContains($constant, $permission, 'Missing permission: ' . $constant);
}

$adminAuth = $read('app/service/AdminAuthService.php');
foreach (['validateRoleIds', '必须选择一个管理员角色', '不能停用当前登录账号'] as $guard) {
    $assertContains($guard, $adminAuth, 'Missing admin role guard: ' . $guard);
}

$authController = $read('app/controller/admin/AuthController.php');
foreach (['只有超级管理员可以授予超级管理员角色', '只有超级管理员可以修改超级管理员账号', '只有超级管理员可以删除超级管理员账号'] as $guard) {
    $assertContains($guard, $authController, 'Missing super-admin boundary: ' . $guard);
}

$roleController = $read('app/controller/admin/RoleController.php');
foreach (['超级管理员是系统保护角色', '该角色仍绑定管理员，不能删除', '角色名称已存在'] as $guard) {
    $assertContains($guard, $roleController, 'Missing role management guard: ' . $guard);
}

$permissionController = $read('app/controller/admin/PermissionController.php');
foreach (['超级管理员固定拥有全部菜单', '超级管理员固定拥有全部权限', "whereNull('revoked_at')"] as $guard) {
    $assertContains($guard, $permissionController, 'Missing role permission guard: ' . $guard);
}

echo "Admin console backend contract: PASS\n";
