START TRANSACTION;

UPDATE `system_configs`
SET `value` = REPLACE(
  `value`,
  'https://im.herbalcourtyard.buzz',
  'https://app.linkx.buzz'
)
WHERE `value` LIKE '%https://im.herbalcourtyard.buzz%';

UPDATE `discover_ads`
SET `image_url` = REPLACE(
  `image_url`,
  'https://im.herbalcourtyard.buzz',
  'https://app.linkx.buzz'
)
WHERE `image_url` LIKE 'https://im.herbalcourtyard.buzz/%';

UPDATE `users`
SET `avatar` = REPLACE(
  `avatar`,
  'https://im.herbalcourtyard.buzz',
  'https://app.linkx.buzz'
)
WHERE `avatar` LIKE 'https://im.herbalcourtyard.buzz/%';

UPDATE `groups`
SET `avatar` = REPLACE(
  `avatar`,
  'https://im.herbalcourtyard.buzz',
  'https://app.linkx.buzz'
)
WHERE `avatar` LIKE 'https://im.herbalcourtyard.buzz/%';

UPDATE `third_sync_tasks`
SET `avatar` = REPLACE(
  `avatar`,
  'https://im.herbalcourtyard.buzz',
  'https://app.linkx.buzz'
)
WHERE `avatar` LIKE 'https://im.herbalcourtyard.buzz/%';

COMMIT;
