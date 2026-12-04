SET NAMES utf8mb4;

CREATE TABLE IF NOT EXISTS `discover_ads` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `title` varchar(100) NOT NULL,
  `subtitle` varchar(240) NOT NULL DEFAULT '',
  `badge` varchar(40) NOT NULL DEFAULT '',
  `image_url` varchar(1000) NOT NULL DEFAULT '',
  `target_url` varchar(2000) NOT NULL DEFAULT '',
  `sort` int UNSIGNED NOT NULL DEFAULT 0,
  `status` tinyint(1) NOT NULL DEFAULT 1,
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  KEY `idx_discover_ads_status_sort` (`status`, `sort`, `id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `discover_apps` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `name` varchar(60) NOT NULL COMMENT '应用名称',
  `description` varchar(160) NOT NULL DEFAULT '' COMMENT '应用说明',
  `icon_url` varchar(1000) NOT NULL COMMENT '应用图标地址',
  `target_url` varchar(2000) NOT NULL COMMENT '内置浏览器打开地址',
  `sort` int UNSIGNED NOT NULL DEFAULT 0 COMMENT '排序，数值越小越靠前',
  `status` tinyint(1) NOT NULL DEFAULT 1 COMMENT '0停用，1启用',
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  KEY `idx_discover_apps_status_sort` (`status`, `sort`, `id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

INSERT INTO `menus` (`name`, `path`, `icon`, `parent_id`, `is_dir`, `sort`)
VALUES ('发现管理', '/discover', 'Compass', 0, 1, 5)
ON DUPLICATE KEY UPDATE `name` = VALUES(`name`), `icon` = VALUES(`icon`), `sort` = VALUES(`sort`);
SET @discover_menu_id = (SELECT `id` FROM `menus` WHERE `path` = '/discover' LIMIT 1);

INSERT INTO `menus` (`name`, `path`, `icon`, `parent_id`, `is_dir`, `sort`)
VALUES ('应用管理', '/discover/apps', 'Grid', @discover_menu_id, 0, 1)
ON DUPLICATE KEY UPDATE `name` = VALUES(`name`), `icon` = VALUES(`icon`), `parent_id` = VALUES(`parent_id`), `sort` = VALUES(`sort`);
SET @discover_apps_menu_id = (SELECT `id` FROM `menus` WHERE `path` = '/discover/apps' LIMIT 1);

INSERT INTO `permissions` (`name`, `code`, `menu_id`) VALUES
  ('查看发现应用', 'discover:app_view', @discover_apps_menu_id),
  ('管理发现应用', 'discover:app_edit', @discover_apps_menu_id)
ON DUPLICATE KEY UPDATE `name` = VALUES(`name`), `menu_id` = VALUES(`menu_id`);

INSERT IGNORE INTO `role_menus` (`role_id`, `menu_id`)
SELECT DISTINCT `rm`.`role_id`, @discover_menu_id
FROM `role_menus` `rm`
INNER JOIN `menus` `m` ON `m`.`id` = `rm`.`menu_id`
WHERE `m`.`path` = '/system/config';
INSERT IGNORE INTO `role_menus` (`role_id`, `menu_id`)
SELECT DISTINCT `rm`.`role_id`, @discover_apps_menu_id
FROM `role_menus` `rm`
INNER JOIN `menus` `m` ON `m`.`id` = `rm`.`menu_id`
WHERE `m`.`path` = '/system/config';
