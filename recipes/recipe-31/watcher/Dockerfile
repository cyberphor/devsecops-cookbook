FROM ghcr.io/defenseunicorns/pepr/controller:v2.0.0
COPY kagent /usr/local/bin/kagent
ENV HOME=/tmp
ENTRYPOINT ["/usr/bin/node","/app/events.js"]
