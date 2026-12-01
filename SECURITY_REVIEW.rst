Verdin PKCS#11 security review
=============================

1 December 2026. Source baseline 2032875, dated 22 March 2018. This review
covers the client, daemon, transport, serialization, build and packaging,
and the integration visible at firmware-builder revision 6013db4. Release
approval also requires the board image, installed provider and signed firmware
artifact.

Update: runtime base (1 December 2026)
--------------------------------------

The first board start failed. The host provider /usr/lib/libcryptoauth.so.3
requires GLIBC_2.38, and the torizon/debian:4 (Debian 12) runtime has glibc
2.36, so pkcs11-daemon could not load it. Both Dockerfile stages now use
debian:trixie-slim (Debian 13, glibc 2.41), pinned by digest. Toradex
publishes no Debian 13 container, so the image creates the torizon user
(UID 1000) and the i2cdev group (GID 51) with the Torizon OS IDs. The scan
results under "Scan and release evidence" were taken on the Debian 12 image;
re-run them for this image before release.

Deployment findings
-------------------

High — Reachable signing interface
    The checked-in firmware Compose service binds the daemon to all container
    interfaces and publishes 2345 on all host interfaces. The host-networked
    application connects to loopback. TCP supplies neither client authentication
    nor confidentiality. A reachable peer can request token operations; the
    provider's login state and provisioned key policy determine which succeed.
    This may allow use of a device identity even when the chip prevents key
    extraction. Field reachability depends on device networking and firewalls.
    Switch both containers to the dedicated Unix socket described in USAGE and
    remove the port publication. The new runtime image defaults to that socket.
    The firmware Compose override takes precedence over the image default.

    Interim fix with no application change: run the daemon service with
    ``network_mode: host``, set ``PKCS11_DAEMON_SOCKET=tcp://127.0.0.1:2345``
    and delete the ``ports`` entry. The application keeps connecting to
    tcp://127.0.0.1:2345. Do not rely on publishing ``127.0.0.1:2345:2345``
    from a bridged container: Docker Engine releases before 28.0 allowed
    hosts on the same link to reach ports published on loopback.
    Verify with ``ss -ltnp`` on the board that 2345 listens only on 127.0.0.1.

