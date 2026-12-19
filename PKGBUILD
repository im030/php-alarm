# Maintainer: dic1911
#
# PHP for Arch Linux ARM (aarch64): CLI + FPM SAPIs + split extension
# packages.
#
# Split packages follow the upstream Arch/ALARM packaging structure:
#   php         CLI + shared modules + php.ini
#   php-fpm     FPM SAPI, systemd unit, configs (unix socket by default)
#   php-gd      gd module       (links external libgd, like upstream)
#   php-sqlite  sqlite3 + pdo_sqlite modules
#   php-sodium  sodium module
#
# Cross-build on an x86_64 Arch/Artix host (recommended; see build-php.sh):
#   ./build-php.sh pkg                              # = CROSS_COMPILE=... makepkg -f
#   CROSS_COMPILE=aarch64-linux-gnu- makepkg -f     # equivalent
#
# Native build (on the board itself):
#   makepkg
#
# Knobs (environment variables):
#   CROSS_COMPILE   toolchain prefix; setting it enables cross mode
#   SYSROOT         target sysroot            (default: /usr/$CHOST)
#   PHP_VERSION     PHP version to build      (default: the version whose
#                   tarball + signature is tracked in git; other versions
#                   are downloaded from php.net, GPG-verified, sha256 not
#                   pinned)
#   DB_DRIVER       mysql | pgsql | sqlite    (default: mysql)
#   FPM_USER        php-fpm pool user         (default: http)
#   FPM_GROUP       php-fpm pool group        (default: http)
#
# The sysroot must contain the board's /usr/lib + /usr/include (rsync from the
# board first — see build-php.sh sysroot). PCRE2 and libgd are linked
# externally (like upstream), so the board needs pcre2 + gd installed.

pkgbase=php
pkgname=('php' 'php-fpm' 'php-gd' 'php-sqlite' 'php-sodium')
pkgver="${PHP_VERSION:-8.5.14}"
pkgrel=1
license=('PHP-3.01')
url='https://www.php.net/'

source=(
    "https://www.php.net/distributions/${pkgbase}-${pkgver}.tar.xz"{,.asc}
    'php-fpm.patch'
    'php.ini.patch'
    'php-fpm.tmpfiles'
)
# The default version's tarball (+ signature) is tracked in git, so its
# sha256 is pinned and the build works offline. For any other PHP_VERSION
# makepkg downloads from php.net; the tarball sha256 cannot be pinned in
# advance (the .asc is still GPG-verified via validpgpkeys).
if [[ "$pkgver" == 8.5.14 ]]; then
    sha256sums=('1aa2b57cb65747377cb76c54c21780b6fb5b1906af431f8e2812e5ab3435e17e'
                'SKIP'
                '78b8074461cdfc5d4e0ba428a8387f308d60720c8ad35c6176801e5088f02090'
                '3cb032e719fe40963258616dcfe4937a6043042a31faef417c05dcb6e7295094'
                '640dba0d960bfeaae9ad38d2826d3f6b5d6c175a4d3e16664eefff29141faad5')
else
    sha256sums=('SKIP'
                'SKIP'
                '78b8074461cdfc5d4e0ba428a8387f308d60720c8ad35c6176801e5088f02090'
                '3cb032e719fe40963258616dcfe4937a6043042a31faef417c05dcb6e7295094'
                '640dba0d960bfeaae9ad38d2826d3f6b5d6c175a4d3e16664eefff29141faad5')
fi
# php.net signs releases with two keys (it rotates between them); both are
# shipped in keys/pgp/ and imported by CI (makepkg verifies source .asc
# files with plain gpg against the default keyring — no keyserver fetch).
validpgpkeys=('D95C03BC702BE9515344AE3374E44BC9067701A5'  # Daniel Scherzer (for PHP)
              '49D9AF6BC72A80D6691719C8AA23F5BE9C7097D4')  # Volker Dusch (for PHP)

_interpreter=${pkgver%.*}    # e.g. 8.5

