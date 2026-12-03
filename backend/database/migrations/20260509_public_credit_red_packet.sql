-- Public credit red packet support.
-- Apply after add_red_packet_safety_indexes.sql.

ALTER TABLE `wallets`
  MODIFY COLUMN `balance` decimal(18, 8) NOT NULL DEFAULT 0.00000000,
  MODIFY COLUMN `frozen_amount` decimal(18, 8) NOT NULL DEFAULT 0.00000000,
  MODIFY COLUMN `total_recharge` decimal(18, 8) NOT NULL DEFAULT 0.00000000,
  MODIFY COLUMN `total_withdraw` decimal(18, 8) NOT NULL DEFAULT 0.00000000;

ALTER TABLE `wallet_bills`
  MODIFY COLUMN `amount` decimal(18, 8) NOT NULL,
  MODIFY COLUMN `balance_after` decimal(18, 8) NOT NULL;

ALTER TABLE `red_packets`
  MODIFY COLUMN `total_amount` decimal(18, 8) NOT NULL,
  MODIFY COLUMN `remain_amount` decimal(18, 8) NOT NULL,
  ADD COLUMN `biz_type` tinyint NOT NULL DEFAULT 1 COMMENT '1 normal, 2 public credit' AFTER `type`,
  ADD COLUMN `allocated_amount` decimal(18, 8) NOT NULL DEFAULT 0.00000000 COMMENT 'allocated claimable amount' AFTER `remain_count`,
  ADD COLUMN `release_amount` decimal(18, 8) NOT NULL DEFAULT 0.00000000 COMMENT 'released amount not allocated/refunded' AFTER `allocated_amount`,
  ADD COLUMN `source_batch_id` bigint UNSIGNED NULL DEFAULT NULL COMMENT 'public credit red packet batch id' AFTER `release_amount`,
  ADD INDEX `idx_biz_type` (`biz_type`),
  ADD INDEX `idx_source_batch_id` (`source_batch_id`);

ALTER TABLE `red_packet_records`
  MODIFY COLUMN `amount` decimal(18, 8) NOT NULL;

CREATE TABLE IF NOT EXISTS `user_credits` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `user_id` bigint UNSIGNED NOT NULL,
  `total_credit` decimal(18, 8) NOT NULL DEFAULT 0.00000000,
  `available_credit` decimal(18, 8) NOT NULL DEFAULT 0.00000000,
  `frozen_credit` decimal(18, 8) NOT NULL DEFAULT 0.00000000,
  `used_credit` decimal(18, 8) NOT NULL DEFAULT 0.00000000,
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_user_id` (`user_id`),
  KEY `idx_available_credit` (`available_credit`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='user credit ledger';

CREATE TABLE IF NOT EXISTS `user_credit_logs` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `user_id` bigint UNSIGNED NOT NULL,
  `type` tinyint NOT NULL COMMENT '1 add, 2 freeze, 3 consume, 4 release',
  `amount` decimal(18, 8) NOT NULL,
  `before_available` decimal(18, 8) NOT NULL DEFAULT 0.00000000,
  `after_available` decimal(18, 8) NOT NULL DEFAULT 0.00000000,
  `before_frozen` decimal(18, 8) NOT NULL DEFAULT 0.00000000,
  `after_frozen` decimal(18, 8) NOT NULL DEFAULT 0.00000000,
  `related_type` varchar(40) NOT NULL DEFAULT '',
  `related_id` bigint UNSIGNED NULL DEFAULT NULL,
  `remark` varchar(255) NOT NULL DEFAULT '',
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  KEY `idx_user_created` (`user_id`, `created_at`),
  KEY `idx_related` (`related_type`, `related_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='user credit change logs';

CREATE TABLE IF NOT EXISTS `third_party_orders` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `third_order_id` varchar(128) NOT NULL,
  `third_uid` varchar(128) NOT NULL,
  `email` varchar(100) NOT NULL DEFAULT '',
  `pid` varchar(128) NOT NULL DEFAULT '',
  `avatar` varchar(512) NOT NULL DEFAULT '',
  `order_amount` decimal(18, 8) NOT NULL DEFAULT 0.00000000,
  `credit_amount` decimal(18, 8) NOT NULL DEFAULT 0.00000000,
  `red_packet_amount` decimal(18, 8) NOT NULL DEFAULT 0.00000000,
  `order_date` date NOT NULL,
  `transaction_time` datetime NULL DEFAULT NULL,
  `raw_payload` mediumtext NULL,
  `sync_status` tinyint NOT NULL DEFAULT 1 COMMENT '1 synced, 2 ignored',
  `aggregate_status` tinyint NOT NULL DEFAULT 0 COMMENT '0 pending, 1 aggregated',
  `batch_id` bigint UNSIGNED NULL DEFAULT NULL,
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_third_order_id` (`third_order_id`),
  KEY `idx_order_date` (`order_date`),
  KEY `idx_aggregate_status` (`aggregate_status`, `transaction_time`),
  KEY `idx_third_uid` (`third_uid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='third party order sync records';

