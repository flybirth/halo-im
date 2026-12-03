-- Third-party order partner/non-partner red packet rules.
-- Adds member/merchant bookkeeping so credits can be distributed after the public red packet is sent.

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

CALL add_column_if_missing('third_party_orders', 'member_user_id', '`member_user_id` bigint UNSIGNED NULL DEFAULT NULL COMMENT ''member local user id'' AFTER `third_uid`');
CALL add_column_if_missing('third_party_orders', 'merchant_user_id', '`merchant_user_id` bigint UNSIGNED NULL DEFAULT NULL COMMENT ''merchant local user id'' AFTER `member_user_id`');
CALL add_column_if_missing('third_party_orders', 'merchant_uid', '`merchant_uid` varchar(128) NOT NULL DEFAULT '''' COMMENT ''third-party merchant uid'' AFTER `merchant_user_id`');
CALL add_column_if_missing('third_party_orders', 'merchant_email', '`merchant_email` varchar(100) NOT NULL DEFAULT '''' COMMENT ''third-party merchant email'' AFTER `merchant_uid`');
CALL add_column_if_missing('third_party_orders', 'merchant_pid', '`merchant_pid` varchar(128) NOT NULL DEFAULT '''' COMMENT ''third-party merchant parent uid'' AFTER `merchant_email`');
CALL add_column_if_missing('third_party_orders', 'merchant_avatar', '`merchant_avatar` varchar(512) NOT NULL DEFAULT '''' COMMENT ''third-party merchant avatar'' AFTER `merchant_pid`');
CALL add_column_if_missing('third_party_orders', 'merchant_credit_amount', '`merchant_credit_amount` decimal(18, 8) NOT NULL DEFAULT 0.00000000 COMMENT ''merchant credit amount'' AFTER `credit_amount`');
CALL add_column_if_missing('third_party_orders', 'is_partner_order', '`is_partner_order` tinyint NOT NULL DEFAULT 0 COMMENT ''1 partner merchant order, 0 normal order'' AFTER `merchant_credit_amount`');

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

CALL add_index_if_missing('third_party_orders', 'idx_member_user_id', 'CREATE INDEX `idx_member_user_id` ON `third_party_orders` (`member_user_id`)');
CALL add_index_if_missing('third_party_orders', 'idx_merchant_user_id', 'CREATE INDEX `idx_merchant_user_id` ON `third_party_orders` (`merchant_user_id`)');
CALL add_index_if_missing('third_party_orders', 'idx_partner_order', 'CREATE INDEX `idx_partner_order` ON `third_party_orders` (`is_partner_order`)');

DROP PROCEDURE IF EXISTS add_index_if_missing;

INSERT INTO `system_configs` (`key`, `value`, `remark`)
VALUES
  ('third_partner_member_credit_rate', '1', 'partner order member credit rate'),
  ('third_partner_merchant_credit_rate', '0.2', 'partner order merchant credit rate'),
  ('third_partner_red_packet_rate', '0.1', 'partner order public red packet rate'),
  ('third_normal_member_credit_rate', '0.2', 'normal order member credit rate'),
  ('third_normal_red_packet_rate', '0.05', 'normal order public red packet rate')
ON DUPLICATE KEY UPDATE `remark` = VALUES(`remark`);