# ---------------------------------------------------------------------------
# cross vs native detection
# ---------------------------------------------------------------------------
if [[ -n ${CROSS_COMPILE:-} ]]; then
    _cross=1
    CHOST="${CROSS_COMPILE%-}"            # e.g. aarch64-linux-gnu
    CARCH="${CHOST%%-*}"                  # e.g. aarch64 (goes into the pkg filename)
    arch=("$CARCH")
    SYSROOT="${SYSROOT:-/usr/$CHOST}"

    export CC="${CROSS_COMPILE}gcc"
    export CXX="${CROSS_COMPILE}g++"
    export CPP="${CROSS_COMPILE}gcc -E"
    export AR="${CROSS_COMPILE}ar"
    export RANLIB="${CROSS_COMPILE}ranlib"
    export NM="${CROSS_COMPILE}nm"
    export READELF="${CROSS_COMPILE}readelf"
    export STRIP="${CROSS_COMPILE}strip"

    export PKG_CONFIG_LIBDIR="$SYSROOT/usr/lib/pkgconfig"
    export PKG_CONFIG_SYSROOT_DIR="$SYSROOT"
    export CPPFLAGS="-I$SYSROOT/usr/include ${CPPFLAGS:-}"
    # -rpath-link lets ld resolve the DT_NEEDED chains of shared libs on the
    # target (-L alone is not searched for those); --allow-shlib-undefined
    # tolerates libraries whose own transitive deps (e.g. libgd's fontconfig/
    # libXpm/libheif/libavif) aren't in the sysroot — they resolve at runtime
    export LDFLAGS="-L$SYSROOT/usr/lib -Wl,-rpath-link,$SYSROOT/usr/lib -Wl,--allow-shlib-undefined ${LDFLAGS:-}"

    # the compat 'openssl-3' package uses non-standard include/pkgconfig dirs
    if [[ ! -f "$SYSROOT/usr/include/openssl/ssl.h" && -d "$SYSROOT/usr/include/openssl-3" ]]; then
        export PKG_CONFIG_LIBDIR="$SYSROOT/usr/lib/openssl-3/pkgconfig:$PKG_CONFIG_LIBDIR"
        export CPPFLAGS="-I$SYSROOT/usr/include/openssl-3 $CPPFLAGS"
        export LDFLAGS="$LDFLAGS -Wl,-rpath-link,$SYSROOT/usr/lib/openssl-3"
    fi

    # gdlib.pc carries a Requires.private chain (fontconfig, xpm, libheif,
    # libavif, ...) that pkg-config resolves eagerly even for plain --libs;
    # gd.so only links -lgd, so hand configure the flags directly — pkg.m4
    # skips the pkg-config call when GDLIB_CFLAGS/GDLIB_LIBS are preset.
    export GDLIB_CFLAGS="-I$SYSROOT/usr/include"
    export GDLIB_LIBS="-L$SYSROOT/usr/lib -lgd"

    # replace the x86-specific flags coming from /etc/makepkg.conf
    # (-ffile-prefix-map is appended in build(): $srcdir is not set yet here)
    CFLAGS="-O2 -pipe"
    CXXFLAGS="-O2 -pipe"

    # host binutils can't strip aarch64 ELFs; build() strips with the cross
    # toolchain before staging. '!lto' keeps the build off Artix makepkg's LTO
    # buildenv (match stock php).
    options=('!strip' '!debug' '!lto')

    makedepends=(
        aarch64-linux-gnu-gcc
        aarch64-linux-gnu-glibc
        aarch64-linux-gnu-binutils
        qemu-arm-static    # provides qemu-aarch64-static (phar generation)
    )
else
    # native build (on the board, or anywhere)
    [[ -z ${CARCH:-} ]] && CARCH="$(uname -m)"
    arch=("$CARCH")

    makedepends=(
        openssl curl libxml2 icu zlib bzip2 gmp libzip oniguruma argon2
        libsodium sqlite pcre2 gd readline systemd
    )
    [[ "${DB_DRIVER:-mysql}" == pgsql ]] && makedepends+=(postgresql)
fi

# Runtime deps of the php package: the statically linked core (openssl,
# mbstring/oniguruma, mysqlnd, PDO, Phar, posix, readline, zlib, opcache) plus
# the shared modules it ships. gcc-libs provides libstdc++.so.6 (shared intl
# links it); bzip2/gmp/libzip/curl/libxml2 back the shared modules.
php_depends=(
    openssl libxml2 curl libzip pcre2 oniguruma argon2 icu zlib bzip2 gmp
    readline gcc-libs
)
[[ "${DB_DRIVER:-mysql}" == pgsql ]] && php_depends+=(postgresql-libs)

