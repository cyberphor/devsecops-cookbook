FROM ubuntu:24.04
WORKDIR /app
RUN apt-get update &&\
    apt-get install -y openssh-client &&\
    rm -rf /var/lib/apt/lists/*
