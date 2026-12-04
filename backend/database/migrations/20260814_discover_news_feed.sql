SET NAMES utf8mb4;

CREATE TABLE IF NOT EXISTS `discover_news` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `source` varchar(100) NOT NULL,
  `title` varchar(500) NOT NULL,
  `summary` text NOT NULL,
  `image_url` varchar(1000) NOT NULL DEFAULT '',
  `target_url` varchar(2000) NOT NULL,
  `url_hash` char(64) NOT NULL,
  `published_at` datetime NOT NULL,
  `fetched_at` datetime NOT NULL,
  `status` tinyint(1) NOT NULL DEFAULT 1,
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_discover_news_url_hash` (`url_hash`),
  KEY `idx_discover_news_status_published` (`status`, `published_at`, `id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

SET @discover_apps_exists = (
  SELECT COUNT(*) FROM `information_schema`.`tables`
  WHERE `table_schema` = DATABASE() AND `table_name` = 'discover_apps'
);
SET @discover_icon_sql = IF(
  @discover_apps_exists > 0,
  'UPDATE `discover_apps` SET `icon_url` = ''https://app.linkx.buzz/static/images/discover/ad-herbal-courtyard.jpg'' WHERE `target_url` = ''https://herbalcourtyard.buzz/''',
  'SELECT 1'
);
PREPARE discover_icon_statement FROM @discover_icon_sql;
EXECUTE discover_icon_statement;
DEALLOCATE PREPARE discover_icon_statement;
