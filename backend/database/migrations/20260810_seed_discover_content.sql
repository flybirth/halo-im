SET NAMES utf8mb4;

-- Keep the three enabled slots deterministic: Herbal Courtyard first,
-- followed by the LINKX ecosystem story and the account-safety guide.
UPDATE `discover_ads`
SET
  `title` = 'LINKX 生态服务中心正式开放',
  `subtitle` = '消息、社群、资产与服务入口汇聚到一个更清晰的移动工作台。',
  `badge` = '生态进展',
  `image_url` = 'https://app.linkx.buzz/static/images/discover/ad-linkx-ecosystem.jpg',
  `sort` = 20,
  `status` = 1
WHERE `target_url` = 'linkx://article/ecosystem-2026';

INSERT INTO `discover_ads`
  (`title`, `subtitle`, `badge`, `image_url`, `target_url`, `sort`, `status`)
SELECT
  '药草小院',
  '种植有道，收获健康。进入药草小院开启你的经营旅程。',
  '生态应用',
  'https://app.linkx.buzz/static/images/discover/ad-herbal-courtyard.jpg',
  'https://herbalcourtyard.buzz/',
  10,
  1
WHERE NOT EXISTS (
  SELECT 1 FROM `discover_ads` WHERE `target_url` = 'https://herbalcourtyard.buzz/'
);

UPDATE `discover_ads`
SET
  `title` = '药草小院',
  `subtitle` = '种植有道，收获健康。进入药草小院开启你的经营旅程。',
  `badge` = '生态应用',
  `image_url` = 'https://app.linkx.buzz/static/images/discover/ad-herbal-courtyard.jpg',
  `sort` = 10,
  `status` = 1
WHERE `target_url` = 'https://herbalcourtyard.buzz/';

INSERT INTO `discover_ads`
  (`title`, `subtitle`, `badge`, `image_url`, `target_url`, `sort`, `status`)
SELECT
  '账户安全指南',
  '保护验证码、密码与私密信息，建立更稳妥的账户使用习惯。',
  '安全提醒',
  'https://app.linkx.buzz/static/images/discover/ad-account-security.jpg',
  'linkx://article/security-guide',
  30,
  1
WHERE NOT EXISTS (
  SELECT 1 FROM `discover_ads` WHERE `target_url` = 'linkx://article/security-guide'
);

UPDATE `discover_ads`
SET
  `title` = '账户安全指南',
  `subtitle` = '保护验证码、密码与私密信息，建立更稳妥的账户使用习惯。',
  `badge` = '安全提醒',
  `image_url` = 'https://app.linkx.buzz/static/images/discover/ad-account-security.jpg',
  `sort` = 30,
  `status` = 1
WHERE `target_url` = 'linkx://article/security-guide';

INSERT INTO `discover_apps`
  (`name`, `description`, `icon_url`, `target_url`, `sort`, `status`)
SELECT
  '药草小院',
  '种植经营与健康生态应用',
  'https://herbalcourtyard.buzz/favicon.svg',
  'https://herbalcourtyard.buzz/',
  10,
  1
WHERE NOT EXISTS (
  SELECT 1 FROM `discover_apps` WHERE `target_url` = 'https://herbalcourtyard.buzz/'
);

UPDATE `discover_apps`
SET
  `name` = '药草小院',
  `description` = '种植经营与健康生态应用',
  `icon_url` = 'https://herbalcourtyard.buzz/favicon.svg',
  `sort` = 10,
  `status` = 1
WHERE `target_url` = 'https://herbalcourtyard.buzz/';
