# PHP — Arch Linux ARM (aarch64)

Arch Linux ARM (ALARM) packaging of PHP for any aarch64 device. Ships the
CLI, PHP-FPM and split extension packages following the upstream
Arch/ALARM package structure. Nothing here is tied to a particular web
server (Apache, nginx, …) or application (Nextcloud, …) — the shipped
module set is listed below. They can be cross-compiled on an x86_64
Arch/Artix host and installed on the device with `pacman`, or built
natively on the device itself. The binaries demand only the glibc version
nodes current ALARM provides (2.43), so they run on any ALARM aarch64
device.

## Packages

| Package | Contents |
|---|---|
| `php` | CLI (`/usr/bin/php`), `phar.phar`, `php-config`, `phpize`, headers + build environment, production `php.ini` (`extension_dir` set, curl+zip enabled), 19 shared modules, man pages |
| `php-fpm` | `/usr/bin/php-fpm`, systemd unit (`Type=notify`, unix socket `/run/php-fpm/php-fpm.sock`, `error_log = syslog`), tmpfiles.d for `/run/php-fpm`, status page, man page |
| `php-gd` | `gd.so` (links external libgd, like upstream) |
| `php-sqlite` | `sqlite3.so` + `pdo_sqlite.so` |
| `php-sodium` | `sodium.so` |

The `php` package ships 19 shared modules: bcmath, bz2, calendar, curl,
exif, ftp, gettext, gmp, iconv, intl, mysqli, pdo_mysql, shmop, soap,
sockets, sysvmsg, sysvsem, sysvshm, zip. Statically linked core: pcntl,
mbstring, openssl, argon2 (password hashing), zlib, readline, PDO,
mysqlnd, Phar, posix, OPcache — 23 shared modules in total.

ALARM's `php` package ships 22 modules; the three extras (`dba`, `ffi`,
`ldap`) are deliberately not built — they are not needed for typical web
workloads and would add gdbm/libffi/openldap dependencies.

Runtime deps of `php`: `openssl libxml2 curl libzip pcre2 oniguruma argon2
icu zlib bzip2 gmp readline gcc-libs` (+ `postgresql-libs` when built with
`DB_DRIVER=pgsql`). PCRE2 and libgd are linked externally (like upstream),
so the board needs `pcre2` and `gd` installed.

## Quick start

### Cross-build (recommended — compiles on the x86_64 host)

Prerequisites on the host:

    sudo pacman -S aarch64-linux-gnu-gcc aarch64-linux-gnu-glibc \
        aarch64-linux-gnu-binutils qemu-user-static

(Arch names the static-emulator package `qemu-user-static`; on Artix it is
`qemu-arm-static` — both provide `qemu-aarch64-static`.)

1. Construct the cross sysroot — by default from ALARM mirror packages
   (no board needed, reproducible):

       ./build-php.sh sysroot

   Or mirror the board's actual filesystem (exact version match; needs
   `BOARD=` and ssh key auth):

       BOARD=root@192.168.69.144 ./build-php.sh sysroot board

   `./build-php.sh deps` prints which packages the board should have
   installed first (board-mirror path). The sysroot **must** contain the
   board's glibc (`libc.so.6`, `ld-linux-aarch64.so.1`) — see "glibc
   version nodes". The package-based sysroot pulls the current ALARM glibc,
   which matches the board's.

