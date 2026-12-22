FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates curl git unzip diffutils && \
    rm -rf /var/lib/apt/lists/* && \
    useradd --create-home --uid 1000 agent && \
    mkdir -p /app /logs /solution /tests /runtime /artifacts && \
    chown agent:agent /app /logs /solution /tests /runtime /artifacts
USER agent
WORKDIR /app
RUN printf '%s\n' 'INFO start' 'ERROR timeout' 'WARN retry' 'ERROR timeout' > events.log
