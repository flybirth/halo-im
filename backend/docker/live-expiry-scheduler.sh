#!/bin/sh
set -u
cd /var/www/html || exit 1
while true; do
    php think live:expire
    php think live:reservations
    sleep 30
done
