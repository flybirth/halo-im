-- Remove retired wallet and red-packet product surfaces without deleting
-- historical financial tables, messages, bills, transfers, or audit records.
-- This migration is idempotent and safe to re-run.

SET NAMES utf8mb4;

START TRANSACTION;

DELETE `rm`
FROM `role_menus` AS `rm`
INNER JOIN `menus` AS `m` ON `m`.`id` = `rm`.`menu_id`
WHERE `m`.`path` IN (
  '/red-packet',
  '/red-packet/list',
  '/red-packet/stats',
  '/wallet',
  '/wallet/list',
  '/wallet/recharge',
  '/wallet/withdraw',
  '/wallet/stats',
  '/business/public-red-packets',
  '/business/transfers'
);

DELETE `p`
FROM `permissions` AS `p`
LEFT JOIN `menus` AS `m` ON `m`.`id` = `p`.`menu_id`
WHERE `p`.`code` IN (
  'redpacket:view',
  'redpacket:edit',
  'redpacket:stats',
  'wallet:view',
  'wallet:recharge',
  'wallet:recharge_review',
  'wallet:withdraw',
  'wallet:withdraw_review',
  'wallet:stats'
)
OR `m`.`path` IN (
  '/red-packet',
  '/red-packet/list',
  '/red-packet/stats',
  '/wallet',
  '/wallet/list',
  '/wallet/recharge',
  '/wallet/withdraw',
  '/wallet/stats',
  '/business/public-red-packets',
  '/business/transfers'
);

DELETE FROM `menus`
WHERE `path` IN (
  '/red-packet',
  '/red-packet/list',
  '/red-packet/stats',
  '/wallet',
  '/wallet/list',
  '/wallet/recharge',
  '/wallet/withdraw',
  '/wallet/stats',
  '/business/public-red-packets',
  '/business/transfers'
);

DELETE FROM `system_configs`
WHERE `key` IN (
  'red_packet_expire_hours',
  'withdraw_min_amount',
  'recharge_need_review',
  'withdraw_need_review',
  'third_order_red_packet_rate',
  'public_credit_red_packet_interval_minutes',
  'public_credit_red_packet_sender_id',
  'third_order_red_packet_mode',
  'third_order_red_packet_due_limit',
  'third_order_red_packet_delay_seconds',
  'third_order_red_packet_delay_days',
  'third_partner_red_packet_rate',
  'third_normal_red_packet_rate',
  'third_withdraw_url'
);

COMMIT;
