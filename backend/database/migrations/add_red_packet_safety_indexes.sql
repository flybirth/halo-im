ALTER TABLE `red_packet_records`
  ADD UNIQUE KEY `uk_red_packet_user` (`red_packet_id`, `user_id`);
