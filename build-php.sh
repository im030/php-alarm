#!/usr/bin/env bash
#
# Helper for building the PKGBUILD in this directory for Arch Linux ARM
# (aarch64) from an x86_64 Arch/Artix host — or natively on the device.
#
# Builds the split packages php, php-fpm, php-gd, php-sqlite, php-sodium
# (the upstream Arch/ALARM packaging structure).
#
# Usage:
#   ./build-php.sh sysroot            construct the cross sysroot from ALARM
#                                     mirror packages (default; no board needed)
#   ./build-php.sh sysroot board      mirror the board's /usr/{lib,include}
#   ./build-php.sh deps               print the board packages the sysroot needs
#   ./build-php.sh pkg [makepkg args] cross-build the packages (default)
#   ./build-php.sh native [args]      native build (run on the board)
#   ./build-php.sh deploy             copy the packages to the board + pacman -U
#   ./build-php.sh all                pkg + deploy
#
# Environment:
#   BOARD          ssh target of the board, e.g. root@192.168.69.x
#   BOARD_PORT       ssh port for BOARD (default: 22); a ~/.ssh/config
#                    Host entry with 'Port' works too
#   CROSS_COMPILE  toolchain prefix          (default: aarch64-linux-gnu-)
#   SYSROOT        target sysroot            (default: /usr/${CROSS_COMPILE%-})
#   PHP_VERSION    PHP version to build        (default: the PKGBUILD's
#                  fallback; passed through — other versions are downloaded
#                  from php.net)
#   ALARM_MIRROR   ALARM package repo base   (default: http://mi.us.mirror.archlinuxarm.org/aarch64)
#   PKG_CACHE      package/db download cache (default: .pkgcache in this dir)
#   DB_DRIVER      mysql|pgsql|sqlite        (default: mysql)
#   FPM_USER/FPM_GROUP   php-fpm user/group  (default: http)

set -euo pipefail

REPODIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

BOARD="${BOARD:-}"
BOARD_PORT="${BOARD_PORT:-}"
CROSS_COMPILE="${CROSS_COMPILE:-aarch64-linux-gnu-}"
SYSROOT="${SYSROOT:-/usr/${CROSS_COMPILE%-}}"
ALARM_MIRROR="${ALARM_MIRROR:-http://mi.us.mirror.archlinuxarm.org/aarch64}"
PKG_CACHE="${PKG_CACHE:-$REPODIR/.pkgcache}"

export CROSS_COMPILE SYSROOT
export DB_DRIVER="${DB_DRIVER:-mysql}"
export FPM_USER="${FPM_USER:-http}"
export FPM_GROUP="${FPM_GROUP:-http}"

SPLIT_PKGS=(php php-fpm php-gd php-sqlite php-sodium)

die()  { printf 'error: %s\n' "$*" >&2; exit 1; }
info() { printf ':: %s\n' "$*"; }
warn() { printf ':: warning: %s\n' "$*" >&2; }

# Packages whose libraries and headers the cross build needs (runtime+devel).
sysroot_seed_pkgs() {
    local pkgs=(glibc linux-api-headers openssl curl libxml2 icu zlib bzip2
                gmp libzip oniguruma argon2 libsodium sqlite pcre2 gd readline
                systemd gcc-libs)
    [[ "$DB_DRIVER" == pgsql ]] && pkgs+=(postgresql)
    printf '%s\n' "${pkgs[@]}"
}

