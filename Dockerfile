FROM alpine:3.25@sha256:deacde40308b959536d03736c06b3d40e090189155a25fe244ec5c606cf9dc2e

ARG VERSION="dev"
ENV IMAGE_VERSION=$VERSION

LABEL org.opencontainers.image.title="jschnabel/nginx" \
      org.opencontainers.image.description="Lightweight Nginx container" \
      org.opencontainers.image.url="https://joshua-schnabel.de" \
      org.opencontainers.image.source="https://github.com/joshua-schnabel/docker-nginx-ng" \
      org.opencontainers.image.vendor="Joshua Schnabel" \
      org.opencontainers.image.licenses="Apache-2.0" \
      org.opencontainers.image.version=$VERSION

# acme.sh comes from Alpine as well: a signed package of a known version. Only its
# webroot mode is used, so its DNS, deploy and notify plugins are removed.
RUN set -eux; \
    apk --no-cache add \
      bash openssl curl acme.sh logrotate \
      nginx nginx-mod-http-lua nginx-mod-http-headers-more nginx-mod-stream nginx-mod-mail nginx-mod-http-dav-ext; \
    rm -rf /usr/share/acme.sh/dnsapi /usr/share/acme.sh/deploy /usr/share/acme.sh/notify; \
    rm -f /etc/logrotate.d/*; \
    # www-data with UID/GID 1001 and without login
    deluser www-data 2>/dev/null || true; \
    delgroup www-data 2>/dev/null || true; \
    addgroup -S -g 1001 www-data; \
    adduser -D -S -H -G www-data -u 1001 -h /application/tmp -s /bin/false www-data; \
    # nginx opens its compiled-in log path before it reads nginx.conf
    mkdir -p /var/lib/nginx/logs; \
    chown -R www-data:www-data /var/lib/nginx

COPY --chown=root:root ./nginx /etc/nginx/
COPY --chown=root:root --chmod=644 ./logrotate/logrotate-nginx.conf /etc/logrotate.d/nginx
COPY --chown=root:root --chmod=644 ./logrotate/logrotate.conf /etc/logrotate.conf
COPY --chown=www-data:www-data --chmod=770 ./application /application/

RUN set -eux; \
    find /application -type f -name ".gitkeep" -delete; \
    mkdir -p /application/data; \
    chown www-data:www-data /application /application/data

EXPOSE 8080/tcp
EXPOSE 8443/tcp

HEALTHCHECK --interval=30s --timeout=2s --start-period=20s --retries=3 CMD ["curl", "-fsS", "-o", "/dev/null", "http://127.0.0.1:4444/health"]

STOPSIGNAL SIGTERM
WORKDIR /application
VOLUME ["/application/data/"]
ENV HOME=/application/tmp TMPDIR=/application/tmp
USER www-data
ENTRYPOINT ["/application/entrypoint.sh"]
CMD ["nginx", "-g", "daemon off;"]
