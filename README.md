# PHP — Arch Linux ARM (aarch64)

PHP packaged for Arch Linux ARM (aarch64), split following the upstream
Arch/ALARM package structure. Cross-compile on an x86_64 Arch/Artix host
or build natively on the device. The binaries demand only the glibc
version nodes current ALARM provides, so they install on any ALARM
aarch64 device.

`./build-php.sh --help` lists all commands.

## Building

### Cross-build (x86_64 host)

    sudo pacman -S aarch64-linux-gnu-gcc aarch64-linux-gnu-glibc \
        aarch64-linux-gnu-binutils qemu-user-static

(on Artix the static emulator package is `qemu-arm-static`; both provide
`qemu-aarch64-static`.)

    ./build-php.sh sysroot    # build the cross sysroot (see below)
    ./build-php.sh pkg        # cross-build → five *.pkg.tar.zst here
    ./build-php.sh deploy     # copy to the device, pacman -U

    BOARD=root@192.168.69.144 ./build-php.sh deploy   # example

### Native build (on the device)

    ./build-php.sh native     # = makepkg without CROSS_COMPILE

## The sysroot

The cross toolchain needs a sysroot: the device's `/usr/lib`,
`/usr/include` and friends. `build-php.sh sysroot` builds one from current
ALARM mirror packages (download + unpack into `$SYSROOT`) — no device
needed, and reproducible. `build-php.sh sysroot board` instead mirrors the
device's actual filesystem for an exact version match (needs `BOARD=` and
ssh key auth). `build-php.sh deps` prints which packages the device should
have for the mirror path.

## glibc version nodes

Shipped binaries must not demand a glibc version node newer than the
device's. ALARM ships glibc 2.43; cross-toolchains often ship newer (2.44),
and linking against that produces binaries the device rejects:

    php: /usr/lib/libm.so.6: version `GLIBC_2.44' not found (required by php)

Cause: ALARM's `libc.so`/`libm.so` are GNU ld scripts whose GROUP members
are absolute `/usr/lib` paths. The cross linker resolves them literally on
the host, finds the x86_64 libs, skips them, and falls back to the
toolchain's glibc — `--sysroot` does not help (the linker does not prefix
ld-script member paths).

The PKGBUILD handles this: it rewrites the sysroot's ld-script members to
sysroot-absolute paths so `-lc`/`-lm` bind the device's glibc, guards that
the sysroot contains the device's glibc, and after the build fails if any
binary demands a node above the sysroot's. Refreshing the sysroot needs no
extra steps — the rewrite reruns on every build.

## Knobs

| Variable | Meaning | Default |
|---|---|---|
| `BOARD` / `BOARD_PORT` | device ssh target/port (`~/.ssh/config` Host entries also work) | unset / 22 |
| `CROSS_COMPILE` | toolchain prefix; setting it enables cross mode | unset (native) |
| `SYSROOT` | target sysroot | `/usr/$CHOST` |
| `PHP_VERSION` | version to build; the default version's tarball + signature is tracked in git (sha256 pinned), other versions are downloaded from php.net, GPG-verified, sha256 not pinned | the PKGBUILD's default |
| `DB_DRIVER` | `mysql` / `pgsql` / `sqlite` | `mysql` |
| `ALARM_MIRROR` | ALARM repo base URL for the package-based sysroot | `http://mi.us.mirror.archlinuxarm.org/aarch64` |
| `PKG_CACHE` | sysroot download cache | `.pkgcache` in this directory |
| `FPM_USER` / `FPM_GROUP` | php-fpm pool user/group | `http` / `http` |

## CI

`.github/workflows/build.yml` — triggered by a tag push (`v*`) or
workflow_dispatch (enter version + DB driver). Builds in an
`archlinux:base-devel` container as a non-root user, re-verifies the glibc
cap, smoke-tests the binaries under `qemu-aarch64-static` (`php -v`,
`php-fpm -t`, `phar.phar`, all shared modules), then uploads the five
packages as a workflow artifact and publishes them to the GitHub release
`v<version>` via ghr — release assets are anonymously downloadable (the
artifact requires login).

## Repository layout

| File | Purpose |
|---|---|
| `PKGBUILD` | split-package build (cross + native modes) |
| `build-php.sh` | orchestrator: `sysroot`, `deps`, `pkg`, `native`, `deploy`, `all` |
| `php-fpm.patch` | upstream Arch patch: fpm unix-socket listen, syslog error_log, pid path |
| `php.ini.patch` | production ini: `extension_dir` + curl/zip enabled |
| `php-fpm.tmpfiles` | tmpfiles.d entry for `/run/php-fpm` |
| `php-<version>.tar.xz{,.asc}` | release tarball + GPG signature for the default `PHP_VERSION` |
| `keys/pgp/` | php.net release signing keys (both keys php.net rotates between; imported by CI for `.asc` verification) |
| `.github/workflows/build.yml` | CI: parameterized cross-build on ubuntu-latest (Arch container) |
| `src/`, `pkg/`, `*.pkg.tar.zst`, `*.log` | build outputs (gitignored) |