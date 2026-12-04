CREATE TABLE IF NOT EXISTS ordinary_packets (
 id CHAR(32) NOT NULL PRIMARY KEY,
 sender_id VARCHAR(100) NOT NULL,
 sender_name VARCHAR(100) NOT NULL,
 group_id VARCHAR(100) NULL,
 recipient_id VARCHAR(100) NULL,
 kind VARCHAR(12) NOT NULL,
 greeting VARCHAR(100) NOT NULL,
 request_id VARCHAR(64) NOT NULL,
 request_hash CHAR(64) NOT NULL,
 portions JSON NOT NULL,
 shares SMALLINT UNSIGNED NOT NULL,
 claimed SMALLINT UNSIGNED NOT NULL DEFAULT 0,
 original DECIMAL(19,2) NOT NULL,
 remaining DECIMAL(19,2) NOT NULL,
 refunded DECIMAL(19,2) NOT NULL DEFAULT 0,
 status VARCHAR(20) NOT NULL,
 refund_reason VARCHAR(16) NULL,
 attempted_at DATETIME(6) NULL,
 last_checked_at DATETIME(6) NULL,
 publish_error VARCHAR(150) NULL,
 expires_at DATETIME(6) NULL,
 published_at DATETIME(6) NULL,
 refunded_at DATETIME(6) NULL,
 created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
 UNIQUE KEY request_once (sender_id,request_id),
 KEY expiry (status,expires_at,id),
 KEY pending_publication (status,created_at,id),
 KEY group_packets (group_id,status,id),
 KEY sender_refunds (sender_id,refund_reason,refunded_at)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS ordinary_packet_claims (
 id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
 packet_id CHAR(32) NOT NULL,
 user_id VARCHAR(100) NOT NULL,
 nickname VARCHAR(100) NOT NULL,
 portion SMALLINT UNSIGNED NOT NULL,
 amount DECIMAL(19,2) NOT NULL,
 created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
 UNIQUE KEY member_once (packet_id,user_id),
 UNIQUE KEY portion_once (packet_id,portion)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS ordinary_packet_dismissed_groups (
 group_id VARCHAR(100) NOT NULL PRIMARY KEY
) ENGINE=InnoDB;
