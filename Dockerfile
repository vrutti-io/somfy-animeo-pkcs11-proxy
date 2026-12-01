ARG BASE_VERSION=4@sha256:b61d4d6e2d55abf9114432381d4fcb71fdb5e2c82fc2fe29b9787e4db19cb767
FROM torizon/debian:${BASE_VERSION} AS build

RUN apt-get update && apt-get install -y --no-install-recommends \
        cmake gcc libc6-dev libseccomp-dev libssl-dev make \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /src
COPY CMakeLists.txt *.c *.h mksyscalls.sh ./
COPY pkcs11/ pkcs11/
RUN cmake -S . -B build -DCMAKE_BUILD_TYPE=RelWithDebInfo \
    && cmake --build build \
    && cmake --install build

FROM torizon/debian:${BASE_VERSION}
RUN apt-get update \
    && SUDO_FORCE_REMOVE=yes apt-get purge -y --auto-remove sudo wget gpg libsqlite3-0 \
    && apt-get upgrade -y --no-install-recommends \
    && apt-get install -y --no-install-recommends libseccomp2 libssl3 \
    && rm -rf /var/lib/apt/lists/*
COPY --from=build /usr/local/bin/pkcs11-daemon /usr/local/bin/
COPY --from=build /usr/local/lib/ /usr/local/lib/
RUN install -d -m 0750 -o torizon -g torizon /run/pkcs11
USER torizon

ENV PKCS11_DAEMON_SOCKET=/run/pkcs11
CMD ["pkcs11-daemon", "/usr/lib/libcryptoauth.so.3"]
