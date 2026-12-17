FROM alpine:3.22

# Alpine's default CDN host (dl-cdn.alpinelinux.org) sits behind Fastly and is
# unreachable from this network, so the mirror is a build argument.
ARG APK_MIRROR=dl-4.alpinelinux.org

# nginx is the only runtime dependency; the health check uses busybox wget,
# which Alpine already ships.
RUN sed -i "s|dl-cdn.alpinelinux.org|${APK_MIRROR:?APK_MIRROR must not be empty}|g" /etc/apk/repositories \
 && apk add --no-cache nginx \
 && adduser -D -H -u 1001 -s /sbin/nologin files \
 && mkdir -p /srv/files \
 && chown -R files:files /srv/files

# --chmod keeps the config world-readable regardless of the mode it has on the
# build host, since the container does not run as root.
COPY --chmod=0644 nginx.conf /etc/nginx/nginx.conf

EXPOSE 8080

# Unprivileged: nginx cannot bind port 80 itself, so Compose publishes 80 -> 8080.
USER 1001:1001

# -e redirects the error log before nginx.conf is parsed; without it nginx tries
# its compiled-in default, /var/lib/nginx/logs/error.log, which is not writable.
CMD ["nginx", "-g", "daemon off;", "-e", "/dev/stderr"]
