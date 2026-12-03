SET NAMES utf8mb4;

-- Only the first configured account is the canonical LINKX official customer service.
-- This makes the migration safe for environments that already customized the first ID.
INSERT INTO `system_configs` (`key`, `value`, `remark`)
SELECT
  'openim_retired_service_uids',
  TRIM(SUBSTRING(`value`, LOCATE(',', `value`) + 1)),
  '历史客服账号，仅用于从普通联系人列表隐藏'
FROM `system_configs`
WHERE `key` = 'openim_friend_uid'
  AND LOCATE(',', `value`) > 0
ON DUPLICATE KEY UPDATE
  `value` = VALUES(`value`),
  `remark` = VALUES(`remark`);

UPDATE `system_configs`
SET
  `value` = TRIM(SUBSTRING_INDEX(`value`, ',', 1)),
  `remark` = '唯一官方客服OpenIM用户ID'
WHERE `key` = 'openim_friend_uid'
  AND TRIM(`value`) <> '';

UPDATE `users` AS `u`
INNER JOIN `system_configs` AS `c`
  ON `c`.`key` = 'openim_friend_uid'
  AND `u`.`user_id` = `c`.`value`
SET
  `u`.`nickname` = 'LINKX 官方客服',
  `u`.`avatar` = 'https://app.linkx.buzz/static/images/linkx-app-icon.png';
