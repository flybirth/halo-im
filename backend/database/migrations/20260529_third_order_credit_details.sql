-- Third-party order credit detail records.
-- One order can have multiple credit receivers, especially multiple agents.

CREATE TABLE IF NOT EXISTS `third_party_order_credit_details` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `order_id` bigint UNSIGNED NOT NULL,
  `third_order_id` varchar(128) NOT NULL DEFAULT '',
  `user_type_id` tinyint NOT NULL COMMENT '1 member, 2 merchant, 3 agent',
  `third_uid` varchar(128) NOT NULL DEFAULT '',
  `email` varchar(100) NOT NULL DEFAULT '',
  `pid` varchar(128) NOT NULL DEFAULT '',
  `avatar` varchar(512) NOT NULL DEFAULT '',
  `local_user_id` bigint UNSIGNED NULL DEFAULT NULL,
  `credit_amount` decimal(18, 8) NOT NULL DEFAULT 0.00000000,
  `raw_meta` mediumtext NULL,
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  KEY `idx_order_id` (`order_id`),
  KEY `idx_third_order_id` (`third_order_id`),
  KEY `idx_user_type` (`user_type_id`),
  KEY `idx_local_user_id` (`local_user_id`),
  KEY `idx_third_uid` (`third_uid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='third-party order credit receiver details';
