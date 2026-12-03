#!/bin/sh

set -u

poll_seconds="${DISCOVER_NEWS_POLL_SECONDS:-86400}"
case "$poll_seconds" in
  ''|*[!0-9]*) poll_seconds=86400 ;;
esac
if [ "$poll_seconds" -lt 60 ]; then
  poll_seconds=60
fi

mkdir -p /var/www/html/runtime
chown -R www-data:www-data /var/www/html/runtime
export DISCOVER_NEWS_POLL_SECONDS="$poll_seconds"

exec su -s /bin/sh www-data -c '
  cd /var/www/html
  while true; do
    php think discover:sync-news
    sleep "$DISCOVER_NEWS_POLL_SECONDS"
  done
'
