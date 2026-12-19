ARG BASE_IMAGE=linuxmintd/mint22.3-amd64
FROM ${BASE_IMAGE}
ENV DEBIAN_FRONTEND=noninteractive
# Only two kinds of package belong here (tests/unit/testimage.bats checks it):
#  - on a stock Linux Mint 22 Cinnamon install but missing from the minimal base image:
#    sudo curl unzip ca-certificates psmisc bsdextrautils
#  - needed by the test harness itself, and removed again by tests/integration/mint-baseline.sh
#    before any real install (stock Mint has none of them): shellcheck (lint), parallel
#    (bats --jobs), jq and git (unit tests run the real programs).
# Never add a tool the installer itself uses: it would hide a missing install step (stow did).
RUN apt-get update \
 && apt-get install -y --no-install-recommends shellcheck sudo curl git jq unzip ca-certificates psmisc parallel bsdextrautils \
 && rm -rf /var/lib/apt/lists/*
RUN useradd -m -s /bin/bash tester \
 && echo 'tester ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/tester \
 && chmod 440 /etc/sudoers.d/tester
RUN mkdir /work && chown tester /work
USER tester
WORKDIR /home/tester
