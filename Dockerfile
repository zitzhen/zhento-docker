FROM ubuntu:26.04

COPY install-app/ /install-app/
COPY edit-os-release/ edit-os-release/
COPY edit-etc-issue/ edit-etc-issue/

RUN apt-get update && \
    bash /install-app/run.sh

RUN bash  edit-os-release/edit.sh

RUN bash edit-etc-issue/edit-etc-issue.sh