CREATE TABLE IF NOT EXISTS `third_order_sync_logs` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `sync_date` date NOT NULL,
  `status` tinyint NOT NULL DEFAULT 0 COMMENT '0 running, 1 success, 2 failed',
  `total_count` int NOT NULL DEFAULT 0,
  `new_count` int NOT NULL DEFAULT 0,
  `error_msg` varchar(500) NOT NULL DEFAULT '',
  `started_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `finished_at` datetime NULL DEFAULT NULL,
  PRIMARY KEY (`id`),
  KEY `idx_sync_date` (`sync_date`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='third order sync logs';

CREATE TABLE IF NOT EXISTS `public_red_packet_batches` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `window_start` datetime NOT NULL,
  `window_end` datetime NOT NULL,
  `group_id` varchar(64) NOT NULL,
  `order_count` int NOT NULL DEFAULT 0,
  `order_amount` decimal(18, 8) NOT NULL DEFAULT 0.00000000,
  `red_packet_amount` decimal(18, 8) NOT NULL DEFAULT 0.00000000,
  `allocated_amount` decimal(18, 8) NOT NULL DEFAULT 0.00000000,
  `release_amount` decimal(18, 8) NOT NULL DEFAULT 0.00000000,
  `red_packet_id` bigint UNSIGNED NULL DEFAULT NULL,
  `status` tinyint NOT NULL DEFAULT 0 COMMENT '0 created, 1 sent, 2 no eligible user, 3 failed',
  `error_msg` varchar(500) NOT NULL DEFAULT '',
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  KEY `idx_window` (`window_start`, `window_end`),
  KEY `idx_status` (`status`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='public credit red packet batches';

CREATE TABLE IF NOT EXISTS `red_packet_allocations` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `red_packet_id` bigint UNSIGNED NOT NULL,
  `user_id` bigint UNSIGNED NOT NULL,
  `allocated_amount` decimal(18, 8) NOT NULL,
  `credit_frozen_amount` decimal(18, 8) NOT NULL,
  `status` tinyint NOT NULL DEFAULT 1 COMMENT '1 pending, 2 grabbed, 3 expired released',
  `grabbed_at` datetime NULL DEFAULT NULL,
  `expired_at` datetime NULL DEFAULT NULL,
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_red_packet_user` (`red_packet_id`, `user_id`),
  KEY `idx_user_status` (`user_id`, `status`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='public credit red packet allocations';

CREATE TABLE IF NOT EXISTS `third_party_transfer_logs` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `user_id` bigint UNSIGNED NOT NULL,
  `wallet_bill_id` bigint UNSIGNED NULL DEFAULT NULL,
  `amount` decimal(18, 8) NOT NULL,
  `status` tinyint NOT NULL DEFAULT 0 COMMENT '0 pending, 1 success, 2 failed',
  `request_payload` mediumtext NULL,
  `response_payload` mediumtext NULL,
  `error_msg` varchar(500) NOT NULL DEFAULT '',
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  KEY `idx_user_created` (`user_id`, `created_at`),
  KEY `idx_wallet_bill_id` (`wallet_bill_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='third party withdraw transfer logs';

INSERT INTO `system_configs` (`key`, `value`, `remark`)
VALUES
  ('third_order_credit_rate', '1', 'third order amount to credit rate'),
  ('third_order_red_packet_rate', '1', 'third order amount to public red packet rate'),
  ('public_credit_red_packet_interval_minutes', '5', 'public credit red packet aggregation interval minutes'),
  ('public_credit_red_packet_sender_id', '', 'local user id used to send public credit red packet messages'),
  ('withdraw_min_amount', '10', 'minimum withdraw amount')
ON DUPLICATE KEY UPDATE `remark` = VALUES(`remark`);
