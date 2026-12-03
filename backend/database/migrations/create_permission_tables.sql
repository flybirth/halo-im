-- 菜单表
CREATE TABLE IF NOT EXISTS `menus` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `name` varchar(100) NOT NULL COMMENT '菜单名称',
  `path` varchar(255) NOT NULL COMMENT '路由路径',
  `icon` varchar(100) COMMENT '图标',
  `parent_id` bigint UNSIGNED DEFAULT 0 COMMENT '父菜单ID',
  `is_dir` tinyint DEFAULT 0 COMMENT '是否为目录（0=菜单，1=目录）',
  `sort` int DEFAULT 0 COMMENT '排序',
  `created_at` timestamp NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` timestamp NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `path` (`path`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 权限表
CREATE TABLE IF NOT EXISTS `permissions` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `name` varchar(100) NOT NULL COMMENT '权限名称',
  `code` varchar(100) NOT NULL COMMENT '权限代码',
  `menu_id` bigint UNSIGNED NOT NULL COMMENT '菜单ID',
  `created_at` timestamp NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `code` (`code`),
  FOREIGN KEY (`menu_id`) REFERENCES `menus`(`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 角色表
CREATE TABLE IF NOT EXISTS `roles` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `name` varchar(100) NOT NULL COMMENT '角色名称',
  `description` varchar(255) COMMENT '角色描述',
  `created_at` timestamp NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` timestamp NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `name` (`name`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 角色菜单关联表
CREATE TABLE IF NOT EXISTS `role_menus` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `role_id` bigint UNSIGNED NOT NULL,
  `menu_id` bigint UNSIGNED NOT NULL,
  `created_at` timestamp NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `role_menu` (`role_id`, `menu_id`),
  FOREIGN KEY (`role_id`) REFERENCES `roles`(`id`) ON DELETE CASCADE,
  FOREIGN KEY (`menu_id`) REFERENCES `menus`(`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;


CREATE TABLE IF NOT EXISTS `admin_roles` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `admin_id` bigint UNSIGNED NOT NULL,
  `role_id` bigint UNSIGNED NOT NULL,
  `created_at` timestamp NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  -- 唯一索引，确保一个管理员不会重复关联同一个角色
  UNIQUE KEY `idx_admin_role` (`admin_id`, `role_id`),
  -- 显式指定外键约束名，避免冲突
  CONSTRAINT `fk_admin_roles_admin` FOREIGN KEY (`admin_id`) REFERENCES `admins`(`id`) ON DELETE CASCADE,
  CONSTRAINT `fk_admin_roles_role` FOREIGN KEY (`role_id`) REFERENCES `roles`(`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 初始化菜单数据
INSERT INTO `menus` (`name`, `path`, `icon`, `sort`, `parent_id`, `is_dir`) VALUES
('仪表盘', '/dashboard', 'DataBoard', 1, 0, 0),
('用户管理', '/user', 'User', 2, 0, 1),
('用户列表', '/user/list', 'User', 2, 2, 0),
('群组管理', '/group', 'ChatLineSquare', 3, 0, 1),
('群组列表', '/group/list', 'ChatLineSquare', 3, 4, 0),
('红包管理', '/red-packet', 'Present', 4, 0, 1),
('红包记录', '/red-packet/list', 'Present', 4, 6, 0),
('红包统计', '/red-packet/stats', 'Present', 5, 6, 0),
('钱包管理', '/wallet', 'Wallet', 6, 0, 1),
('钱包列表', '/wallet/list', 'Wallet', 6, 9, 0),
('充值审核', '/wallet/recharge', 'Wallet', 7, 9, 0),
('提现审核', '/wallet/withdraw', 'Wallet', 8, 9, 0),
('资金统计', '/wallet/stats', 'Wallet', 9, 9, 0),
('系统管理', '/system', 'Setting', 10, 0, 1),
('系统配置', '/system/config', 'Setting', 10, 14, 0),
('操作日志', '/system/logs', 'Setting', 11, 14, 0),
('管理员管理', '/system/admins', 'Setting', 12, 14, 0),
('菜单权限', '/system/permissions', 'Setting', 13, 14, 0);

-- 初始化权限数据（只关联到实际菜单，不关联目录）
INSERT INTO `permissions` (`name`, `code`, `menu_id`) VALUES
('查看', 'dashboard:view', 1),
('查看', 'user:view', 3),
('编辑', 'user:edit', 3),
('删除', 'user:delete', 3),
('查看', 'group:view', 5),
('编辑', 'group:edit', 5),
('查看', 'redpacket:view', 7),
('查看', 'redpacket:stats', 8),
('查看', 'wallet:view', 10),
('查看', 'wallet:recharge', 11),
('审核', 'wallet:recharge_review', 11),
('查看', 'wallet:withdraw', 12),
('审核', 'wallet:withdraw_review', 12),
('查看', 'wallet:stats', 13),
('查看', 'system:config', 15),
('编辑', 'system:config_edit', 15),
('查看', 'system:logs', 16),
('查看', 'system:admins', 17),
('编辑', 'system:admins_edit', 17);

-- 初始化角色数据
INSERT INTO `roles` (`name`, `description`) VALUES
('超级管理员', '拥有所有权限'),
('普通管理员', '拥有基础管理权限');

-- 超级管理员拥有所有菜单
INSERT INTO `role_menus` (`role_id`, `menu_id`)
SELECT 1, `id` FROM `menus`;

-- 普通管理员拥有基础菜单
INSERT INTO `role_menus` (`role_id`, `menu_id`)
SELECT 2, `id` FROM `menus` WHERE `path` NOT IN ('/system/config', '/system/logs', '/system/admins');
