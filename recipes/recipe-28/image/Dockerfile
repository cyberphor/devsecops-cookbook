FROM ghcr.io/kagent-dev/kagent/codex-harness:1.0.1 AS harness
USER root
RUN apk add --no-cache helm jq yq-go

FROM scratch
COPY --from=harness / /
USER 65532:65532
WORKDIR /data
EXPOSE 80 8081
ENTRYPOINT ["/usr/local/bin/kagent-codex"]
