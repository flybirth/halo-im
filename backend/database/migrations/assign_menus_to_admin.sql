-- 假设 admin 用户的 ID 是 1，如果不是请修改
-- 先查询 admin 用户的 ID: SELECT id FROM admins WHERE username = 'admin';

-- 获取或创建 admin 角色（如果不存在）
INSERT IGNORE INTO `roles` (`name`, `description`) VALUES ('admin', 'admin 用户角色');

-- 获取 admin 角色的 ID
SET @admin_role_id = (SELECT id FROM roles WHERE name = 'admin' LIMIT 1);

-- 获取 admin 用户的 ID（假设用户名是 admin）
SET @admin_user_id = (SELECT id FROM admins WHERE username = 'admin' LIMIT 1);

-- 如果 admin 用户存在，关联到 admin 角色
INSERT IGNORE INTO `admin_roles` (`admin_id`, `role_id`)
VALUES (@admin_user_id, @admin_role_id);

-- 把所有菜单授权给 admin 角色
INSERT IGNORE INTO `role_menus` (`role_id`, `menu_id`)
SELECT @admin_role_id, `id` FROM `menus`;
