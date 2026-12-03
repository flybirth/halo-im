INSERT INTO `system_configs` (`key`, `value`, `remark`)
SELECT 'client_update_version', '', '客户端更新版本号。高于已安装版本且打开强制更新时，苹果和安卓都必须更新'
WHERE NOT EXISTS (SELECT 1 FROM `system_configs` WHERE `key` = 'client_update_version');

INSERT INTO `system_configs` (`key`, `value`, `remark`)
SELECT 'client_update_force', 'false', '客户端强制更新。true 时低于版本号的安装包不能继续使用'
WHERE NOT EXISTS (SELECT 1 FROM `system_configs` WHERE `key` = 'client_update_force');

INSERT INTO `system_configs` (`key`, `value`, `remark`)
SELECT 'client_update_prompt', 'false', '客户端提示更新。true 时有新版本弹出，可以稍后再说'
WHERE NOT EXISTS (SELECT 1 FROM `system_configs` WHERE `key` = 'client_update_prompt');
