# Pinned HMI source snapshots

`Dockerfile.hmi` builds this farm's OT-sim executables from the source archives
stored here. Building the HMI does not fetch a `patsec` or `wind-turbine`
application image, clone either repository, or fetch their submodules.

## Source and integrity

`sources.json` records the original repository, full commit ID, download URL,
archive size, SHA-256, and extraction directory for every snapshot.
`SHA256SUMS` is checked before extraction. The archives are the original GitHub
source archives and retain the upstream licenses, copyright notices, and source.

The OT-sim snapshot is commit
`9dc33047ff9fb474e61c8931c7dac7bf98df38ef`, matching the version previously
mirrored for the companion turbine. Its active C++ dependencies keep the
upstream submodule revisions. ASIO, exe4cpp, and ser4cpp are also stored here;
CMake uses these local directories instead of downloading OpenDNP3's declared
`FetchContent` URLs. The legacy JSON-C and SunSpec model submodules are not
needed by the farm build.

Verify the archives from the repository root:

```bash
(cd vendor && sha256sum --strict --check SHA256SUMS)
```

The build copies license notices into
`/usr/share/doc/wind-farm/licenses` in the HMI image. The complete source
snapshots remain available in this repository.

## Other pins and remaining network dependencies

`base-images.json` records the public image index digests used for Debian, Go,
Node, and the official Tailscale binaries. The indexes include Linux amd64 and
arm64. `build/hmi-node-red/package-lock.json` locks the Node-RED runtime,
traditional dashboard, editor themes, ZeroMQ addon, and their npm dependencies
with integrity hashes. The local OT-sim Node-RED package uses that same ZeroMQ
installation. Go dependency versions and checksums come from the vendored
OT-sim `go.mod` and `go.sum`.

The build still needs Docker Hub, public Debian package repositories, the Go
module service, and the npm registry. Debian packages receive the versions
available in Bookworm at build time; a complete Debian snapshot is not pinned.
These builds are not offline or guaranteed byte-for-byte reproducible. They
remove the renamed/private application-image dependency that prevented the
farm from starting, while retaining normal public platform dependencies.

## Updating

Update source archives and their manifest/checksums together, preserve the
licenses, and keep the extraction paths in `build/extract-hmi-sources.sh` in
sync. Resolve replacement image tags to digests before changing the Dockerfile.
For Node packages, update `package.json` and regenerate its lock with npm.
Build both farm images and exercise the HMI and Wireshark before changing the
versions used by the class.

## Maintaining an existing Codespace

Student setup remains automatic: create the farm Codespace on `main` and use
the same lab ports. The first creation compiles the local application images
and can take several minutes; subsequent builds reuse Docker's cache.

For maintenance of an existing checkout, pull the current branch and rebuild:

```sh
git pull --ff-only
docker compose build
docker compose up -d
```

To identify a failed build step without changing the student workflow, build
each service separately:

```sh
docker compose build hmi
docker compose build wireshark
```
