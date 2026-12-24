FROM debian:trixie-slim
ENV PATH="/opt/harbor/bin:${PATH}"
RUN apt-get update && \
    apt-get install -y --no-install-recommends 'ca-certificates=20250419*' 'python3-venv=3.13.*' && \
    rm -rf /var/lib/apt/lists/* && \
    python3 -m venv /opt/harbor && \
    pip install --no-cache-dir 'harbor==0.31.0' 'kubernetes==37.0.3' && \
    useradd --create-home --uid 1000 harbor
COPY harbor/harbor.yaml harbor/nonroot_ack.py /opt/benchmark/
COPY task/task.toml task/instruction.md /opt/benchmark/task/
COPY environment/Dockerfile /opt/benchmark/task/environment/
COPY --chmod=0555 task/solution/solve.sh /opt/benchmark/task/solution/
COPY --chmod=0555 task/tests/test.sh /opt/benchmark/task/tests/
COPY skills/count-errors/SKILL.md /opt/benchmark/skills/count-errors/
RUN chmod -R a=rX /opt/benchmark
USER 1000
WORKDIR /home/harbor
