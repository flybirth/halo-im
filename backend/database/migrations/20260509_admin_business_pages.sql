-- Admin business pages for third-party orders, credit, public red packets, and transfer logs.
-- This script is idempotent. It grants the business menus to all existing roles
-- because role names may differ between deployments.

INSERT INTO `menus` (`name`, `path`, `icon`, `sort`, `parent_id`, `is_dir`)
VALUES (CONVERT(0xE4B89AE58AA1E7AEA1E79086 USING utf8mb4), '/business', 'DataAnalysis', 5, 0, 1)
ON DUPLICATE KEY UPDATE
  `name` = VALUES(`name`),
  `icon` = VALUES(`icon`),
  `sort` = VALUES(`sort`),
  `parent_id` = VALUES(`parent_id`),
  `is_dir` = VALUES(`is_dir`);

SET @business_menu_id = (SELECT `id` FROM `menus` WHERE `path` = '/business' LIMIT 1);

INSERT INTO `menus` (`name`, `path`, `icon`, `sort`, `parent_id`, `is_dir`)
VALUES
  (CONVERT(0xE4B89AE58AA1E6A682E8A788 USING utf8mb4), '/business/overview', 'DataBoard', 1, @business_menu_id, 0),
  (CONVERT(0xE8AEA2E58D95E5908CE6ADA5 USING utf8mb4), '/business/orders', 'Tickets', 2, @business_menu_id, 0),
  (CONVERT(0xE68E88E4BFA1E7AEA1E79086 USING utf8mb4), '/business/credits', 'Coin', 3, @business_menu_id, 0),
  (CONVERT(0xE585ACE585B1E7BAA2E58C85E689B9E6ACA1 USING utf8mb4), '/business/public-red-packets', 'Present', 4, @business_menu_id, 0),
  (CONVERT(0xE68F90E78EB0E8BDACE8B4A6E8AEB0E5BD95 USING utf8mb4), '/business/transfers', 'Wallet', 5, @business_menu_id, 0)
ON DUPLICATE KEY UPDATE
  `name` = VALUES(`name`),
  `icon` = VALUES(`icon`),
  `sort` = VALUES(`sort`),
  `parent_id` = VALUES(`parent_id`),
  `is_dir` = VALUES(`is_dir`);

SET @business_overview_menu_id = (SELECT `id` FROM `menus` WHERE `path` = '/business/overview' LIMIT 1);

INSERT INTO `permissions` (`name`, `code`, `menu_id`)
VALUES
  (CONVERT(0xE69FA5E79C8B USING utf8mb4), 'business:view', @business_overview_menu_id),
  (CONVERT(0xE7BC96E8BE91 USING utf8mb4), 'business:edit', @business_overview_menu_id)
ON DUPLICATE KEY UPDATE
  `name` = VALUES(`name`),
  `menu_id` = VALUES(`menu_id`);

INSERT IGNORE INTO `role_menus` (`role_id`, `menu_id`)
SELECT r.`id`, m.`id`
FROM `roles` r
JOIN `menus` m ON m.`path` IN (
  '/business',
  '/business/overview',
  '/business/orders',
  '/business/credits',
  '/business/public-red-packets',
  '/business/transfers'
);
