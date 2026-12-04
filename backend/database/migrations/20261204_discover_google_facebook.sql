SET NAMES utf8mb4;

UPDATE `discover_apps` SET `status` = 0;

UPDATE `discover_apps`
SET
  `name` = 'Google',
  `description` = 'Google',
  `icon_url` = 'https://www.google.com/favicon.ico',
  `target_url` = 'https://www.google.com/',
  `sort` = 10,
  `status` = 1
WHERE `id` = 1;

INSERT INTO `discover_apps` (`name`, `description`, `icon_url`, `target_url`, `sort`, `status`)
SELECT 'Google', 'Google', 'https://www.google.com/favicon.ico', 'https://www.google.com/', 10, 1
WHERE NOT EXISTS (
  SELECT 1 FROM `discover_apps` WHERE `status` = 1
);

UPDATE `discover_ads` SET `status` = 0;

UPDATE `discover_ads`
SET
  `title` = 'Facebook',
  `subtitle` = 'Facebook',
  `badge` = '应用推荐',
  `image_url` = 'https://www.facebook.com/favicon.ico',
  `target_url` = 'https://www.facebook.com/',
  `sort` = 10,
  `status` = 1
WHERE `id` = 1;

INSERT INTO `discover_ads` (`title`, `subtitle`, `badge`, `image_url`, `target_url`, `sort`, `status`)
SELECT 'Facebook', 'Facebook', '应用推荐', 'https://www.facebook.com/favicon.ico', 'https://www.facebook.com/', 10, 1
WHERE NOT EXISTS (
  SELECT 1 FROM `discover_ads` WHERE `status` = 1
);