usage() { sed -n '3,30p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }

# Custom ssh port: scp wants -P N, ssh wants -p N. When BOARD_PORT is unset
# these stay empty and ssh/scp fall back to port 22 or whatever
# ~/.ssh/config says for $BOARD.
SCP_PORT=()
SSH_PORT=()
if [[ -n "$BOARD_PORT" ]]; then
    [[ "$BOARD_PORT" =~ ^[0-9]+$ ]] || die "BOARD_PORT must be a port number, got: $BOARD_PORT"
    SCP_PORT=(-P "$BOARD_PORT")
    SSH_PORT=(-p "$BOARD_PORT")
fi

need_board() {
    [[ -n "$BOARD" ]] || die "BOARD is not set — e.g.:  BOARD=root@192.168.69.x ./build-php.sh $1   (custom ssh port: BOARD_PORT=<port>)"
}

check_toolchain() {
    command -v "${CROSS_COMPILE}gcc" >/dev/null 2>&1 || die \
        "missing ${CROSS_COMPILE}gcc — install: pacman -S aarch64-linux-gnu-gcc aarch64-linux-gnu-glibc aarch64-linux-gnu-binutils"
}

check_sysroot() {
    [[ -d "$SYSROOT/usr/lib" && -d "$SYSROOT/usr/include" ]] || die \
        "$SYSROOT/usr/{lib,include} missing — run first:  ./build-php.sh sysroot"
    [[ -f "$SYSROOT/usr/include/openssl/ssl.h" || -f "$SYSROOT/usr/include/openssl-3/openssl/ssl.h" ]] || die \
        "$SYSROOT lacks openssl headers — re-run:  ./build-php.sh sysroot"
    [[ -f "$SYSROOT/usr/include/oniguruma.h" ]] || die \
        "$SYSROOT lacks oniguruma headers — re-run:  ./build-php.sh sysroot"
    [[ -f "$SYSROOT/usr/lib/pkgconfig/sqlite3.pc" ]] || die \
        "$SYSROOT lacks sqlite3 — re-run:  ./build-php.sh sysroot"
    [[ -f "$SYSROOT/usr/lib/pkgconfig/libpcre2-8.pc" ]] || die \
        "$SYSROOT lacks pcre2 — re-run:  ./build-php.sh sysroot"
    [[ -f "$SYSROOT/usr/lib/pkgconfig/gdlib.pc" ]] || die \
        "$SYSROOT lacks gd — re-run:  ./build-php.sh sysroot"
    [[ -f "$SYSROOT/usr/lib/libc.so.6" && -f "$SYSROOT/usr/lib/ld-linux-aarch64.so.1" ]] || die \
        "$SYSROOT lacks glibc — binaries would link against the toolchain's newer glibc and fail on the board. Re-run:  ./build-php.sh sysroot"
}

cmd_deps() {
    local pkgs=(openssl curl libxml2 icu zlib bzip2 gmp libzip oniguruma
              argon2 libsodium sqlite pcre2 gd readline systemd)
    # postgresql carries the libpq headers needed to build pdo_pgsql
    [[ "$DB_DRIVER" == pgsql ]] && pkgs+=(postgresql)
    info "Install these on the board, then run:  BOARD=root@<host> ./build-php.sh sysroot board"
    printf 'sudo pacman -S --needed %s\n' "$(printf '%s ' "${pkgs[@]}")"
}

cmd_sysroot() {
    case "${1:-pkgs}" in
        board) cmd_sysroot_board ;;
        pkgs|"") cmd_sysroot_pkgs ;;
        *) die "usage: build-php.sh sysroot [board|pkgs] (default: pkgs)" ;;
    esac
}

