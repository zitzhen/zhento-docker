FROM ubuntu:26.04

COPY add-zgs-source/ add-zgs-source/
COPY install-app/ /install-app/
COPY edit-os-release/ edit-os-release/
COPY edit-etc-issue/ edit-etc-issue/

# Register ZGS (https://apt.zitzhen.cn) as a default software source first, so
# the applications below can be installed from it.
RUN bash add-zgs-source/add-zgs-source.sh

RUN apt-get update && \
    bash /install-app/run.sh

RUN bash  edit-os-release/edit.sh

RUN bash edit-etc-issue/edit-etc-issue.sh
