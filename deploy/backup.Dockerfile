FROM rclone/rclone:1.71 AS rclone

FROM postgres:17-alpine
RUN apk add --no-cache age
COPY --from=rclone /usr/local/bin/rclone /usr/local/bin/rclone
COPY deploy/kopje.sh /usr/local/bin/kopje
RUN sed -i 's/\r$//' /usr/local/bin/kopje && chmod +x /usr/local/bin/kopje
ENTRYPOINT []
CMD ["kopje"]
