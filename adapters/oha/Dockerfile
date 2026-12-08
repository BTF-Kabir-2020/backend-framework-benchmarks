FROM alpine:3.20
RUN apk add --no-cache curl ca-certificates
RUN curl -fsSL -o /usr/local/bin/oha \
      https://github.com/hatoo/oha/releases/download/v1.17.0/oha-linux-amd64 \
 && chmod +x /usr/local/bin/oha
ENTRYPOINT ["/usr/local/bin/oha"]
