FROM alpine:3.20 AS builder

WORKDIR /src
COPY index.html default.conf ./

FROM nginxinc/nginx-unprivileged:alpine AS runtime

COPY --from=builder --chown=101:101 /src/default.conf /etc/nginx/conf.d/default.conf
COPY --from=builder --chown=101:101 /src/index.html /usr/share/nginx/html/index.html

USER 101

EXPOSE 8080
