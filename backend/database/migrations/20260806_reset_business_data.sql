SET NAMES utf8mb4;
SET FOREIGN_KEY_CHECKS = 0;

TRUNCATE TABLE `admin_logs`;
TRUNCATE TABLE `call_records`;
TRUNCATE TABLE `chat_settings`;
TRUNCATE TABLE `group_members`;
TRUNCATE TABLE `groups`;
TRUNCATE TABLE `im_message_records`;
TRUNCATE TABLE `message_favorites`;
TRUNCATE TABLE `messages`;
TRUNCATE TABLE `openim_webhook_events`;
TRUNCATE TABLE `password_reset_codes`;
TRUNCATE TABLE `red_packet_records`;
TRUNCATE TABLE `red_packets`;
TRUNCATE TABLE `sensitive_words`;
TRUNCATE TABLE `third_sync_tasks`;
TRUNCATE TABLE `user_blacklist`;
TRUNCATE TABLE `user_feedback`;
TRUNCATE TABLE `user_friend_applications`;
TRUNCATE TABLE `user_friends`;
TRUNCATE TABLE `user_invitations`;
TRUNCATE TABLE `user_presence`;
TRUNCATE TABLE `user_privacy_settings`;
TRUNCATE TABLE `user_reports`;
TRUNCATE TABLE `wallet_bills`;
TRUNCATE TABLE `wallets`;

DELETE FROM `users`
WHERE `user_id` NOT IN ('user_6a736e0e69f4c', 'user_6a736e0eac7c7');

INSERT INTO `wallets` (`user_id`, `balance`, `frozen_amount`, `total_recharge`, `total_withdraw`)
SELECT `id`, 0, 0, 0, 0
FROM `users`
WHERE `user_id` IN ('user_6a736e0e69f4c', 'user_6a736e0eac7c7');

INSERT INTO `user_privacy_settings`
  (`user_id`, `online_visibility`, `group_invite_permission`, `allow_group_friend_add`, `created_at`, `updated_at`)
SELECT `id`, 0, 1, 1, NOW(), NOW()
FROM `users`
WHERE `user_id` IN ('user_6a736e0e69f4c', 'user_6a736e0eac7c7');

UPDATE `system_configs`
SET `value` = 'OpenIM聊天'
WHERE `key` = 'site_name';

SET FOREIGN_KEY_CHECKS = 1;
