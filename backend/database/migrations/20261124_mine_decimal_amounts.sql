-- Run with the PHP backend and both mines workers paused. The original
-- tables are retained as a pre-migration snapshot after an atomic swap.
DROP PROCEDURE IF EXISTS migrate_mine_decimal_20261124;
DELIMITER $$
CREATE PROCEDURE migrate_mine_decimal_20261124()
migration: BEGIN
    IF (SELECT DATA_TYPE FROM information_schema.COLUMNS
        WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'mine_accounts' AND COLUMN_NAME = 'balance') = 'decimal' THEN
        LEAVE migration;
    END IF;
    IF EXISTS (SELECT 1 FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE()
        AND TABLE_NAME IN ('mine_accounts_cents_backup', 'mine_ledger_cents_backup', 'mine_rules_cents_backup', 'mine_packets_cents_backup', 'mine_claims_cents_backup')) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Check the existing mines migration backup tables';
    END IF;
    DROP TABLE IF EXISTS mine_accounts_decimal_stage;
    CREATE TABLE mine_accounts_decimal_stage LIKE mine_accounts;
    ALTER TABLE mine_accounts_decimal_stage
        MODIFY balance DECIMAL(19,2) NOT NULL DEFAULT 0.00;
    INSERT INTO mine_accounts_decimal_stage
        (id, owner_key, balance)
    SELECT id, owner_key, balance * 0.01
    FROM mine_accounts;
    DROP TABLE IF EXISTS mine_ledger_decimal_stage;
    CREATE TABLE mine_ledger_decimal_stage LIKE mine_ledger;
    ALTER TABLE mine_ledger_decimal_stage
        MODIFY delta DECIMAL(19,2) NOT NULL,
        MODIFY before_balance DECIMAL(19,2) NOT NULL,
        MODIFY after_balance DECIMAL(19,2) NOT NULL;
    INSERT INTO mine_ledger_decimal_stage
        (id, account_id, packet_id, settlement_id, kind, delta, before_balance, after_balance, actor_id, reason, reverses_id, created_at)
    SELECT id, account_id, packet_id, settlement_id, kind, delta * 0.01, before_balance * 0.01, after_balance * 0.01, actor_id, reason, reverses_id, created_at
    FROM mine_ledger;
    DROP TABLE IF EXISTS mine_rules_decimal_stage;
    CREATE TABLE mine_rules_decimal_stage LIKE mine_rules;
    ALTER TABLE mine_rules_decimal_stage
        MODIFY minimum DECIMAL(19,2) NOT NULL;
    INSERT INTO mine_rules_decimal_stage
        (id, shares, mines, odds, minimum, ttl_seconds, enabled)
    SELECT id, shares, mines, odds, minimum * 0.01, ttl_seconds, enabled
    FROM mine_rules;
    DROP TABLE IF EXISTS mine_packets_decimal_stage;
    CREATE TABLE mine_packets_decimal_stage LIKE mine_packets;
    ALTER TABLE mine_packets_decimal_stage
        MODIFY original DECIMAL(19,2) NOT NULL,
        MODIFY deduction DECIMAL(19,2) NOT NULL,
        MODIFY distributed DECIMAL(19,2) NOT NULL,
        MODIFY remaining DECIMAL(19,2) NOT NULL,
        MODIFY payout DECIMAL(19,2) NOT NULL,
        MODIFY refunded DECIMAL(19,2) NOT NULL DEFAULT 0.00;
    INSERT INTO mine_packets_decimal_stage
        (id, group_id, sender_id, sender_name, owner_id, request_id, request_hash, rule_id, rule_snapshot, mines, portions, original, deduction, distributed, remaining, claimed, payout, fee_rate, share_rate, fee_source, share_source, status, publish_attempted, attempted_at, published_at, expires_at, refunded, publish_error, created_at)
    SELECT id, group_id, sender_id, sender_name, owner_id, request_id, request_hash, rule_id, rule_snapshot, mines, portions, original * 0.01, deduction * 0.01, distributed * 0.01, remaining * 0.01, claimed, payout * 0.01, fee_rate, share_rate, fee_source, share_source, status, publish_attempted, attempted_at, published_at, expires_at, refunded * 0.01, publish_error, created_at
    FROM mine_packets;
    DROP TABLE IF EXISTS mine_claims_decimal_stage;
    CREATE TABLE mine_claims_decimal_stage LIKE mine_claims;
    ALTER TABLE mine_claims_decimal_stage
        MODIFY amount DECIMAL(19,2) NOT NULL,
        MODIFY payout DECIMAL(19,2) NOT NULL DEFAULT 0.00,
        MODIFY fee DECIMAL(19,2) NOT NULL DEFAULT 0.00,
        MODIFY share DECIMAL(19,2) NOT NULL DEFAULT 0.00;
    INSERT INTO mine_claims_decimal_stage
        (id, packet_id, user_id, nickname, portion, amount, hit, payout, fee, share, created_at)
    SELECT id, packet_id, user_id, nickname, portion, amount * 0.01, hit, payout * 0.01, fee * 0.01, share * 0.01, created_at
    FROM mine_claims;
    RENAME TABLE
        mine_accounts TO mine_accounts_cents_backup,
        mine_accounts_decimal_stage TO mine_accounts,
        mine_ledger TO mine_ledger_cents_backup,
        mine_ledger_decimal_stage TO mine_ledger,
        mine_rules TO mine_rules_cents_backup,
        mine_rules_decimal_stage TO mine_rules,
        mine_packets TO mine_packets_cents_backup,
        mine_packets_decimal_stage TO mine_packets,
        mine_claims TO mine_claims_cents_backup,
        mine_claims_decimal_stage TO mine_claims;
END$$
DELIMITER ;
CALL migrate_mine_decimal_20261124();
DROP PROCEDURE migrate_mine_decimal_20261124;
