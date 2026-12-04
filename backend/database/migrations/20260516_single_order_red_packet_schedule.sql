-- Single-order public red packet schedule.
-- Each third-party order can be released at transaction_time + delay days, with retry bookkeeping.

DROP PROCEDURE IF EXISTS add_column_if_missing;
DELIMITER $$
CREATE PROCEDURE add_column_if_missing(IN p_table_name VARCHAR(64), IN p_column_name VARCHAR(64), IN p_column_sql TEXT)
BEGIN
  SET @column_exists := (
    SELECT COUNT(*)
    FROM INFORMATION_SCHEMA.COLUMNS
    WHERE TABLE_SCHEMA = DATABASE()
      AND TABLE_NAME = p_table_name
      AND COLUMN_NAME = p_column_name
  );

  SET @add_column_sql := IF(
    @column_exists = 0,
    CONCAT('ALTER TABLE `', p_table_name, '` ADD COLUMN ', p_column_sql),
    'SELECT 1'
  );
  PREPARE add_column_stmt FROM @add_column_sql;
  EXECUTE add_column_stmt;
  DEALLOCATE PREPARE add_column_stmt;
END$$
DELIMITER ;

CALL add_column_if_missing('third_party_orders', 'red_packet_release_at', '`red_packet_release_at` datetime NULL DEFAULT NULL COMMENT ''planned public red packet release time'' AFTER `transaction_time`');
CALL add_column_if_missing('third_party_orders', 'processed_at', '`processed_at` datetime NULL DEFAULT NULL COMMENT ''red packet processed time'' AFTER `batch_id`');
CALL add_column_if_missing('third_party_orders', 'fail_reason', '`fail_reason` varchar(500) NOT NULL DEFAULT '''' COMMENT ''red packet processing failure reason'' AFTER `processed_at`');
CALL add_column_if_missing('third_party_orders', 'retry_count', '`retry_count` int NOT NULL DEFAULT 0 COMMENT ''red packet processing retry count'' AFTER `fail_reason`');
CALL add_column_if_missing('third_party_orders', 'next_retry_at', '`next_retry_at` datetime NULL DEFAULT NULL COMMENT ''next retry time'' AFTER `retry_count`');

DROP PROCEDURE IF EXISTS add_column_if_missing;

DROP PROCEDURE IF EXISTS add_index_if_missing;
DELIMITER $$
CREATE PROCEDURE add_index_if_missing(IN p_table_name VARCHAR(64), IN p_index_name VARCHAR(64), IN p_index_sql TEXT)
BEGIN
  SET @index_exists := (
    SELECT COUNT(*)
    FROM INFORMATION_SCHEMA.STATISTICS
    WHERE TABLE_SCHEMA = DATABASE()
      AND TABLE_NAME = p_table_name
      AND INDEX_NAME = p_index_name
  );

  SET @add_index_sql := IF(@index_exists = 0, p_index_sql, 'SELECT 1');
  PREPARE add_index_stmt FROM @add_index_sql;
  EXECUTE add_index_stmt;
  DEALLOCATE PREPARE add_index_stmt;
END$$
DELIMITER ;

CALL add_index_if_missing('third_party_orders', 'idx_red_packet_release', 'CREATE INDEX `idx_red_packet_release` ON `third_party_orders` (`aggregate_status`, `red_packet_release_at`, `next_retry_at`)');

DROP PROCEDURE IF EXISTS add_index_if_missing;

UPDATE `third_party_orders`
SET `red_packet_release_at` = DATE_ADD(COALESCE(`transaction_time`, CONCAT(`order_date`, ' 00:00:00')), INTERVAL 2 DAY)
WHERE `red_packet_release_at` IS NULL;

INSERT INTO `system_configs` (`key`, `value`, `remark`)
VALUES
  ('third_aes_key', '', 'third-party login AES-256-CBC base64 key'),
  ('third_aes_iv', '', 'third-party login AES-256-CBC base64 IV'),
  ('openim_friend_uid', '', 'comma-separated OpenIM user_id list auto-added as friends after third-party user provisioning'),
  ('third_public_group_id', 'public_notice2', 'third-party users public group id'),
  ('third_public_group_name', 'Public Notice', 'third-party users public group name'),
  ('third_public_group_owner_id', '14', 'local users.id used as public group owner'),
  ('third_order_sync_url', 'https://t.lokhnews.top/sapi/order/payList', 'third-party order sync API URL'),
  ('third_order_date_param', 'ymd', 'third-party order sync date query parameter name'),
  ('third_order_sync_token', '', 'optional third-party order sync bearer token, empty means no token'),
  ('third_order_mock_json', '', 'optional mock JSON for local third-party order sync testing'),
  ('third_order_red_packet_mode', 'single', 'single: release each order at its scheduled time; aggregate: old window aggregation'),
  ('third_order_red_packet_due_limit', '100', 'max due third orders to dispatch per scan'),
  ('third_order_sync_delay_days', '2', 'default third order sync date delay days'),
  ('third_order_red_packet_delay_seconds', '0', 'testing only: release at current sync time plus this many seconds; 0 means use delay days'),
  ('third_order_red_packet_delay_days', '2', 'release public red packet at order transaction time plus this many days')
ON DUPLICATE KEY UPDATE `remark` = VALUES(`remark`);
