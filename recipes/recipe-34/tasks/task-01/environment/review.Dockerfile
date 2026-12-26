FROM debian:bookworm-slim AS build
WORKDIR /src
COPY report.sh .
RUN chmod 0755 report.sh

FROM debian:latest
WORKDIR /opt/report
RUN apt-get update
RUN apt-get install -y --no-install-recommends jq
COPY --from=build /src/report.sh .
ADD defaults.json .
RUN chmod 0777 defaults.json
USER 0
CMD ./report.sh defaults.json
