ARG BASE_IMAGE=linuxmintd/mint22.3-amd64
FROM ${BASE_IMAGE}
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update \
 && apt-get install -y --no-install-recommends shellcheck stow sudo curl git jq unzip ca-certificates psmisc parallel bsdextrautils \
 && rm -rf /var/lib/apt/lists/*
RUN useradd -m -s /bin/bash tester \
 && echo 'tester ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/tester \
 && chmod 440 /etc/sudoers.d/tester
RUN mkdir /work && chown tester /work
USER tester
WORKDIR /home/tester
