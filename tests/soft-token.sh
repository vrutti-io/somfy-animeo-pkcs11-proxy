#!/bin/sh
# Run against the daemon and client library in a CMake build directory.
set -eu
build=$(cd "${1:?expected CMake build directory}" && pwd)
work=$(mktemp -d)
pid=
cleanup() {
    if [ -n "$pid" ]; then kill "$pid" 2>/dev/null || true; wait "$pid" || true; fi
    rm -rf "$work"
}
trap cleanup EXIT
umask 077
mkdir "$work/tokens"
export SOFTHSM2_CONF="$work/softhsm.conf"
printf 'directories.tokendir = %s/tokens\n' "$work" > "$SOFTHSM2_CONF"
pin=$(openssl rand -hex 8)
softhsm2-util --init-token --free --label review --pin "$pin" --so-pin "$(openssl rand -hex 8)"
provider=${SOFTHSM2_MODULE:-/usr/lib/softhsm/libsofthsm2.so}
pkcs11-tool --module "$provider" --token-label review --login --pin "$pin" \
    --keypairgen --key-type EC:prime256v1 --id 01
openssl rand 32 > "$work/digest"
export PKCS11_PROXY_TLS_PSK_FILE="$work/key"
printf 'review:%s\n' "$(openssl rand -hex 32)" > "$work/key"
for mode in unix tcp tls; do
    if [ "$mode" = unix ]; then
        export PKCS11_DAEMON_SOCKET="$work" PKCS11_PROXY_SOCKET="$work/socket"
    elif [ "$mode" = tcp ]; then
        # Current Verdin firmware transport: plain TCP on loopback.
        port=${TEST_PORT:-2345}
        export PKCS11_DAEMON_SOCKET="tcp://127.0.0.1:$port" PKCS11_PROXY_SOCKET="tcp://127.0.0.1:$port"
    else
        port=${TEST_PORT:-2345}
        export PKCS11_DAEMON_SOCKET="tls://127.0.0.1:$port" PKCS11_PROXY_SOCKET="tls://127.0.0.1:$port"
    fi
    "$build/pkcs11-daemon" "$provider" &
    pid=$!
    ready=0
    for attempt in 1 2 3 4 5; do
        kill -0 "$pid"
        if pkcs11-tool --module "$build/libpkcs11-proxy.so" --list-slots > "$work/slots" 2>/dev/null && grep -q review "$work/slots"; then
            ready=1
            break
        fi
        sleep 1
    done
    test "$ready" = 1
    pkcs11-tool --module "$build/libpkcs11-proxy.so" --token-label review --login --pin "$pin" \
        --id 01 --sign --mechanism ECDSA --input-file "$work/digest" --output-file "$work/sig"
    pkcs11-tool --module "$build/libpkcs11-proxy.so" --token-label review \
        --id 01 --verify --mechanism ECDSA --input-file "$work/digest" --signature-file "$work/sig"
    if [ "$mode" = tls ]; then
        # Each worker must negotiate and use its own TLS session.
        clients=""
        for client in 1 2 3 4; do
            pkcs11-tool --module "$build/libpkcs11-proxy.so" --list-slots > "$work/slots.$client" &
            clients="$clients $!"
        done
        for client_pid in $clients; do wait "$client_pid"; done
        for client in 1 2 3 4; do grep -q review "$work/slots.$client"; done
        printf 'review:%s\n' "$(openssl rand -hex 32)" > "$work/wrong-key"
        if PKCS11_PROXY_TLS_PSK_FILE="$work/wrong-key" pkcs11-tool --module "$build/libpkcs11-proxy.so" --list-slots > "$work/rejected" 2>&1 && grep -q review "$work/rejected"; then
            echo 'Daemon accepted an incorrect PSK' >&2
            exit 1
        fi
    fi
    kill "$pid"
    wait "$pid"
    pid=
done
