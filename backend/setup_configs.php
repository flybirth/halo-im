<?php
$pdo = new PDO("mysql:host=mysql;dbname=openim;charset=utf8mb4", "root", "CHANGE_ME_OPENIM_SECRET");

$pdo->exec("CREATE TABLE IF NOT EXISTS system_configs (
  id bigint(20) unsigned NOT NULL AUTO_INCREMENT,
  `key` varchar(100) NOT NULL,
  value text,
  remark varchar(255) DEFAULT NULL,
  updated_at datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (id),
  UNIQUE KEY uk_key (`key`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");

$pdo->exec("INSERT IGNORE INTO system_configs (`key`, value, remark) VALUES
  ('site_name', 'OpenIM管理后台', '站点名称'),
  ('max_group_members', '500', '群最大成员数')");

echo "system_configs table created and seeded";
