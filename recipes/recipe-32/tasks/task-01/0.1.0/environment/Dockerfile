FROM debian:bookworm-slim AS codex
ADD --checksum=sha256:237ce4730665925c4d49d870daf3a26605a24fdc60987abc939c47085ab44571 \
    https://registry.npmjs.org/@openai/codex/-/codex-0.180.0-linux-x64.tgz /tmp/codex.tgz
RUN tar -xzf /tmp/codex.tgz -C /usr/local/bin --strip-components=4 \
      package/vendor/x86_64-unknown-linux-musl/bin/codex \
      package/vendor/x86_64-unknown-linux-musl/codex-path/rg

FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates curl git unzip diffutils && \
    rm -rf /var/lib/apt/lists/* && \
    useradd --create-home --uid 1000 agent && \
    mkdir -p /app /logs /solution /tests /runtime /artifacts && \
    chown agent:agent /app /logs /solution /tests /runtime /artifacts
COPY --from=codex /usr/local/bin/ /usr/local/bin/
RUN install -d -m 0700 -o agent -g agent /installed-agent
USER 1000
WORKDIR /app
RUN codex --version && rg --version && \
    printf '%s\n' 'INFO start' 'ERROR timeout' 'WARN retry' 'ERROR timeout' > events.log
