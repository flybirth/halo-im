-- Third-party order agent credit rules.
-- Adds agent bookkeeping so agent users can receive credit after public red packet processing.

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

CALL add_column_if_missing('third_party_orders', 'agent_user_id', '`agent_user_id` bigint UNSIGNED NULL DEFAULT NULL COMMENT ''agent local user id'' AFTER `merchant_avatar`');
CALL add_column_if_missing('third_party_orders', 'agent_uid', '`agent_uid` varchar(128) NOT NULL DEFAULT '''' COMMENT ''third-party agent uid'' AFTER `agent_user_id`');
CALL add_column_if_missing('third_party_orders', 'agent_email', '`agent_email` varchar(100) NOT NULL DEFAULT '''' COMMENT ''third-party agent email'' AFTER `agent_uid`');
CALL add_column_if_missing('third_party_orders', 'agent_pid', '`agent_pid` varchar(128) NOT NULL DEFAULT '''' COMMENT ''third-party agent parent uid'' AFTER `agent_email`');
CALL add_column_if_missing('third_party_orders', 'agent_avatar', '`agent_avatar` varchar(512) NOT NULL DEFAULT '''' COMMENT ''third-party agent avatar'' AFTER `agent_pid`');
CALL add_column_if_missing('third_party_orders', 'agent_credit_amount', '`agent_credit_amount` decimal(18, 8) NOT NULL DEFAULT 0.00000000 COMMENT ''agent credit amount'' AFTER `merchant_credit_amount`');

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

CALL add_index_if_missing('third_party_orders', 'idx_agent_user_id', 'CREATE INDEX `idx_agent_user_id` ON `third_party_orders` (`agent_user_id`)');
CALL add_index_if_missing('third_party_orders', 'idx_agent_uid', 'CREATE INDEX `idx_agent_uid` ON `third_party_orders` (`agent_uid`)');

DROP PROCEDURE IF EXISTS add_index_if_missing;

INSERT INTO `system_configs` (`key`, `value`, `remark`)
VALUES
  ('third_order_agent_credit_rate', '0.05', 'third order agent credit rate')
ON DUPLICATE KEY UPDATE `remark` = VALUES(`remark`);
