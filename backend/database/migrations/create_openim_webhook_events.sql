CREATE TABLE IF NOT EXISTS `openim_webhook_events` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `command` varchar(100) NOT NULL COMMENT 'OpenIM callback command',
  `operation_id` varchar(128) NOT NULL DEFAULT '' COMMENT 'OpenIM operationID header or payload field',
  `payload_hash` char(64) NOT NULL COMMENT 'sha256(command|payload)',
  `payload_json` mediumtext NOT NULL COMMENT 'raw callback payload json',
  `status` tinyint NOT NULL DEFAULT 0 COMMENT '0 processing, 1 done, 2 failed',
  `error_msg` varchar(1000) NULL DEFAULT NULL,
  `processed_at` datetime NULL DEFAULT NULL,
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_command_payload` (`command`, `payload_hash`),
  KEY `idx_command_created` (`command`, `created_at`),
  KEY `idx_operation_id` (`operation_id`),
  KEY `idx_status_created` (`status`, `created_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='OpenIM webhook processing events';
