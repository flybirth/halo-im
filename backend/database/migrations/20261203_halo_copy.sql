SET NAMES utf8mb4;

UPDATE `discover_ads`
SET
  `title` = 'Halo 发现页已开放',
  `subtitle` = '消息、社群和服务入口集中到发现页，聊天主流程保持不变。',
  `badge` = '产品进展'
WHERE `target_url` = 'linkx://article/ecosystem-2026';

UPDATE `users` AS `u`
INNER JOIN `system_configs` AS `c`
  ON `c`.`key` = 'openim_friend_uid'
  AND `u`.`user_id` = `c`.`value`
SET
  `u`.`nickname` = 'Halo 官方客服';
