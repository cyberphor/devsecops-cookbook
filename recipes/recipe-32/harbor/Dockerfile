FROM debian:trixie-slim
ENV PATH="/opt/harbor/bin:${PATH}"
RUN apt-get update && \
    apt-get install -y --no-install-recommends 'ca-certificates=20250419*' 'python3-venv=3.13.*' && \
    rm -rf /var/lib/apt/lists/* && \
    python3 -m venv /opt/harbor && \
    pip install --no-cache-dir 'harbor==0.31.0' 'kubernetes==37.0.3' && \
    useradd --create-home --uid 1000 harbor
COPY harbor.yaml adapter.py /opt/benchmark/
RUN ln -s inputs/task /opt/benchmark/task && ln -s inputs/skills /opt/benchmark/skills
USER 1000
WORKDIR /home/harbor
