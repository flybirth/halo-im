CREATE TABLE IF NOT EXISTS mine_accounts (
 id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
 owner_key VARCHAR(100) NOT NULL UNIQUE,
 balance DECIMAL(19,2) NOT NULL DEFAULT 0,
 CHECK (balance >= 0)
) ENGINE=InnoDB;
CREATE TABLE IF NOT EXISTS mine_ledger (
 id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
 account_id BIGINT UNSIGNED NOT NULL,
 packet_id CHAR(32) NULL,
 settlement_id VARCHAR(100) NOT NULL,
 kind VARCHAR(32) NOT NULL,
 delta DECIMAL(19,2) NOT NULL,
 before_balance DECIMAL(19,2) NOT NULL,
 after_balance DECIMAL(19,2) NOT NULL,
 actor_id BIGINT UNSIGNED NULL,
 reason VARCHAR(250) NULL,
 reverses_id BIGINT UNSIGNED NULL UNIQUE,
 created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
 UNIQUE KEY event_once (account_id, settlement_id, kind),
 KEY by_account (account_id,id),
 KEY by_packet (packet_id,id),
 KEY by_settlement (settlement_id)
) ENGINE=InnoDB;
CREATE TABLE IF NOT EXISTS mine_rules (
 id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
 shares SMALLINT UNSIGNED NOT NULL,
 mines TINYINT UNSIGNED NOT NULL,
 odds INT UNSIGNED NOT NULL,
 minimum DECIMAL(19,2) NOT NULL,
 ttl_seconds INT UNSIGNED NOT NULL DEFAULT 300,
 enabled TINYINT NOT NULL DEFAULT 0
) ENGINE=InnoDB;
CREATE TABLE IF NOT EXISTS mine_settings (
 id TINYINT NOT NULL PRIMARY KEY,
 fee INT UNSIGNED NOT NULL DEFAULT 0,
 share_rate INT UNSIGNED NOT NULL DEFAULT 0,
 allow_members TINYINT NOT NULL DEFAULT 0
) ENGINE=InnoDB;
INSERT IGNORE INTO mine_settings (id) VALUES (1);
CREATE TABLE IF NOT EXISTS mine_creator_grants (
 user_id VARCHAR(100) NOT NULL PRIMARY KEY
) ENGINE=InnoDB;
CREATE TABLE IF NOT EXISTS mine_group_creators (
 group_id VARCHAR(100) NOT NULL PRIMARY KEY,
 user_id VARCHAR(100) NOT NULL
) ENGINE=InnoDB;
INSERT IGNORE INTO mine_group_creators (group_id,user_id)
SELECT JSON_UNQUOTE(JSON_EXTRACT(payload_json,'$.groupID')), JSON_UNQUOTE(JSON_EXTRACT(payload_json,'$.ownerUserID'))
FROM openim_webhook_events
WHERE command='callbackAfterCreateGroupCommand' AND JSON_VALID(payload_json)
  AND JSON_EXTRACT(payload_json,'$.groupID') IS NOT NULL
  AND JSON_EXTRACT(payload_json,'$.ownerUserID') IS NOT NULL
ORDER BY id;
CREATE TABLE IF NOT EXISTS mine_owner_fees (
 user_id VARCHAR(100) NOT NULL PRIMARY KEY,
 fee INT UNSIGNED NOT NULL
) ENGINE=InnoDB;
CREATE TABLE IF NOT EXISTS mine_group_settings (
 group_id VARCHAR(100) NOT NULL PRIMARY KEY,
 enabled TINYINT NULL,
 allow_members TINYINT NULL,
 fee INT UNSIGNED NULL,
 share_rate INT UNSIGNED NULL,
 member_mode VARCHAR(16) NOT NULL DEFAULT 'owner',
 member_ids JSON NULL
) ENGINE=InnoDB;
CREATE TABLE IF NOT EXISTS mine_config_audit (
 id BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
 admin_id BIGINT UNSIGNED NOT NULL,
 operation VARCHAR(32) NOT NULL,
 target VARCHAR(100) NOT NULL,
 before_value JSON NULL,
 after_value JSON NULL,
 created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6)
) ENGINE=InnoDB;
CREATE TABLE IF NOT EXISTS mine_packets (
 id CHAR(32) NOT NULL PRIMARY KEY,
 group_id VARCHAR(100) NOT NULL,
 sender_id VARCHAR(100) NOT NULL,
 sender_name VARCHAR(100) NOT NULL,
 owner_id VARCHAR(100) NOT NULL,
 request_id VARCHAR(80) NOT NULL,
 request_hash CHAR(64) NOT NULL,
 rule_id BIGINT UNSIGNED NOT NULL,
 rule_snapshot JSON NOT NULL,
 mines JSON NOT NULL,
 portions JSON NOT NULL,
 original DECIMAL(19,2) NOT NULL,
 deduction DECIMAL(19,2) NOT NULL,
 distributed DECIMAL(19,2) NOT NULL,
 remaining DECIMAL(19,2) NOT NULL,
 claimed SMALLINT UNSIGNED NOT NULL DEFAULT 0,
 payout DECIMAL(19,2) NOT NULL,
 fee_rate INT UNSIGNED NOT NULL,
 share_rate INT UNSIGNED NOT NULL,
 fee_source VARCHAR(16) NOT NULL,
 share_source VARCHAR(16) NOT NULL,
 status VARCHAR(24) NOT NULL,
 publish_attempted TINYINT NOT NULL DEFAULT 0,
 attempted_at DATETIME(6) NULL,
 published_at DATETIME(6) NULL,
 expires_at DATETIME(6) NULL,
 refunded DECIMAL(19,2) NOT NULL DEFAULT 0,
 publish_error VARCHAR(250) NULL,
 created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
 UNIQUE KEY request_once (sender_id, request_id),
 KEY by_group (group_id,created_at),
 KEY by_status (status, expires_at, created_at),
 CHECK (remaining >= 0)
) ENGINE=InnoDB;
CREATE TABLE IF NOT EXISTS mine_claims (
 id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
 packet_id CHAR(32) NOT NULL,
 user_id VARCHAR(100) NOT NULL,
 nickname VARCHAR(100) NOT NULL,
 portion SMALLINT UNSIGNED NOT NULL,
 amount DECIMAL(19,2) NOT NULL,
 hit TINYINT NOT NULL,
 payout DECIMAL(19,2) NOT NULL DEFAULT 0,
 fee DECIMAL(19,2) NOT NULL DEFAULT 0,
 share DECIMAL(19,2) NOT NULL DEFAULT 0,
 created_at DATETIME(6) DEFAULT CURRENT_TIMESTAMP(6) NOT NULL,
 UNIQUE KEY user_once (packet_id,user_id),
 UNIQUE KEY portion_once (packet_id,portion)
) ENGINE=InnoDB;
INSERT INTO menus (name,path,icon,parent_id,is_dir,sort)
VALUES ('红包扫雷','/mines','Gift',0,0,98)
ON DUPLICATE KEY UPDATE name=VALUES(name);
SET @mine_menu = (SELECT id FROM menus WHERE path='/mines' LIMIT 1);
INSERT IGNORE INTO permissions (name,code,menu_id)
VALUES ('查看红包','mines:view',@mine_menu),('配置红包','mines:manage',@mine_menu),
       ('积分调账','mines:adjust',@mine_menu),('处理红包发布异常','mines:recover',@mine_menu);