High — Firmware still builds the 2018 source
    Both firmware Dockerfiles clone SUNET independently. The documented process
    saves and reuses the daemon tar, while the separate application build
    installs its own client library. Changes in this checkout reach neither
    binary through that process. Build both from one reviewed revision,
    record the source and image digest in the firmware release manifest, and
    verify a clean rebuild. Firmware packaging signs the bundle containing
    the tar. Signing authenticates the selected bundle but supplies no record
    of which source was selected before packaging.

    Before switching the firmware to this Dockerfile, confirm on a working
    board: ``docker inspect pkcs11-proxy --format '{{.Config.Cmd}} {{.Config.User}}'``
    (module path and user of the image actually deployed), that /dev/i2c-3 is
    group i2cdev (GID 51, which the image's torizon user belongs to), and
    that uid 1000 can read /etc/cryptoauthlib and /var/lib/cryptoauthlib.
    The new image runs as torizon instead of root; unreadable configuration
    is the most likely cause of a failed first start.

High for shared services — Provider sessions share one trust boundary
    The daemon passes client-supplied session handles to a single loaded
    provider. For example, C_CloseSession calls the provider before it consults
    the connection's session table. The RPC application identifier groups
    connections; it does not authorize individual operations. Each client
    with endpoint access must be trusted with the provider's available token
    operations. Use separate provider instances or enforce operation and
    session ownership before admitting mutually untrusted clients.

Hardware dependency — Support and module location
    The firmware manifest names libcryptoauth.so.3.7.9, a member of the
    Microchip 3.7.x line whose published support ended 30 June 2026. The
    existing firmware Dockerfile expects /usr/lib/host/libcryptoauth.so.3,
    while its Compose mount targets /usr/lib/libcryptoauth.so.3. Check the
    effective paths on a working device. The new image uses the latter path.
    Qualify a supported 3.8.x provider against the provisioned ATECC608B,
    I2C bus, host ABI, UID/GID and Torizon OS release. The driver comes from
    the host and requires a separate inventory and vulnerability scan.
    Reference: https://github.com/MicrochipTech/cryptoauthlib/blob/main/SECURITY.md

Repository fixes and compatibility
----------------------------------

* TLS connections previously overwrote shared SSL/BIO state. Each connection
  now has its own SSL session; callbacks use configuration belonging to their
  SSL context. OpenSSL 3, TLS 1.2 or newer and ephemeral-key AEAD suites for
  TLS 1.2 replace the static CBC suites. Upgrade both TLS peers together.
  Client identity selection uses the actual first PSK entry. Provision a
  distinct random key per authorized client.
* Fixed the mechanism-list over-read, missing fixed-width label validation,
  unchecked response parse errors, a logging format-string defect, and unsafe
  native attribute accesses. Attribute replies respect original output-buffer
  capacities. Parameter validation runs on the daemon before calling the
  provider. RSA-OAEP is disabled because the old serialization copied an
  application pointer across processes. ECDSA stays available.
* Client and daemon enforce a 16 MiB message limit. Temporary request
  allocations share a 16 MiB budget; the threaded daemon caps simultaneous
  connections at 32. Fixed dispatcher error paths that retained its mutex,
  shutdown waiting on the mutex while joining workers, and incomplete I/O
  in inetd mode. Connected clients can still occupy workers; resource limits
  should reflect available board memory and the number of legitimate callers.
* The runtime builds local source in a separate stage, runs as torizon,
  and drops unnecessary administration and build packages from the final image.
  Base images are pinned by digest. Refresh the digest and rebuild with fresh
  package indexes for security releases. Debian 12 has ARM64 LTS coverage
  through June 2028. Toradex maps major tag 4 to Torizon OS 7.
  References: https://www.debian.org/releases/bookworm/ and
  https://developer.toradex.com/torizon/application-development/provided-containers/debian-containers-for-torizon/
* The Jenkins Dockerfile replaces an unavailable SUNET base with a pinned
  Debian build environment. Jobs can invoke CMake, dpkg-buildpackage and
  tests/soft-token.sh as user jenkins. External jobs relying on SUNET-specific
  paths or other tools in that image require migration. The Windows-only
  prebuilt ext/lib/libdl.a is outside the Linux build; its provenance and
  Windows behavior require separate verification if that target is used.

Scan and release evidence
-------------------------

Trivy 0.76.2, vulnerability DB dated 2026-12-01, Linux ARM64. The scanned
runtime image ID is sha256:3f05dec5781339ef62ebeccd14c8cf397bf3d94371e6870fb0ab602b8b5559ec.
Counts are package/advisory matches; the same advisory can appear against
multiple binary packages. No ignore file or severity filter was used.

* Runtime image: 1 critical, 32 high, 110 medium, 97 low, 15 unknown.
  Trivy supplied no Bookworm fixed version for these matches. Removing GnuPG
  and its SQLite dependency eliminated CVE-2025-7458 from this image. The
  remaining critical match is CVE-2023-45853 on zlib1g. Debian explains that
  the affected MiniZip code is excluded from Bookworm's zlib binaries.
  Track the vendor assessment alongside the raw result. The high findings
  still require the release owner's disposition. The 32 high matches cover
  eight distinct advisories in util-linux, gzip, acl, systemd, ncurses and
  Perl packages. Assess their relevance against the installed host provider
  and its dependencies before signing the release.
  Reference: https://security-tracker.debian.org/tracker/CVE-2023-45853
* Jenkins build image: 4 critical, 245 high, 1,120 medium, 994 low and
  793 unknown package/advisory matches. All 11 matches for which the first CI
  scan supplied a patched Bookworm package cleared after upgrading inherited
  packages. The final CI scan supplied zero fixed versions. The four critical
  entries concern GLib, SQLite, libxml2 and zlib. Keep the CI toolchain in
  build infrastructure; technical acceptance of this image is a separate
  decision from acceptance of the device runtime.
* Repository, CI image and runtime image secret scans found zero matches. Repository scanning covers supported
  secrets and configuration rules. Two low-severity Dockerfile findings report
  absent HEALTHCHECK instructions. Jenkins runs build jobs; for the service,
  verify provider-backed signing from the consuming application.
* GCC static analysis and the ARM64 build cover the compiled Linux code.
  Software-token tests passed for discovery, ECDSA signing and verification
  over Unix sockets, loopback TCP and TLS-PSK, and graceful shutdown. The
  original 2018 client passed against the updated daemon on Unix and TCP.
  GCC -fanalyzer produced zero diagnostics in the default Linux build.
  The UBSan-enabled integration test passed concurrent TLS clients and
  rejected an incorrect PSK. Both ARM64 Debian packages built successfully.
  Review follow-up: tests/soft-token.sh now also covers plain TCP, the
  transport used by the current firmware. The original 2018 client against the
  updated daemon and the updated client against the original daemon both
  signed and verified over TCP. The OpenSSL 3 pkcs11 engine (as configured in
  the application image) created a certificate and signed through the proxy.
  ASan/UBSan builds passed all three transports. tests/fuzz-rpc.py sent about
  1,400 malformed RPC frames over three seeds: the updated daemon stayed up
  with zero sanitizer reports, while the original daemon crashed.
  A board release also needs concurrent application handshakes,
  restart/reconnect, provider loading and a signature verified with the real
  device certificate. Test using the release firmware and board configuration.
  Verify that no device network interface publishes the proxy port.


Local evidence files are under build/security-review. runtime-scan.json and
ci-image-scan.json contain every advisory and version; repo-final.json records
configuration and secret checks. runtime-sbom.cdx.json is the CycloneDX runtime
inventory. The host-mounted provider must be inventoried separately. Re-run
the scans with current databases when promoting a release.
