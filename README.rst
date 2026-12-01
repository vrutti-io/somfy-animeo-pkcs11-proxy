PKCS11 Proxy
============

The shared library forwards PKCS#11 calls to a daemon that loads a token
provider. The Verdin runtime image builds both components from this checkout.
The default container endpoint is a Unix socket in /run/pkcs11. The daemon
also supports explicitly configured TCP, TLS-PSK, and inetd operation.

See USAGE for the client and daemon socket settings and the required host
mounts. SECURITY_REVIEW.rst records the scan results, compatibility changes,
and remaining firmware integration work.

Building and testing
--------------------

Build the ARM64 runtime and local CI environment::

    docker buildx build --platform linux/arm64 --pull --load -t pkcs11-proxy .
    docker build -f Dockerfile.jenkins -t pkcs11-build .

Run the signing regression with a disposable software token::

    docker run --rm --network none -v "$PWD:/src:ro" pkcs11-build sh -ec \
      'cmake -S /src -B /tmp/build && cmake --build /tmp/build && /src/tests/soft-token.sh /tmp/build'

The C build requires CMake 3.16 or newer and OpenSSL 3. The optional legacy
in-process seccomp filter is disabled by default. Use the container engine's
seccomp policy and validate any additional restrictions against the target
hardware provider.