2. Build (full build ≈ 10–15 min on 16 cores):

       ./build-php.sh pkg        # = CROSS_COMPILE=aarch64-linux-gnu- makepkg -f

   Produces five `*.pkg.tar.zst` files in this directory.

   To build a different version:

       PHP_VERSION=<X.Y.Z> ./build-php.sh pkg

   makepkg downloads that tarball from php.net (only the default
   version's pair is tracked in git); the `.asc` is still GPG-verified
   via `keys/pgp/`, but a non-default tarball's sha256 is not pinned.
   The shipped patches target the default version's sources; another
   series may need them adjusted.

3. Deploy to the board:

       BOARD=root@192.168.69.144 ./build-php.sh deploy

   scp's the packages and runs `sudo pacman -U --noconfirm`.

### Native build (on the board)

    makepkg

Without `CROSS_COMPILE` the PKGBUILD switches to native mode and uses the
board's own toolchain. `./build-php.sh native` is the equivalent shortcut.

Run `./build-php.sh --help` for the full command list.

## CI (GitHub Actions)

`.github/workflows/build.yml` builds the packages automatically on an
`ubuntu-latest` runner, inside an `archlinux:base-devel` container — the
same toolchain as the host prerequisites above (the cross packages and
`qemu-user-static` are in Arch's official `extra` repo):

- **workflow_dispatch** — enter the PHP version (`php_version`, `X.Y.Z`)
  and the DB driver; defaults to the PKGBUILD's current default / `mysql`.
- **tag push** (`v*`) — the version is taken from the tag.

Each run:

1. builds the sysroot from the ALARM mirror (download cache, daily key),
2. runs `makepkg` with `PHP_VERSION`/`DB_DRIVER` from the inputs — as a
   non-root `build` user, because makepkg refuses to run as root,
3. re-verifies that no shipped binary demands a glibc version node newer
   than the board's (the PKGBUILD guard is the enforcement; this prints
   the result in the log),
4. smoke-tests everything under qemu user-mode emulation: `php -v`, the
   shipped ini's curl+zip auto-load, `php-fpm -t`, `phar.phar`, and all
   23 shared modules with functional checks,
5. uploads the five packages as artifact `php-<version>-aarch64-<driver>`,
6. publishes them to the GitHub release `v<version>` via ghr — release
   assets are anonymously downloadable (the artifact requires login).

php.net rotates between two release signing keys (Daniel Scherzer and
Volker Dusch); both ship in `keys/pgp/` and are imported into the build
user's keyring — makepkg verifies source `.asc` files with plain `gpg`
against the invoking user's keyring (no keyserver auto-fetch), so the
keys must be present for any version's build to pass.

## Configuration knobs (environment variables)

| Variable | Meaning | Default |
|---|---|---|
| `BOARD` | ssh target of the board (`user@host`); required by `sysroot board`/`deploy` | unset |
| `BOARD_PORT` | ssh port for `BOARD`, e.g. `2222` (sets the port flag for ssh/scp automatically). A `~/.ssh/config` `Host` entry with `Port` also works | `22` |
| `CROSS_COMPILE` | toolchain prefix; setting it enables cross mode | unset (native) |
| `SYSROOT` | target sysroot | `/usr/$CHOST` |
| `PHP_VERSION` | PHP version to build (`X.Y.Z`); the tracked tarball + signature covers the default only — other versions are downloaded from php.net and GPG-verified, but their sha256 is not pinned | the PKGBUILD's default |
| `ALARM_MIRROR` | ALARM package repo base URL used by the package-based `sysroot` | `http://mi.us.mirror.archlinuxarm.org/aarch64` |
| `PKG_CACHE` | package/db download cache for the package-based `sysroot` | `.pkgcache` in this directory |
| `DB_DRIVER` | `mysql`, `pgsql`, or `sqlite` | `mysql` |
| `FPM_USER` / `FPM_GROUP` | php-fpm pool user/group | `http` / `http` |

- `DB_DRIVER=mysql` (default): shared `mysqli` + `pdo_mysql` backed by the
  statically linked mysqlnd, socket `/run/mysqld/mysqld.sock`.
- `DB_DRIVER=pgsql`: builds `pgsql` + `pdo_pgsql`, adds `postgresql-libs`.
- `DB_DRIVER=sqlite`: sqlite3/pdo_sqlite only.

## Web server integration

php-fpm listens on a **unix socket** (`/run/php-fpm/php-fpm.sock`). Any
FastCGI-capable web server can point at it. For Apache, load `mod_proxy`
+ `mod_proxy_fcgi` and use:

    <FilesMatch \.php$>
        SetHandler "proxy:fcgi://unix:/run/php-fpm/php-fpm.sock"
    </FilesMatch>

(not `127.0.0.1:9000`). For nginx, the equivalent is
`fastcgi_pass unix:/run/php-fpm/php-fpm.sock;`. An existing mod_php setup
is untouched and keeps working; switch a vhost to the socket to serve it
via FPM instead.

After installing:

    sudo systemctl enable --now php-fpm
    sudo systemctl restart <your web server>    # e.g. httpd, nginx
    php -v && php -m
    sudo -u http php /path/to/app/cli.php       # e.g. Nextcloud: occ status

## Board notes

- The board runs an ALARM php stack (php, php-apache, php-fpm, php-gd,
  php-sqlite, php-legacy + PECL apcu/igbinary/imagick/redis). Our packages
  replace the same-named ones; `backup=` entries make pacman save edited
  configs as `.pacsave` on upgrade.
- The PECL extensions depend on bare `php` (no version pin), so they
  survive a version replacement and share `/usr/lib/php/modules/` without
  file conflicts.

## glibc version nodes (important)

Shipped binaries must not require a glibc version node newer than the
board's. The board's ALARM glibc is 2.43+22; the host cross-toolchain's is
2.44, which re-versioned `cosh`/`sinh` to `GLIBC_2.44`. A build linked
against the toolchain's glibc failed on the board with:

    php: /usr/lib/libm.so.6: version `GLIBC_2.44' not found (required by php)

Root cause: ALARM ships `libc.so`/`libm.so` as GNU ld scripts whose GROUP
members are absolute `/usr/lib/...` paths. The cross linker resolves those
literally on the host (finding x86_64 libs there), skips them, and falls
back to the toolchain's newer glibc. `--sysroot` does not fix this — the
linker does not prefix ld-script member paths with it.

The PKGBUILD therefore:

1. guards that the sysroot contains the board's glibc,
2. rewrites the sysroot's ld-script members to sysroot-absolute paths so
   `-lc`/`-lm` bind the board's glibc (idempotent; runs on every build),
3. after the build, compares every shipped binary's required glibc version
   nodes against the sysroot's libc/libm and fails if any exceeds them.

Refreshing the sysroot (`build-php.sh sysroot` from packages, or
`build-php.sh sysroot board` from the board) needs no extra steps — the
rewrite happens automatically on the next build.

## Verification

Cross-built binaries are smoke-tested under qemu (`qemu-aarch64-static`
with `QEMU_LD_PREFIX` pointing at a prefix that holds the target libraries
plus glibc): `php -v`, `php -m` (the shipped ini auto-loads curl+zip),
`php-fpm -t`, `phar.phar`, and a functional script exercising all 23
shared modules (bcadd, curl_version, idn_to_ascii, PDO mysql driver,
imagecreate via external libgd, SQLite3, sodium, …).

## Repository layout

| File | Purpose |
|---|---|
| `PKGBUILD` | split-package build (cross + native modes) |
| `build-php.sh` | orchestrator: `sysroot`, `deps`, `pkg`, `native`, `deploy`, `all` |
| `php-fpm.patch` | upstream Arch patch: fpm unix-socket listen, syslog error_log, pid path |
| `php.ini.patch` | production ini: `extension_dir` + curl/zip enabled |
| `php-fpm.tmpfiles` | tmpfiles.d entry for `/run/php-fpm` |
| `php-<version>.tar.xz{,.asc}` | release tarball + GPG signature for the default `PHP_VERSION` (tracked in git) |
| `keys/pgp/` | php.net release signing keys (both keys php.net rotates between; imported by CI for `.asc` verification) |
| `.github/workflows/build.yml` | CI: parameterized cross-build on ubuntu-latest (Arch container) |
| `src/`, `pkg/`, `*.pkg.tar.zst`, `*.log` | build outputs (gitignored) |

Source tarballs come from <https://www.php.net/distributions/>; the default
version's sha256 is pinned in the PKGBUILD and every tarball's `.asc` is
GPG-verified against the keys in `keys/pgp/` — `makepkg` checks both
automatically.
