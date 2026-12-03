CREATE TABLE IF NOT EXISTS `push_devices` (
  `id` bigint unsigned NOT NULL AUTO_INCREMENT,
  `user_id` varchar(64) NOT NULL,
  `platform` varchar(16) NOT NULL,
  `provider` varchar(32) NOT NULL,
  `device_token` varchar(200) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  `bundle_id` varchar(255) NOT NULL DEFAULT '',
  `environment` varchar(16) NOT NULL DEFAULT 'production',
  `device_id` varchar(128) NOT NULL DEFAULT '',
  `app_version` varchar(32) NOT NULL DEFAULT '',
  `last_seen_at` datetime NOT NULL,
  `expires_at` datetime DEFAULT NULL,
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_push_provider_token` (`provider`, `device_token`),
  KEY `idx_push_user_provider` (`user_id`, `provider`),
  KEY `idx_push_expires_at` (`expires_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
