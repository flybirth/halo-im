#!/bin/sh

set -u

poll_seconds="${MEETING_EXPIRY_POLL_SECONDS:-15}"
case "$poll_seconds" in
  ''|*[!0-9]*) poll_seconds=15 ;;
esac
if [ "$poll_seconds" -lt 5 ]; then
  poll_seconds=5
fi

mkdir -p /var/www/html/runtime
chown -R www-data:www-data /var/www/html/runtime
export MEETING_EXPIRY_POLL_SECONDS="$poll_seconds"

exec su -s /bin/sh www-data -c '
  cd /var/www/html
  while true; do
    php think meeting:expire
    sleep "$MEETING_EXPIRY_POLL_SECONDS"
  done
'