cmd_sysroot_board() {
    need_board sysroot
    check_toolchain
    info "Mirroring $BOARD:/usr/{lib,include} into $SYSROOT/usr/ (sudo may prompt)"
    local rtar="/tmp/php-sysroot-$$.tar"
    local ltar="${TMPDIR:-/tmp}/php-sysroot-$$.tar"
    # Two-stage mirror: tar to a file on the board, pull it with scp, extract
    # locally. ssh/scp run as the invoking user (public-key auth from ~/.ssh;
    # under sudo the client would run as root with root's keys and a dropped
    # SSH_AUTH_SOCK). A piped 'ssh tar | tar -x' is fragile — any stdout noise
    # from the remote shell, or a failed ssh (auth etc.), leaves the local tar
    # with an empty/garbage stream and it only reports "does not look like a
    # tar archive". This form fails at the responsible step and reports why.
    info "Archiving /usr/{lib,include} on $BOARD ..."
    ssh "${SSH_PORT[@]+"${SSH_PORT[@]}"}" "$BOARD" \
        "tar -C /usr -cf '$rtar' lib include && [ -s '$rtar' ]" \
        || die "archiving on $BOARD failed — ssh/auth problem, no tar on the board, or /usr/{lib,include} missing"
    info "Copying archive from $BOARD ..."
    if ! scp "${SCP_PORT[@]+"${SCP_PORT[@]}"}" "$BOARD:$rtar" "$ltar"; then
        rm -f "$ltar"
        ssh "${SSH_PORT[@]+"${SSH_PORT[@]}"}" "$BOARD" "rm -f '$rtar'" >/dev/null 2>&1 || true
        die "copying $rtar from $BOARD failed"
    fi
    ssh "${SSH_PORT[@]+"${SSH_PORT[@]}"}" "$BOARD" "rm -f '$rtar'" >/dev/null 2>&1 || true
    sudo mkdir -p "$SYSROOT/usr"
    sudo rm -rf "$SYSROOT/usr/lib" "$SYSROOT/usr/include"
    info "Extracting into $SYSROOT/usr ..."
    if ! sudo tar -xf "$ltar" -C "$SYSROOT/usr"; then
        rm -f "$ltar"
        die "extraction into $SYSROOT/usr failed"
    fi
    rm -f "$ltar"
    info "Sysroot ready: $SYSROOT"
}

# --- package-based sysroot (ALARM mirror) ---------------------------------
#
# Builds the sysroot entirely from ALARM mirror packages — no board needed.
# Downloads the repo dbs, resolves the build's seed packages plus every
# transitive runtime library (BFS over DT_NEEDED; soname -> package via a
# basename index built from the repo .files — pacman -F is not used because
# pacman 7 only matches exact paths), caches everything under $PKG_CACHE,
# and extracts into $SYSROOT. Re-runs restore from cache and are idempotent.
#
# Mirror package filenames are "<db-dirname>-aarch64.pkg.tar.xz", so the db
# directory name doubles as the download name — no name/version splitting.

# Locate a package in the synced dbs; echo "repo dirname" or return 1.
pkg_locate() {
    local name="$1" repo d
    for repo in core extra; do
        d=$(find "$PKG_CACHE/db/$repo" -maxdepth 1 -name "$name-"[0-9:r]* -print -quit 2>/dev/null) || true
        [[ -n "$d" ]] && { printf '%s %s\n' "$repo" "${d##*/}"; return 0; }
    done
    return 1
}

# Look up a soname in the per-repo basename indexes; echo "repo dirname" or 1.
# Index lines: "<basename> <db-dirname>" for every *.so* file of the repo.
idx_lookup() {
    local m="$1" repo line
    for repo in core extra; do
        line=$(awk -v m="$m" '$1==m {print $2; exit}' "$PKG_CACHE/db/so-$repo.index" 2>/dev/null) || true
        [[ -n "$line" ]] && { printf '%s %s\n' "$repo" "$line"; return 0; }
    done
    return 1
}

pkg_fetch_extract() {  # $1=repo $2=package dirname (== package base name)
    local repo="$1" dirname="$2"
    local raw="${dirname}-aarch64.pkg.tar.xz" dest
    dest="$PKG_CACHE/packages/$raw"
    if [[ ! -s "$dest" ]]; then
        curl -fsSLo "$dest" \
            "$ALARM_MIRROR/$repo/$(printf '%s' "$raw" | sed -e 's/:/%3A/g' -e 's/+/%2B/g')" \
            || { rm -f "$dest"; return 1; }
    fi
    if [[ ! -s "$dest" ]]; then
        warn "$dirname: empty package stub on the mirror (metadata-only) — skipped"
        return 0
    fi
    sudo bsdtar -xf "$dest" -C "$SYSROOT" \
        --exclude '.PKGINFO' --exclude '.MTREE' --exclude '.BUILDINFO'
}

