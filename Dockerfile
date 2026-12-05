FROM ubuntu:26.04

COPY install-app/ /install-app/

RUN apt-get update && \
    bash /install-app/run.sh