prepare() {
    cd "$pkgbase-$pkgver"

    # upstream config adjustments: fpm installs non-.default configs with a
    # unix-socket listen + syslog error_log + /run/php-fpm pid path, and
    # php.ini gets extension_dir + curl/zip enabled
    patch -p0 -i "$srcdir/php-fpm.patch"
    patch -p0 -i "$srcdir/php.ini.patch"
}

build() {
    cd "$pkgbase-$pkgver"

    # keep the build path out of __FILE__/debug info (makepkg's build-reference
    # lint). $srcdir is only set once makepkg runs build() — not while the
    # PKGBUILD is parsed — so this cannot live at the top level.
    export CFLAGS="${CFLAGS} -ffile-prefix-map=$srcdir=."
    export CXXFLAGS="${CXXFLAGS} -ffile-prefix-map=$srcdir=."

    if [[ -n ${_cross:-} ]]; then
        [[ -d "$SYSROOT/usr/lib" && -d "$SYSROOT/usr/include" ]] || \
            error "sysroot $SYSROOT is empty — populate it first:
       BOARD=root@<board> ./build-php.sh sysroot"
        [[ -f "$SYSROOT/usr/include/openssl/ssl.h" || -f "$SYSROOT/usr/include/openssl-3/openssl/ssl.h" ]] || \
            error "sysroot $SYSROOT lacks openssl headers — install 'openssl' on the board, then re-run the sysroot step"
        [[ -f "$SYSROOT/usr/include/oniguruma.h" ]] || \
            error "sysroot $SYSROOT lacks oniguruma headers — install 'oniguruma' on the board, then re-run the sysroot step"
        [[ -f "$SYSROOT/usr/lib/pkgconfig/sqlite3.pc" ]] || \
            error "sysroot $SYSROOT lacks sqlite3 (sqlite3/pdo_sqlite are built by default) — install 'sqlite' on the board, then re-run the sysroot step"
        [[ -f "$SYSROOT/usr/lib/pkgconfig/libpcre2-8.pc" ]] || \
            error "sysroot $SYSROOT lacks pcre2 (linked externally, like upstream) — install 'pcre2' on the board, then re-run the sysroot step"
        [[ -f "$SYSROOT/usr/lib/pkgconfig/gdlib.pc" ]] || \
            error "sysroot $SYSROOT lacks gd (linked externally, like upstream) — install 'gd' on the board, then re-run the sysroot step"
        # without the target's glibc the binaries would link against the
        # toolchain's (newer) glibc and demand version nodes the board lacks
        [[ -f "$SYSROOT/usr/lib/libc.so.6" && -f "$SYSROOT/usr/lib/ld-linux-aarch64.so.1" ]] || \
            error "sysroot $SYSROOT lacks glibc — the board's libc/libm/ld-linux must be in the sysroot, else binaries get built against the toolchain's newer glibc (e.g. GLIBC_2.44) and fail on the board"

        # Arch/ALARM ship libc.so/libm.so as GNU ld scripts whose GROUP members
        # are absolute /usr/lib (or /lib) paths. Whether they need rewriting
        # depends on where $SYSROOT sits relative to the toolchain's own
        # sysroot:
        #
        # - The cross toolchain is built with --with-sysroot=/usr/<chost>, and
        #   its driver hands that sysroot to ld. For scripts ld finds *inside*
        #   that sysroot, ld prepends the sysroot to every absolute GROUP
        #   member. When $SYSROOT is the toolchain directory (the default),
        #   the stock scripts therefore already resolve through the sysroot —
        #   rewriting their members to "$SYSROOT/usr/lib/..." doubles the
        #   prefix and ld dies with "cannot find <sysroot>/usr/lib/libc.so.6
        #   inside <sysroot>" (the CI 'C compiler cannot create executables'
        #   failure). Keep them as shipped in that case.
        # - When $SYSROOT is a separate tree, ld takes the members verbatim,
        #   so they must name the target libs absolutely — otherwise the host's
        #   x86_64 /usr/lib libs get picked and binaries demand version nodes
        #   (e.g. GLIBC_2.44) the board's older glibc lacks. Rewrite then.
        #   Idempotent: rewritten paths no longer match " /usr/lib/".
        local _toolchain_sysroot _script
        _toolchain_sysroot="$("$CC" -print-sysroot 2>/dev/null)" || _toolchain_sysroot=""
        if [[ "${SYSROOT%/}" == "${_toolchain_sysroot%/}" ]]; then
            echo ":: sysroot $SYSROOT is the toolchain's own — keeping stock ld scripts (the driver's --sysroot maps their members)"
            # undo an earlier rewrite: members carrying the $SYSROOT prefix
            # would get the sysroot prepended a second time
            for _script in "$SYSROOT"/usr/lib/*.so; do
                [[ -f "$_script" ]] || continue
                # skip real ELFs (incl. symlinks to them) — only text ld scripts
                [[ "$(head -c 4 "$_script" 2>/dev/null | od -An -tx1 | tr -d ' \n')" == "7f454c46" ]] && continue
                grep -q "GROUP ( $SYSROOT/" "$_script" 2>/dev/null || continue
                sed -i -E "s# $SYSROOT/usr/lib/# /usr/lib/#g; s# $SYSROOT/lib/# /lib/#g" "$_script"
                echo ":: restored stock ld script: $_script"
            done
        else
            for _script in "$SYSROOT"/usr/lib/*.so; do
                [[ -f "$_script" ]] || continue
                # skip real ELFs (incl. symlinks to them) — only text ld scripts
                [[ "$(head -c 4 "$_script" 2>/dev/null | od -An -tx1 | tr -d ' \n')" == "7f454c46" ]] && continue
                grep -q 'GROUP ( /' "$_script" 2>/dev/null || continue
                sed -i -E "s# /usr/lib/# $SYSROOT/usr/lib/#g; s# /lib/# $SYSROOT/lib/#g" "$_script"
                echo ":: rewrote ld script for cross linking: $_script"
            done
        fi
    fi

    local host_flag=()
    [[ -n ${_cross:-} ]] && host_flag=(--host "$CHOST")

    local db_flags=()
    case "${DB_DRIVER:-mysql}" in
        mysql)  db_flags=(--with-mysqli=shared --with-pdo-mysql=shared
                          --with-mysql-sock=/run/mysqld/mysqld.sock) ;;
        pgsql)  db_flags=(--with-pgsql=shared --with-pdo-pgsql=shared) ;;
        # sqlite3/pdo_sqlite are enabled by default in PHP 8.5 (php-sqlite pkg)
        sqlite) db_flags=() ;;
        *)      error "DB_DRIVER must be one of: mysql, pgsql, sqlite" ;;
    esac

    # readline/bz2/gettext search manually for their headers; point them at the
    # sysroot in cross mode. The "shared,<dir>" form keeps the extension shared
    # while searching <dir> (PHP_ARG_ANALYZE_EX strips the "shared," prefix).
    local readline_flag=(--with-readline)
    local bz2_flag=(--with-bz2=shared)
    local gettext_flag=(--with-gettext=shared)
    if [[ -n ${_cross:-} ]]; then
        readline_flag=(--with-readline="$SYSROOT/usr")
        bz2_flag=(--with-bz2="shared,$SYSROOT/usr")
        gettext_flag=(--with-gettext="shared,$SYSROOT/usr")
    fi

    # php's Makefile runs the freshly built CLI (via qemu binfmt) to generate
    # ext/phar/phar.{php,phar}. qemu needs a prefix containing the target
    # libraries plus the cross-glibc runtime so those binaries can execute.
    if [[ -n ${_cross:-} ]] && command -v qemu-aarch64-static >/dev/null 2>&1 \
        && [[ ! -e "/lib/ld-linux-${CARCH}.so.1" ]]; then
        local qprefix="$srcdir/qemu-prefix"
        rm -rf "$qprefix"
        mkdir -p "$qprefix/usr/lib"
        cp -rs "$SYSROOT/usr/lib/." "$qprefix/usr/lib/"
        # always overlay the host cross-toolchain's runtime (-f replaces
        # duplicates): it fills runtime libraries the sysroot lacks (e.g.
        # libstdc++.so.6, pulled in transitively) and its newer glibc is
        # backward-compatible for running the freshly built binaries here.
        cp -rsf "/usr/$CHOST/lib/." "$qprefix/usr/lib/" 2>/dev/null || true
        ln -s usr/lib "$qprefix/lib"
        export QEMU_LD_PREFIX="$qprefix"
    fi

    local _phpconfig=(
        --prefix=/usr
        --sbindir=/usr/bin
        --sysconfdir=/etc/php
        --localstatedir=/var
        --with-layout=GNU
        --mandir=/usr/share/man
        --with-config-file-path=/etc/php
        --with-config-file-scan-dir=/etc/php/conf.d
        --disable-rpath
        --enable-option-checking=fatal
    )

    local _phpextensions=(
        # --- statically linked into the php binary ---
        --enable-pcntl
        --enable-mbstring
        --with-openssl
        --with-password-argon2
        --with-zlib
        "${readline_flag[@]}"
        --enable-pdo
        # --- shared modules shipped by the php package ---
        --enable-bcmath=shared
        "${bz2_flag[@]}"
        --enable-calendar=shared
        --with-curl=shared
        --enable-exif=shared
        --enable-ftp=shared
        "${gettext_flag[@]}"
        --with-gmp=shared
        --with-iconv=shared
        --enable-intl=shared
        --enable-shmop=shared
        --enable-soap=shared
        --enable-sockets=shared
        --enable-sysvmsg=shared
        --enable-sysvsem=shared
        --enable-sysvshm=shared
        --with-zip=shared
        # --- DB driver modules (DB_DRIVER) ---
        "${db_flags[@]}"
        # --- shared modules shipped by the sub packages ---
        --enable-gd=shared --with-external-gd
        --with-sqlite3=shared
        --with-pdo-sqlite=shared
        --with-sodium=shared
        # external PCRE2 (like upstream/ALARM)
        --with-external-pcre
    )

    # extension dir baked into the binary + php-config (upstream convention)
    EXTENSION_DIR=/usr/lib/php/modules
    export EXTENSION_DIR

    # diagnostic: print the environment configure inherits (what makepkg's
    # buildenv + this PKGBUILD actually exported) — used to diagnose the
    # CI 'C compiler cannot create executables' failure.
    if [[ -n ${GITHUB_ACTIONS:-} ]]; then
        { env | grep -E '^(CC|CXX|CPP|AR|RANLIB|NM|READELF|STRIP|CFLAGS|CXXFLAGS|CPPFLAGS|LDFLAGS|LDLIBS|LIBS|PKG_CONFIG[A-Z_]*|QEMU_LD_PREFIX|TMPDIR|PATH|CHOST|CARCH|MAKEFLAGS|LTOFLAGS|DEBUG_CFLAGS|DEBUG_LDFLAGS)=' | sort; } || true
    fi

    ./configure \
        "${host_flag[@]}" \
        "${_phpconfig[@]}" \
        --enable-fpm \
        --with-fpm-user="${FPM_USER:-http}" \
        --with-fpm-group="${FPM_GROUP:-http}" \
        --with-fpm-systemd \
        --disable-cgi \
        --disable-phpdbg \
        "${_phpextensions[@]}"

    # php's Makefile generates ext/phar/phar.{php,phar} and installs them by
    # running the freshly built CLI, gated on whether it executes
    # (TEST_PHP_EXECUTABLE_RES — 'Exec format error' when the target binary
    # cannot run). qemu binfmt is frequently unavailable (CI containers ship
    # qemu-user-static without the binfmt rules), so the gate fails and phar
    # is skipped — package_php() then dies on the missing phar.phar (run 5).
    # In cross mode with qemu available, force the gate open and run the phar
    # command through qemu-aarch64-static explicitly (no binfmt needed);
    # QEMU_LD_PREFIX above points qemu at the target libraries. The override
    # mirrors the Makefile's own PHP_PHARCMD_EXECUTABLE (fresh CLI + -n +
    # extension_dir; no .la files exist on php 8.5, so no -d extension flags).
    local make_phar_over=()
    if [[ -n ${_cross:-} ]] && command -v qemu-aarch64-static >/dev/null 2>&1 \
        && [[ -n ${QEMU_LD_PREFIX:-} ]]; then
        make_phar_over=(
            TEST_PHP_EXECUTABLE_RES=0
            "PHP_PHARCMD_EXECUTABLE=qemu-aarch64-static $PWD/sapi/cli/php -n -d extension_dir=$PWD/modules"
        )
    fi

    make -j"$(nproc)" "${make_phar_over[@]}"

    # stage the full install tree once; the package_*() functions below copy
    # their subsets from it. php's Makefile honours INSTALL_ROOT (not DESTDIR).
    rm -rf "$srcdir/stage"
    make install INSTALL_ROOT="$srcdir/stage" "${make_phar_over[@]}"

    # make install symlinks phar -> phar.phar; if phar.phar wasn't generated
    # (cross build without qemu binfmt), drop the dangling symlink
    [[ -e "$srcdir/stage/usr/bin/phar.phar" ]] || rm -f "$srcdir/stage/usr/bin/phar"

    # host strip can't handle aarch64 ELFs — strip with the cross toolchain.
    # NB: strip the staged copies, NOT the source tree: stripping the *.o/
    # *.lo intermediates there leaves symbol-less objects which make reuses
    # on the next build (dep tracking sees no change) and the link then
    # fails. Also `file` dies under fakeroot on this host (SIGSYS), so detect
    # ELFs by magic bytes.
    if [[ -n ${_cross:-} ]]; then
        echo ":: stripping with ${STRIP:-<unset>}"
        find "$srcdir/stage" -type f -exec sh -c '
            for f do
                if [ "$(head -c 4 "$f" 2>/dev/null | od -An -tx1 | tr -d " \n")" = "7f454c46" ]; then
                    "${STRIP:?}" "$f" || echo ":: strip failed: $f"
                fi
            done' sh {} +

        # regression guard: no shipped binary may demand a glibc version node
        # newer than the board's glibc provides (the first build once required
        # GLIBC_2.44 cosh/sinh — linked against the toolchain's libm instead of
        # the sysroot's). verneed survives strip, so check the final binaries.
        local _lib _need _ceiling="" _bin _worst
        _maxver() {
            "$READELF" -V "$1" 2>/dev/null |
                grep -oE 'GLIBC_[0-9]+(\.[0-9]+)+' | sed 's/^GLIBC_//' | sort -V | tail -n1
        }
        for _lib in "$SYSROOT/usr/lib/libc.so.6" "$SYSROOT/usr/lib/libm.so.6"; do
            [[ -f "$_lib" ]] || continue
            _need="$(_maxver "$_lib")"
            [[ -n "$_need" ]] || continue
            if [[ -z "$_ceiling" ||
                   "$(printf '%s\n%s\n' "$_need" "$_ceiling" | sort -V | head -n1)" == "$_need" ]]; then
                _ceiling="$_need"
            fi
        done
        for _bin in "$srcdir/stage/usr/bin/php" "$srcdir/stage/usr/bin/php-fpm" \
                    "$srcdir"/stage/usr/lib/php/modules/*.so; do
            [[ -f "$_bin" ]] || continue
            _need="$(_maxver "$_bin")"
            [[ -n "$_need" ]] || continue
            _worst="$(printf '%s\n%s\n' "$_ceiling" "$_need" | sort -V | tail -n1)"
            if [[ "$_worst" == "$_need" && "$_need" != "$_ceiling" ]]; then
                error "$_bin requires glibc $_need > the board's $_ceiling — it pulled in the toolchain's newer glibc; check the sysroot ld scripts and rebuild"
            fi
        done
    fi
}

# No check(): 'make test' needs qemu binfmt on the host to run aarch64
# binaries; run it manually if desired.

package_php() {
    pkgdesc='A general-purpose scripting language that is especially suited to web development'
    depends=("${php_depends[@]}")
    provides=("php-interpreter=${_interpreter}" "php-intl=${pkgver}")
    replaces=('php-intl')
    conflicts=('php-intl')
    backup=('etc/php/php.ini')

    local stage="$srcdir/stage"

    # CLI + build helpers
    install -Dm755 "$stage/usr/bin/php"        "$pkgdir/usr/bin/php"
    install -Dm755 "$stage/usr/bin/php-config" "$pkgdir/usr/bin/php-config"
    install -Dm755 "$stage/usr/bin/phpize"     "$pkgdir/usr/bin/phpize"

    # phar command: shipped only when phar.phar was generated (build() forces
    # generation via qemu in cross mode whenever qemu-aarch64-static exists;
    # a qemu-less fallback skips it and the package simply has no phar)
    if [[ -e "$stage/usr/bin/phar.phar" ]]; then
        install -Dm755 "$stage/usr/bin/phar.phar" "$pkgdir/usr/bin/phar.phar"
        ln -s phar.phar "$pkgdir/usr/bin/phar"
    fi

    # headers + build environment + shared modules
    install -d "$pkgdir/usr/include" "$pkgdir/usr/lib/php"
    cp -a "$stage/usr/include/php"    "$pkgdir/usr/include/php"
    cp -a "$stage/usr/lib/php/build"   "$pkgdir/usr/lib/php/build"
    cp -a "$stage/usr/lib/php/modules" "$pkgdir/usr/lib/php/modules"

    # drop static modules; gd/sqlite/sodium modules ship in the sub packages
    rm -f "$pkgdir/usr/lib/php/modules/"*.a
    rm -f "$pkgdir/usr/lib/php/modules/"{gd,sqlite3,pdo_sqlite,sodium}.so

    # php.ini (production + extension_dir + curl/zip enabled via php.ini.patch)
    install -Dm644 "$srcdir/$pkgbase-$pkgver/php.ini-production" "$pkgdir/etc/php/php.ini"
    install -d "$pkgdir/etc/php/conf.d"

    # man pages
    local m
    for m in php php-config phpize; do
        install -Dm644 "$stage/usr/share/man/man1/$m.1" "$pkgdir/usr/share/man/man1/$m.1"
    done
    if [[ -e "$stage/usr/bin/phar.phar" ]]; then
        for m in phar phar.phar; do
            if [[ -e "$stage/usr/share/man/man1/$m.1" ]]; then
                install -Dm644 "$stage/usr/share/man/man1/$m.1" "$pkgdir/usr/share/man/man1/$m.1"
            fi
        done
    fi
}

package_php-fpm() {
    pkgdesc='FastCGI Process Manager for PHP'
    depends=('php' 'systemd')
    provides=("php-fpm-interpreter=${_interpreter}")
    backup=('etc/php/php-fpm.conf' 'etc/php/php-fpm.d/www.conf')

    local stage="$srcdir/stage"

    install -Dm755 "$stage/usr/bin/php-fpm" "$pkgdir/usr/bin/php-fpm"
    install -Dm644 "$stage/etc/php/php-fpm.conf"       "$pkgdir/etc/php/php-fpm.conf"
    install -Dm644 "$stage/etc/php/php-fpm.d/www.conf" "$pkgdir/etc/php/php-fpm.d/www.conf"

    # systemd unit (generated by configure with our paths baked in)
    install -Dm644 "$srcdir/$pkgbase-$pkgver/sapi/fpm/php-fpm.service" \
        "$pkgdir/usr/lib/systemd/system/php-fpm.service"
    install -Dm644 "$srcdir/php-fpm.tmpfiles" "$pkgdir/usr/lib/tmpfiles.d/php-fpm.conf"

    install -Dm644 "$stage/usr/share/php/fpm/status.html" "$pkgdir/usr/share/php/fpm/status.html"
    install -Dm644 "$stage/usr/share/man/man8/php-fpm.8"  "$pkgdir/usr/share/man/man8/php-fpm.8"
}

package_php-gd() {
    pkgdesc='gd module for PHP'
    depends=('php' 'gd')
    provides=("php-gd-interpreter=${_interpreter}")

    install -Dm755 "$srcdir/stage/usr/lib/php/modules/gd.so" "$pkgdir/usr/lib/php/modules/gd.so"
}

package_php-sqlite() {
    pkgdesc='sqlite module for PHP'
    depends=('php' 'sqlite')
    provides=("php-sqlite-interpreter=${_interpreter}")

    install -Dm755 "$srcdir/stage/usr/lib/php/modules/sqlite3.so"    "$pkgdir/usr/lib/php/modules/sqlite3.so"
    install -Dm755 "$srcdir/stage/usr/lib/php/modules/pdo_sqlite.so" "$pkgdir/usr/lib/php/modules/pdo_sqlite.so"
}

package_php-sodium() {
    pkgdesc='sodium module for PHP'
    depends=('php' 'libsodium')
    provides=("php-sodium-interpreter=${_interpreter}")

    install -Dm755 "$srcdir/stage/usr/lib/php/modules/sodium.so" "$pkgdir/usr/lib/php/modules/sodium.so"
}