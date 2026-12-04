#!/bin/sh

set -u
poll_seconds="${CALL_EXPIRY_POLL_SECONDS:-5}"
case "$poll_seconds" in ''|*[!0-9]*) poll_seconds=5 ;; esac
if [ "$poll_seconds" -lt 1 ] || [ "$poll_seconds" -gt 30 ]; then poll_seconds=5; fi

mkdir -p /var/www/html/runtime
chown -R www-data:www-data /var/www/html/runtime
export CALL_EXPIRY_POLL_SECONDS="$poll_seconds"

exec su -s /bin/sh www-data -c '
  cd /var/www/html
  while true; do
    php think call:expire
    sleep "$CALL_EXPIRY_POLL_SECONDS"
  done
'
