#!/usr/bin/env bash

set -Eeuo pipefail

log() {
    printf '[install_deps.sh] %s\n' "$*" >&2
}

die() {
    log "error: $*"
    exit 1
}

usage() {
    cat <<'EOF'
Usage: ./install_deps.sh [--dev] [--no-wine] [--native]

Install Debian/Ubuntu dependencies for dts2aac.sh.

Options:
  --dev       also install dependencies needed for development and tests
  --no-wine   skip Wine, for FLAC-only use or CI environments
  --native    install direct native qaac bootstrap dependencies and skip Wine
  -h, --help  show this help

Without --no-wine or --native on amd64, the i386 architecture is enabled when
necessary so wine32 can be installed for the 32-bit qaac executable.
EOF
}

require_command() {
    command -v "$1" >/dev/null 2>&1 || die "required command not found: $1"
}

as_root() {
    if (( EUID == 0 )); then
        "$@"
    else
        sudo "$@"
    fi
}

install_dev=0
install_wine=1
install_native=0

while (( $# > 0 )); do
    case "$1" in
        --dev)
            install_dev=1
            ;;
        --no-wine)
            install_wine=0
            ;;
        --native)
            install_native=1
            install_wine=0
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            usage >&2
            die "unknown option: $1"
            ;;
    esac
    shift
done

[[ -r /etc/os-release ]] || die "cannot detect operating system: /etc/os-release is missing"
# shellcheck source=/dev/null
. /etc/os-release

case " ${ID:-} ${ID_LIKE:-} " in
    *debian*|*ubuntu*) ;;
    *) die "unsupported operating system; this installer supports Debian and Ubuntu" ;;
esac

require_command apt-get
require_command dpkg
if (( EUID != 0 )); then
    require_command sudo
fi

packages=(
    mkvtoolnix
    ffmpeg
    jq
    flac
    coreutils
    findutils
    util-linux
)

if (( install_dev != 0 )); then
    packages+=(
        shellcheck
        python3
    )
fi

if (( install_native != 0 )); then
    packages+=(
        cabextract
        curl
        p7zip-full
        zstd
    )
fi

enable_i386=0
if (( install_wine != 0 )); then
    packages+=(wine)
    if [[ "$(dpkg --print-architecture)" == "amd64" ]]; then
        packages+=(wine32:i386)
        if ! dpkg --print-foreign-architectures | grep -qx 'i386'; then
            enable_i386=1
        fi
    fi
fi

if (( enable_i386 != 0 )); then
    log "enabling the i386 package architecture for wine32"
    as_root dpkg --add-architecture i386
fi

log "installing packages: ${packages[*]}"
as_root env DEBIAN_FRONTEND=noninteractive apt-get update
as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${packages[@]}"

if (( install_wine != 0 )); then
    log "Wine is installed; install or verify qaac.exe separately and set QAAC_PATH if it is not under ~/.wine/drive_c/qaac/qaac.exe"
fi
if (( install_native != 0 )); then
    log "native bootstrap dependencies are installed; download a qaac-linux release binary and run docker/qaac-bootstrap.sh to assemble the CoreAudio runtime"
fi

log "dependencies installed"
