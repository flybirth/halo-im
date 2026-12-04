FROM php:8.2-fpm

WORKDIR /var/www/html

ARG PHPREDIS_VERSION=6.3.0
ARG PHPREDIS_SHA256=cb8f81df1a275599e4f8ddcfec7e1f65ed1953e6f5673649149fd680ebff4cad

# 安装系统依赖和 PHP 扩展
RUN apt-get update && apt-get install -y \
    libzip-dev zip unzip libicu-dev nginx \
    && curl -fsSL "https://github.com/phpredis/phpredis/archive/refs/tags/${PHPREDIS_VERSION}.tar.gz" -o /tmp/phpredis.tar.gz \
    && echo "${PHPREDIS_SHA256}  /tmp/phpredis.tar.gz" | sha256sum -c - \
    && mkdir -p /usr/src/php/ext/redis \
    && tar -xzf /tmp/phpredis.tar.gz --strip-components=1 -C /usr/src/php/ext/redis \
    && docker-php-ext-install -j"$(nproc)" pdo_mysql zip redis \
    && rm -f /tmp/phpredis.tar.gz \
    && apt-get clean && rm -rf /var/lib/apt/lists/*

# 安装 composer
RUN curl -sS https://getcomposer.org/installer | php -- --install-dir=/usr/local/bin --filename=composer

# 复制项目文件
COPY . .

# 安装依赖
RUN composer install --no-dev --optimize-autoloader --no-interaction

COPY docker/nginx-site.conf /etc/nginx/sites-available/default
COPY docker/php-fpm-pool.conf /usr/local/etc/php-fpm.d/zz-openim.conf

EXPOSE 8080

CMD ["sh", "-c", "mkdir -p runtime public/uploads && chown -R www-data:www-data runtime public/uploads && php-fpm -D && exec nginx -g 'daemon off;'"]
