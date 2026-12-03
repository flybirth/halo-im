CREATE TABLE IF NOT EXISTS `media_objects` (
  `id` bigint unsigned NOT NULL AUTO_INCREMENT,
  `name_sha` char(64) NOT NULL,
  `name` varchar(1024) NOT NULL,
  `object_key` varchar(512) NOT NULL,
  `hash` char(32) NOT NULL,
  `size` bigint unsigned NOT NULL,
  `content_type` varchar(128) NOT NULL DEFAULT '',
  `user_id` varchar(128) NOT NULL DEFAULT '',
  `cause` varchar(64) NOT NULL DEFAULT '',
  `created_at` datetime NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_media_object_name` (`name_sha`),
  KEY `idx_media_object_hash` (`hash`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