ensure_pkg() {  # $1=name
    local name="$1" loc
    loc=$(pkg_locate "$name") || { warn "package '$name' not in $ALARM_MIRROR — skipped"; return 1; }
    pkg_fetch_extract "${loc% *}" "${loc#* }"
}

# Build "<basename> <db-dirname>" index for every *.so* of a repo, from its
# .files db. One-time; cached as so-<repo>.index.
build_so_index() {  # $1=repo
    local repo="$1" fd="$PKG_CACHE/db/files-$repo" idx="$PKG_CACHE/db/so-$repo.index"
    [[ -s "$idx" ]] && return 0
    info "Building soname index for $repo (one-time) ..."
    mkdir -p "$fd"
    bsdtar -C "$fd" -xf "$PKG_CACHE/db/$repo.files" '*/files' \
        || die "cannot extract $repo.files"
    awk -F/ '{ d=FILENAME; sub(/\/files$/,"",d); n=split(d,p,"/"); b=$NF;
              if (b ~ /\.so/) print b " " p[n] }' "$fd"/*/files > "$idx" \
        || die "soname index build failed for $repo"
    rm -rf "$fd"
    [[ -s "$idx" ]] || die "soname index for $repo is empty"
}

cmd_sysroot_pkgs() {
    check_toolchain
    local dbdir="$PKG_CACHE/db" repo ext f name
    mkdir -p "$dbdir" "$PKG_CACHE/packages"

    # 1. Sync the repo dbs; build the soname indexes for soname -> package.
    for repo in core extra; do
        for ext in db files; do
            [[ -s "$dbdir/$repo.$ext" ]] \
                || curl -fsSLo "$dbdir/$repo.$ext" "$ALARM_MIRROR/$repo/$repo.$ext" \
                || die "cannot fetch $ALARM_MIRROR/$repo/$repo.$ext — check ALARM_MIRROR"
        done
        [[ -d "$dbdir/$repo" ]] || { mkdir -p "$dbdir/$repo"; bsdtar -xf "$dbdir/$repo.db" -C "$dbdir/$repo"; }
        build_so_index "$repo"
    done

    # 2. Restore everything already cached (makes re-runs cheap and
    #    idempotent), then the seed packages. $SYSROOT is not wiped: it may
    #    share the toolchain's directory (/usr/aarch64-linux-gnu).
    info "Refreshing sudo credentials (one prompt at most) ..."
    sudo -v 2>/dev/null || true
    sudo mkdir -p "$SYSROOT/usr"
    info "Restoring cached packages into $SYSROOT ..."
    for f in "$PKG_CACHE/packages"/*.pkg.tar.xz; do
        [[ -s "$f" ]] || continue
        sudo bsdtar -xf "$f" -C "$SYSROOT" \
            --exclude '.PKGINFO' --exclude '.MTREE' --exclude '.BUILDINFO' || true
    done
    info "Fetching seed packages ..."
    while IFS= read -r name; do
        ensure_pkg "$name" || true
    done < <(sysroot_seed_pkgs)

    # 3. Fill transitive runtime libraries: collect SONAME (present) and
    #    DT_NEEDED (required) of every sysroot lib, resolve the missing ones
    #    via the indexes, fetch, repeat until closure.
    local -A toolchain_provides=([libstdc++.so.6]=1 [libgcc_s.so.1]=1 [libatomic.so.1]=1)
    local -A unresolved=() present=() needed=()
    local line m loc
    local -a missing
    local iter=0
    while (( iter < 12 )); do
        present=(); needed=()
        while IFS= read -r -d '' f; do
            while IFS= read -r line; do
                case "$line" in
                    "N "*) needed["${line#N }"]=1 ;;
                    "S "*) present["${line#S }"]=1 ;;
                esac
            done < <(aarch64-linux-gnu-readelf -d "$f" 2>/dev/null \
                     | sed -n -e 's/.*Shared library: \[\(.*\)\]/N \1/p' \
                               -e 's/.*Library soname: \[\(.*\)\]/S \1/p')
        done < <(find "$SYSROOT/usr/lib" "$SYSROOT/lib" \
                     \( -name '*.so' -o -name '*.so.*' \) -type f -print0 2>/dev/null)
        missing=()
        for m in "${!needed[@]}"; do
            [[ -n "${present[$m]:-}" || -n "${toolchain_provides[$m]:-}" \
               || -n "${unresolved[$m]:-}" ]] && continue
            missing+=("$m")
        done
        (( ${#missing[@]} )) || break
        for m in "${missing[@]}"; do
            loc=$(idx_lookup "$m") || {
                unresolved[$m]=1
                warn "no package provides $m — leaving it to the toolchain fallback"
                continue
            }
            pkg_fetch_extract "${loc% *}" "${loc#* }" \
                || { unresolved[$m]=1; warn "fetch/extract failed for '$m'"; }
        done
        (( ++iter ))
    done

    # 4. Validate what the build needs.
    check_sysroot
    info "Sysroot ready: $SYSROOT (from $ALARM_MIRROR)"
}

cmd_pkg() {
    check_toolchain
    check_sysroot
    cd "$REPODIR"
    makepkg -f "$@"
}

cmd_native() {
    cd "$REPODIR"
    env -u CROSS_COMPILE makepkg -f "$@"
}

cmd_deploy() {
    need_board deploy
    # Find the newest built package per split package (works for any
    # PHP_VERSION, incl. several versions built side by side).
    local name f files=()
    for name in "${SPLIT_PKGS[@]}"; do
        f=$(ls -1t "$REPODIR/$name-"*.pkg.tar.zst 2>/dev/null | head -n1)
        [[ -n "$f" ]] || die "missing $name package — run first:  ./build-php.sh pkg"
        files+=("$f")
    done

    info "Copying ${#files[@]} packages to $BOARD:/tmp/"
    scp "${SCP_PORT[@]+"${SCP_PORT[@]}"}" "${files[@]}" "$BOARD:/tmp/"

    local remote=()
    for f in "${files[@]}"; do remote+=("/tmp/$(basename "$f")"); done
    ssh -t "${SSH_PORT[@]+"${SSH_PORT[@]}"}" "$BOARD" "sudo pacman -U --noconfirm ${remote[*]}"

    cat <<EOF

:: Installed on $BOARD. Next steps there:

     sudo systemctl enable --now php-fpm

     # Point your web server at the php-fpm unix socket, e.g. for Apache
     # (mod_proxy + mod_proxy_fcgi loaded):
     #   <FilesMatch \.php$>
     #       SetHandler "proxy:fcgi://unix:/run/php-fpm/php-fpm.sock"
     #   </FilesMatch>
     # (nginx: fastcgi_pass unix:/run/php-fpm/php-fpm.sock;)
     sudo systemctl restart <your web server>    # e.g. httpd, nginx

     php -v && php -m
     sudo -u http php /path/to/app/cli.php       # e.g. Nextcloud: occ status

   If pacman reports missing dependencies, install them on the board first.
EOF
}

cmd_all() {
    cmd_pkg "$@"
    cmd_deploy
}

main() {
    local cmd="${1:-pkg}"
    [[ $# -gt 0 ]] && shift
    case "$cmd" in
        sysroot) cmd_sysroot "$@" ;;
        deps)    cmd_deps ;;
        pkg)     cmd_pkg "$@" ;;
        native)  cmd_native ;;
        deploy)  cmd_deploy ;;
        all)     cmd_all "$@" ;;
        -h|--help|help) usage ;;
        *) die "unknown command: $cmd (see --help)" ;;
    esac
}

main "$@"
