-- Registration always requires a valid personal invite code.
INSERT INTO `system_configs` (`key`, `value`, `remark`)
VALUES ('registration_invite_required', '1', '注册时必须填写邀请码')
ON DUPLICATE KEY UPDATE
  `value` = VALUES(`value`),
  `remark` = VALUES(`remark`);
