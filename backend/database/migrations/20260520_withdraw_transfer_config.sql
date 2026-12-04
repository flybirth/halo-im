-- Third-party withdraw transfer API configuration and response storage.

SET @column_exists := (
  SELECT COUNT(*)
  FROM INFORMATION_SCHEMA.COLUMNS
  WHERE TABLE_SCHEMA = DATABASE()
    AND TABLE_NAME = 'third_party_transfer_logs'
    AND COLUMN_NAME = 'third_transfer_id'
);

SET @add_column_sql := IF(
  @column_exists = 0,
  'ALTER TABLE `third_party_transfer_logs` ADD COLUMN `third_transfer_id` varchar(128) NOT NULL DEFAULT '''' COMMENT ''third-party transfer id'' AFTER `wallet_bill_id`',
  'SELECT 1'
);
PREPARE add_column_stmt FROM @add_column_sql;
EXECUTE add_column_stmt;
DEALLOCATE PREPARE add_column_stmt;

SET @index_exists := (
  SELECT COUNT(*)
  FROM INFORMATION_SCHEMA.STATISTICS
  WHERE TABLE_SCHEMA = DATABASE()
    AND TABLE_NAME = 'third_party_transfer_logs'
    AND INDEX_NAME = 'idx_third_transfer_id'
);

SET @add_index_sql := IF(
  @index_exists = 0,
  'CREATE INDEX `idx_third_transfer_id` ON `third_party_transfer_logs` (`third_transfer_id`)',
  'SELECT 1'
);
PREPARE add_index_stmt FROM @add_index_sql;
EXECUTE add_index_stmt;
DEALLOCATE PREPARE add_index_stmt;

INSERT INTO `system_configs` (`key`, `value`, `remark`)
VALUES
  ('third_withdraw_url', '', 'third-party withdraw transfer API URL; POST JSON {"uid": third_uid, "balance": amount, "flowId": wallet_bill_id}')
ON DUPLICATE KEY UPDATE `remark` = VALUES(`remark`);
