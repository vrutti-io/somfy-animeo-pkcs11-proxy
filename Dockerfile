# The daemon loads the board's own provider (/usr/lib/libcryptoauth.so.3, mounted
# from the Torizon OS 7 host), so the image's glibc must be at least as new as the
# host's: the provider needs GLIBC_2.38, and torizon/debian:4 (Debian 12) has 2.36.
# Debian 13 (trixie) has 2.41. Pinned by multi-arch index digest.
ARG BASE_IMAGE=debian:trixie-slim@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0
FROM ${BASE_IMAGE} AS build

RUN apt-get update && apt-get install -y --no-install-recommends \
        cmake gcc libc6-dev libseccomp-dev libssl-dev make \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /src
COPY CMakeLists.txt *.c *.h mksyscalls.sh ./
COPY pkcs11/ pkcs11/
RUN cmake -S . -B build -DCMAKE_BUILD_TYPE=RelWithDebInfo \
    && cmake --build build \
    && cmake --install build

FROM ${BASE_IMAGE}
RUN apt-get update \
    && apt-get upgrade -y --no-install-recommends \
    && apt-get install -y --no-install-recommends libseccomp2 libssl3t64 \
    && rm -rf /var/lib/apt/lists/*
# Same user and I2C group IDs as Torizon OS (torizon = 1000, i2cdev = 51), which own
# /dev/i2c-3 and the provider configuration on the board.
RUN groupadd --gid 51 i2cdev \
    && useradd --uid 1000 --user-group --groups i2cdev --no-create-home \
        --shell /usr/sbin/nologin torizon
COPY --from=build /usr/local/bin/pkcs11-daemon /usr/local/bin/
COPY --from=build /usr/local/lib/ /usr/local/lib/
RUN ldconfig && install -d -m 0750 -o torizon -g torizon /run/pkcs11
USER torizon

ENV PKCS11_DAEMON_SOCKET=/run/pkcs11
CMD ["pkcs11-daemon", "/usr/lib/libcryptoauth.so.3"]
