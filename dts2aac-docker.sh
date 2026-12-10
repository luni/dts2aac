#!/usr/bin/env bash

set -Eeuo pipefail

log() {
    printf '[dts2aac-docker.sh] %s\n' "$*" >&2
}

die() {
    log "error: $*"
    exit 1
}

usage() {
    cat <<'EOF'
Usage: ./dts2aac-docker.sh [--build] [DTS2AAC_ARGUMENTS...]

Run dts2aac.sh in the local dts2aac Docker image. Invoke from the directory
containing the input .mkv files; that directory is mounted at /media.

Options:
  --build     build or rebuild the image, then exit
  -h, --help  show this help

Environment:
  DTS2AAC_IMAGE  image name to use, default: dts2aac:latest
  QAAC_HOST_DIR  host directory containing qaac.exe and its DLLs,
                 default: ~/.wine/drive_c/qaac
EOF
}

require_command() {
    command -v "$1" >/dev/null 2>&1 || die "required command not found: $1"
}

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
image_name="${DTS2AAC_IMAGE:-dts2aac:latest}"
qaac_host_dir="${QAAC_HOST_DIR:-$HOME/.wine/drive_c/qaac}"

build_image() {
    require_command docker
    log "building image $image_name"
    docker build --file "$script_dir/Dockerfile" --tag "$image_name" "$script_dir"
}

while (( $# > 0 )); do
    case "$1" in
        --build)
            build_image
            exit 0
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        --)
            shift
            break
            ;;
        *)
            break
            ;;
    esac
    shift
done

require_command docker
[[ -d "$qaac_host_dir" ]] || die "qaac host directory not found: $qaac_host_dir"
[[ -f "$qaac_host_dir/qaac.exe" ]] || die "qaac.exe not found in: $qaac_host_dir"

if ! docker image inspect "$image_name" >/dev/null 2>&1; then
    build_image
fi

cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}/dts2aac/wineprefix"
mkdir -p -- "$cache_dir"

docker_args=(
    run
    --rm
    --init
    --network none
    --cap-drop ALL
    --security-opt no-new-privileges
    --user "$(id -u):$(id -g)"
    -e HOME=/tmp
    -e WINEPREFIX=/wineprefix
    -e QAAC_PATH=/opt/qaac/qaac.exe
    -v "$cache_dir:/wineprefix"
    -v "$qaac_host_dir:/opt/qaac:ro"
    -v "$PWD:/media"
    -w /media
)

exec docker "${docker_args[@]}" "$image_name" "$@"
