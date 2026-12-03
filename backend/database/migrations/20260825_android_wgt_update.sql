-- Android WGT updates reuse client_releases and /front/api/client/version.
-- version_name is the WGT resource version while build_number identifies the
-- native APK base. iOS keeps using download_url only.

SET @schema_name = DATABASE();

SET @sql = IF(
  EXISTS(SELECT 1 FROM information_schema.columns WHERE table_schema=@schema_name AND table_name='client_releases' AND column_name='wgt_download_url'),
  'SELECT 1',
  'ALTER TABLE `client_releases` ADD COLUMN `wgt_download_url` varchar(1000) NOT NULL DEFAULT '''' AFTER `sha256`'
);
PREPARE stmt FROM @sql; EXECUTE stmt; DEALLOCATE PREPARE stmt;

SET @sql = IF(
  EXISTS(SELECT 1 FROM information_schema.columns WHERE table_schema=@schema_name AND table_name='client_releases' AND column_name='wgt_file_size'),
  'SELECT 1',
  'ALTER TABLE `client_releases` ADD COLUMN `wgt_file_size` bigint UNSIGNED NULL AFTER `wgt_download_url`'
);
PREPARE stmt FROM @sql; EXECUTE stmt; DEALLOCATE PREPARE stmt;

SET @sql = IF(
  EXISTS(SELECT 1 FROM information_schema.columns WHERE table_schema=@schema_name AND table_name='client_releases' AND column_name='wgt_sha256'),
  'SELECT 1',
  'ALTER TABLE `client_releases` ADD COLUMN `wgt_sha256` char(64) NULL AFTER `wgt_file_size`'
);
PREPARE stmt FROM @sql; EXECUTE stmt; DEALLOCATE PREPARE stmt;

SET @sql = IF(
  EXISTS(SELECT 1 FROM information_schema.statistics WHERE table_schema=@schema_name AND table_name='client_releases' AND index_name='uk_client_release_platform_build'),
  'ALTER TABLE `client_releases` DROP INDEX `uk_client_release_platform_build`',
  'SELECT 1'
);
PREPARE stmt FROM @sql; EXECUTE stmt; DEALLOCATE PREPARE stmt;

SET @sql = IF(
  EXISTS(SELECT 1 FROM information_schema.statistics WHERE table_schema=@schema_name AND table_name='client_releases' AND index_name='uk_client_release_platform_build_version'),
  'SELECT 1',
  'ALTER TABLE `client_releases` ADD UNIQUE KEY `uk_client_release_platform_build_version` (`platform`,`build_number`,`version_name`)'
);
PREPARE stmt FROM @sql; EXECUTE stmt; DEALLOCATE PREPARE stmt;
