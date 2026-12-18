#!/usr/bin/env bash
#
# Helper for building the PKGBUILD in this directory for the Rock 5B
# (RK3588, aarch64) from an x86_64 Arch/Artix host — or natively on the board.
#
# Builds the split packages php, php-fpm, php-gd, php-sqlite, php-sodium
# (the upstream Arch/ALARM packaging structure).
#
# Usage:
#   ./build-php.sh sysroot            mirror the board's /usr/{lib,include}
#                                     into the cross sysroot (needs BOARD=...)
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
#   DB_DRIVER      mysql|pgsql|sqlite        (default: mysql)
#   FPM_USER/FPM_GROUP   php-fpm user/group  (default: http)

set -euo pipefail

REPODIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

BOARD="${BOARD:-}"
BOARD_PORT="${BOARD_PORT:-}"
CROSS_COMPILE="${CROSS_COMPILE:-aarch64-linux-gnu-}"
SYSROOT="${SYSROOT:-/usr/${CROSS_COMPILE%-}}"

export CROSS_COMPILE SYSROOT
export DB_DRIVER="${DB_DRIVER:-mysql}"
export FPM_USER="${FPM_USER:-http}"
export FPM_GROUP="${FPM_GROUP:-http}"

SPLIT_PKGS=(php php-fpm php-gd php-sqlite php-sodium)

die()  { printf 'error: %s\n' "$*" >&2; exit 1; }
info() { printf ':: %s\n' "$*"; }

usage() { sed -n '3,25p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }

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
        "$SYSROOT/usr/{lib,include} missing — run first:  BOARD=root@<host> ./build-php.sh sysroot"
    [[ -f "$SYSROOT/usr/include/openssl/ssl.h" || -f "$SYSROOT/usr/include/openssl-3/openssl/ssl.h" ]] || die \
        "$SYSROOT lacks openssl headers — install 'openssl' on the board, then re-run:  BOARD=root@<host> ./build-php.sh sysroot"
    [[ -f "$SYSROOT/usr/include/oniguruma.h" ]] || die \
        "$SYSROOT lacks oniguruma headers — install 'oniguruma' on the board, then re-run:  BOARD=root@<host> ./build-php.sh sysroot"
    [[ -f "$SYSROOT/usr/lib/pkgconfig/sqlite3.pc" ]] || die \
        "$SYSROOT lacks sqlite3 — install 'sqlite' on the board, then re-run:  BOARD=root@<host> ./build-php.sh sysroot"
    [[ -f "$SYSROOT/usr/lib/pkgconfig/libpcre2-8.pc" ]] || die \
        "$SYSROOT lacks pcre2 — install 'pcre2' on the board, then re-run:  BOARD=root@<host> ./build-php.sh sysroot"
    [[ -f "$SYSROOT/usr/lib/pkgconfig/gdlib.pc" ]] || die \
        "$SYSROOT lacks gd — install 'gd' on the board, then re-run:  BOARD=root@<host> ./build-php.sh sysroot"
    [[ -f "$SYSROOT/usr/lib/libc.so.6" && -f "$SYSROOT/usr/lib/ld-linux-aarch64.so.1" ]] || die \
        "$SYSROOT lacks glibc — the board's libc/libm/ld-linux must be in the sysroot, else binaries link against the toolchain's newer glibc and fail on the board. Re-run:  BOARD=root@<host> ./build-php.sh sysroot"
}

cmd_deps() {
    local pkgs=(openssl curl libxml2 icu zlib bzip2 gmp libzip oniguruma
              argon2 libsodium sqlite pcre2 gd readline systemd)
    # postgresql carries the libpq headers needed to build pdo_pgsql
    [[ "$DB_DRIVER" == pgsql ]] && pkgs+=(postgresql)
    info "Install these on the board, then run:  BOARD=root@<host> ./build-php.sh sysroot"
    printf 'sudo pacman -S --needed %s\n' "$(printf '%s ' "${pkgs[@]}")"
}

cmd_sysroot() {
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
    local pkgver pkgrel
    pkgver="$(sed -n 's/^pkgver=\([0-9.][0-9.]*\)$/\1/p' "$REPODIR/PKGBUILD" | head -n1)"
    pkgrel="$(sed -n 's/^pkgrel=\([0-9]\+\)$/\1/p' "$REPODIR/PKGBUILD" | head -n1)"
    [[ -n "$pkgver" && -n "$pkgrel" ]] || die "could not parse pkgver/pkgrel from PKGBUILD"

    local name f files=()
    for name in "${SPLIT_PKGS[@]}"; do
        f="$REPODIR/$name-$pkgver-$pkgrel-aarch64.pkg.tar.zst"
        [[ -f "$f" ]] || die "missing $name package — run first:  ./build-php.sh pkg"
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

     # Apache: make sure mod_proxy and mod_proxy_fcgi are loaded, then point
     # the vhost at the php-fpm unix socket, e.g.:
     #   <FilesMatch \.php$>
     #       SetHandler "proxy:fcgi://unix:/run/php-fpm/php-fpm.sock"
     #   </FilesMatch>
     sudo systemctl restart httpd

     php -v && php -m
     sudo -u http php /path/to/nextcloud/occ status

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
        sysroot) cmd_sysroot ;;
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