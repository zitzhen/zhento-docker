FROM ubuntu:26.04

COPY install-app/ /install-app/
COPY edit-os-release/ edit-os-release/

RUN apt-get update && \
    bash /install-app/run.sh

RUN bash  edit-os-release/edit.sh
