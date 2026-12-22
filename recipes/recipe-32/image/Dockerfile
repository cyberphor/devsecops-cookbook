FROM python:3.12-slim-bookworm
RUN useradd --create-home --uid 1000 harbor && \
    pip install --no-cache-dir 'harbor==0.31.0' 'kubernetes>=32.0.0'
USER harbor
WORKDIR /home/harbor
