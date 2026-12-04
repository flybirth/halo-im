-- Remove retired external SSO, user-sync, order, and credit metadata without
-- changing or deleting historical users, orders, credits, messages, or logs.
-- This migration is idempotent and safe to re-run.

SET NAMES utf8mb4;

START TRANSACTION;

DELETE `rm`
FROM `role_menus` AS `rm`
INNER JOIN `menus` AS `m` ON `m`.`id` = `rm`.`menu_id`
WHERE `m`.`path` IN (
  '/business',
  '/business/overview',
  '/business/orders',
  '/business/credits',
  '/business/public-red-packets',
  '/business/transfers'
);

DELETE `p`
FROM `permissions` AS `p`
LEFT JOIN `menus` AS `m` ON `m`.`id` = `p`.`menu_id`
WHERE `p`.`code` IN (
  'business:view',
  'business:edit'
)
OR `m`.`path` IN (
  '/business',
  '/business/overview',
  '/business/orders',
  '/business/credits',
  '/business/public-red-packets',
  '/business/transfers'
);

DELETE FROM `menus`
WHERE `path` IN (
  '/business/overview',
  '/business/orders',
  '/business/credits',
  '/business/public-red-packets',
  '/business/transfers',
  '/business'
);

DELETE FROM `system_configs`
WHERE `key` IN (
  'third_aes_key',
  'third_aes_iv',
  'third_sync_ip_whitelist',
  'third_public_group_id',
  'third_public_group_name',
  'third_public_group_owner_id',
  'third_order_sync_url',
  'third_order_date_param',
  'third_order_sync_token',
  'third_order_mock_json',
  'third_order_page_size',
  'third_order_sync_delay_days',
  'third_order_credit_rate',
  'third_order_agent_credit_rate',
  'third_partner_member_credit_rate',
  'third_partner_merchant_credit_rate',
  'third_normal_member_credit_rate',
  'third_order_red_packet_rate',
  'third_order_red_packet_mode',
  'third_order_red_packet_due_limit',
  'third_order_red_packet_delay_seconds',
  'third_order_red_packet_delay_days',
  'third_partner_red_packet_rate',
  'third_normal_red_packet_rate',
  'public_credit_red_packet_interval_minutes',
  'public_credit_red_packet_sender_id',
  'third_withdraw_url'
);

COMMIT;
