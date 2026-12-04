SET @db := DATABASE();

SET @sql := (
  SELECT IF(
    COUNT(*) = 0,
    'ALTER TABLE `system_notices` ADD COLUMN `project_id` bigint UNSIGNED NULL AFTER `reservation_id`',
    'SELECT 1'
  )
  FROM information_schema.COLUMNS
  WHERE TABLE_SCHEMA = @db AND TABLE_NAME = 'system_notices' AND COLUMN_NAME = 'project_id'
);
PREPARE stmt FROM @sql; EXECUTE stmt; DEALLOCATE PREPARE stmt;

SET @sql := (
  SELECT IF(
    COUNT(*) = 0,
    'ALTER TABLE `system_notices` ADD COLUMN `audience` varchar(16) NOT NULL DEFAULT '''' AFTER `kind`',
    'SELECT 1'
  )
  FROM information_schema.COLUMNS
  WHERE TABLE_SCHEMA = @db AND TABLE_NAME = 'system_notices' AND COLUMN_NAME = 'audience'
);
PREPARE stmt FROM @sql; EXECUTE stmt; DEALLOCATE PREPARE stmt;

SET @sql := (
  SELECT IF(
    COUNT(*) = 0,
    'ALTER TABLE `system_notices` ADD COLUMN `sender_admin_id` bigint UNSIGNED NULL AFTER `project_id`',
    'SELECT 1'
  )
  FROM information_schema.COLUMNS
  WHERE TABLE_SCHEMA = @db AND TABLE_NAME = 'system_notices' AND COLUMN_NAME = 'sender_admin_id'
);
PREPARE stmt FROM @sql; EXECUTE stmt; DEALLOCATE PREPARE stmt;

ALTER TABLE `system_notices` MODIFY COLUMN `body` varchar(2000) NOT NULL DEFAULT '';

SET @sql := (
  SELECT IF(
    COUNT(*) = 0,
    'ALTER TABLE `system_notices` ADD INDEX `idx_system_notice_kind` (`kind`,`status`,`id`)',
    'SELECT 1'
  )
  FROM information_schema.STATISTICS
  WHERE TABLE_SCHEMA = @db AND TABLE_NAME = 'system_notices' AND INDEX_NAME = 'idx_system_notice_kind'
);
PREPARE stmt FROM @sql; EXECUTE stmt; DEALLOCATE PREPARE stmt;

SET @sql := (
  SELECT IF(
    COUNT(*) = 0,
    'ALTER TABLE `system_notices` ADD INDEX `idx_system_notice_project` (`project_id`,`status`,`id`)',
    'SELECT 1'
  )
  FROM information_schema.STATISTICS
  WHERE TABLE_SCHEMA = @db AND TABLE_NAME = 'system_notices' AND INDEX_NAME = 'idx_system_notice_project'
);
PREPARE stmt FROM @sql; EXECUTE stmt; DEALLOCATE PREPARE stmt;

CREATE TABLE IF NOT EXISTS `system_notice_reads` (
  `notice_id` bigint UNSIGNED NOT NULL,
  `user_id` varchar(64) NOT NULL,
  `read_at` datetime NOT NULL,
  PRIMARY KEY (`notice_id`, `user_id`),
  KEY `idx_system_notice_reads_user` (`user_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

INSERT INTO `menus` (`name`, `path`, `icon`, `parent_id`, `is_dir`, `sort`)
SELECT '系统通知', '/notices', 'Bell', 0, 0, 46
WHERE NOT EXISTS (SELECT 1 FROM `menus` WHERE `path` = '/notices');

SET @notice_menu := (SELECT `id` FROM `menus` WHERE `path` = '/notices' LIMIT 1);
INSERT IGNORE INTO `permissions` (`name`, `code`, `menu_id`)
VALUES ('查看系统通知', 'system:notices', @notice_menu),
       ('发送系统通知', 'system:notices_send', @notice_menu);

INSERT IGNORE INTO `role_permissions` (`role_id`, `permission_id`)
SELECT 1, `id` FROM `permissions` WHERE `code` IN ('system:notices', 'system:notices_send');

INSERT IGNORE INTO `role_permissions` (`role_id`, `permission_id`)
SELECT `rp`.`role_id`, `p`.`id`
FROM `role_permissions` `rp`
JOIN `permissions` `src` ON `src`.`id` = `rp`.`permission_id` AND `src`.`code` = 'user:view'
JOIN `permissions` `p` ON `p`.`code` IN ('system:notices', 'system:notices_send');

INSERT IGNORE INTO `role_menus` (`role_id`, `menu_id`)
SELECT 1, @notice_menu
WHERE @notice_menu IS NOT NULL;

INSERT IGNORE INTO `role_menus` (`role_id`, `menu_id`)
SELECT DISTINCT `rp`.`role_id`, @notice_menu
FROM `role_permissions` `rp`
JOIN `permissions` `src` ON `src`.`id` = `rp`.`permission_id` AND `src`.`code` = 'user:view'
WHERE @notice_menu IS NOT NULL;
