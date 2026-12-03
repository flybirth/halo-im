-- ============================================
-- OpenIM Phase 2 数据库迁移
-- 管理后台相关表结构变更
-- ============================================

-- 1. 扩展 admins 表
ALTER TABLE `admins`
  ADD COLUMN `nickname` varchar(50) DEFAULT NULL COMMENT '昵称' AFTER `username`,
  ADD COLUMN `last_login_at` datetime DEFAULT NULL COMMENT '最后登录时间' AFTER `status`,
  ADD COLUMN `last_login_ip` varchar(45) DEFAULT NULL COMMENT '最后登录IP' AFTER `last_login_at`,
  ADD COLUMN `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP AFTER `created_at`;

-- 2. wallet_bills 增加审核状态字段
ALTER TABLE `wallet_bills`
  ADD COLUMN `review_status` tinyint(1) NOT NULL DEFAULT 1 COMMENT '审核状态 0:待审核 1:已通过 2:已拒绝' AFTER `remark`;

-- 3. 创建管理员操作日志表
CREATE TABLE IF NOT EXISTS `admin_logs` (
  `id` bigint(20) unsigned NOT NULL AUTO_INCREMENT,
  `admin_id` bigint(20) unsigned NOT NULL COMMENT '管理员ID',
  `module` varchar(50) NOT NULL COMMENT '模块名 user/group/red_packet/wallet/system',
  `action` varchar(50) NOT NULL COMMENT '操作名',
  `method` varchar(10) NOT NULL COMMENT 'HTTP方法',
  `url` varchar(255) NOT NULL COMMENT '请求URL',
  `params` text COMMENT '请求参数JSON',
  `ip` varchar(45) DEFAULT NULL COMMENT 'IP地址',
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  KEY `idx_admin_id` (`admin_id`),
  KEY `idx_module` (`module`),
  KEY `idx_created_at` (`created_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='管理员操作日志表';

-- 4. 创建系统配置表
CREATE TABLE IF NOT EXISTS `system_configs` (
  `id` bigint(20) unsigned NOT NULL AUTO_INCREMENT,
  `key` varchar(100) NOT NULL COMMENT '配置键',
  `value` text COMMENT '配置值',
  `remark` varchar(255) DEFAULT NULL COMMENT '备注',
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_key` (`key`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='系统配置表';

-- 5. 插入初始超级管理员 (密码: admin123)
INSERT INTO `admins` (`username`, `nickname`, `password`, `role`, `status`)
VALUES ('admin', '超级管理员', '$2y$10$Izmnttcc/81/jgSwau7EzeIXoLjIzf/7F2EvzM0LbDJA9Pq7BUE5W', 1, 1);

-- 6. 插入默认系统配置
INSERT INTO `system_configs` (`key`, `value`, `remark`) VALUES
('site_name', 'OpenIM管理后台', '站点名称'),
('red_packet_expire_hours', '24', '红包过期时间(小时)'),
('max_group_members', '500', '群最大成员数'),
('withdraw_min_amount', '10', '最低提现金额'),
('recharge_need_review', '0', '充值是否需要审核 0:不需要 1:需要'),
('withdraw_need_review', '1', '提现是否需要审核 0:不需要 1:需要');
