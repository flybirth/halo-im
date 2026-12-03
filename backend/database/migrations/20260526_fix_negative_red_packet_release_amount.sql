-- Fix historical public credit red packet release amount caused by rounding overflow.

UPDATE `public_red_packet_batches`
SET
  `allocated_amount` = `red_packet_amount`,
  `release_amount` = 0.00000000,
  `updated_at` = NOW()
WHERE `release_amount` < 0;

UPDATE `red_packets`
SET
  `allocated_amount` = `total_amount`,
  `remain_amount` = LEAST(`remain_amount`, `total_amount`),
  `release_amount` = 0.00000000
WHERE `biz_type` = 2
  AND `release_amount` < 0;
