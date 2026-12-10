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
  DTS2AAC_IMAGE      image name to use, default: dts2aac:latest
  DTS2AAC_CACHE_DIR  cache directory, default: ${XDG_CACHE_HOME:-~/.cache}/dts2aac
  QAAC_HOST_DIR      custom host directory containing qaac64.exe and its DLLs;
                     disables the automatic managed download
  QAAC_AUTO_DOWNLOAD set to 0 to disable the automatic qaac runtime download
EOF
}

require_command() {
    command -v "$1" >/dev/null 2>&1 || die "required command not found: $1"
}

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
image_name="${DTS2AAC_IMAGE:-dts2aac:latest}"
expected_build_revision=$(cd "$script_dir" && sha256sum \
    Dockerfile \
    .dockerignore \
    dts2aac.sh \
    docker/qaac-bootstrap.sh | sha256sum)
expected_build_revision=${expected_build_revision%% *}
expected_qaac_bootstrap_revision=$(sha256sum < "$script_dir/docker/qaac-bootstrap.sh")
expected_qaac_bootstrap_revision=${expected_qaac_bootstrap_revision%% *}
cache_root="${DTS2AAC_CACHE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/dts2aac}"
wineprefix_cache="$cache_root/wineprefix64"
managed_qaac_dir="$cache_root/qaac"
qaac_auto_download="${QAAC_AUTO_DOWNLOAD:-1}"

build_image() {
    require_command docker
    log "building image $image_name"
    docker build \
        --build-arg "DTS2AAC_BUILD_REVISION=$expected_build_revision" \
        --file "$script_dir/Dockerfile" \
        --tag "$image_name" \
        "$script_dir"
}

image_build_revision() {
    docker image inspect "$image_name" \
        --format '{{ index .Config.Labels "org.dts2aac.build-revision" }}' 2>/dev/null || true
}

image_is_current() {
    [[ "$(image_build_revision)" == "$expected_build_revision" ]]
}

qaac_ready() {
    local dir="$1"

    [[ -f "$dir/qaac64.exe" ]] || return 1
    [[ -f "$dir/CoreAudioToolbox.dll" || -f "$dir/QTfiles64/CoreAudioToolbox.dll" ]]
}

managed_qaac_ready() {
    local dir="$1"
    local current_link="$dir/current"
    local current_target

    [[ -L "$current_link" ]] || return 1
    current_target=$(readlink -- "$current_link") || return 1
    [[ "$current_target" == "revisions/$expected_qaac_bootstrap_revision" ]] || return 1

    qaac_ready "$current_link" && \
        [[ -f "$current_link/.bootstrap-info" ]] && \
        grep -qx "bootstrap_revision=$expected_qaac_bootstrap_revision" "$current_link/.bootstrap-info"
}

bootstrap_qaac() {
    local target_dir="$1"

    log "downloading the qaac runtime into $target_dir"
    docker run --rm \
        --cap-drop ALL \
        --security-opt no-new-privileges \
        --user "$(id -u):$(id -g)" \
        -e HOME=/tmp \
        -v "$target_dir:/qaac" \
        --entrypoint /usr/local/bin/qaac-bootstrap.sh \
        "$image_name" /qaac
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

[[ "$qaac_auto_download" == "0" || "$qaac_auto_download" == "1" ]] || \
    die "QAAC_AUTO_DOWNLOAD must be 0 or 1, got: $qaac_auto_download"
[[ "$cache_root" = /* ]] || die "DTS2AAC_CACHE_DIR must be an absolute path: $cache_root"
if [[ -n "${QAAC_HOST_DIR:-}" && "$QAAC_HOST_DIR" != /* ]]; then
    die "QAAC_HOST_DIR must be an absolute path: $QAAC_HOST_DIR"
fi

require_command docker

if ! image_is_current; then
    build_image
fi

if [[ -n "${QAAC_HOST_DIR:-}" ]]; then
    qaac_host_dir="$QAAC_HOST_DIR"
    [[ -d "$qaac_host_dir" ]] || die "qaac host directory not found: $qaac_host_dir"
    qaac_ready "$qaac_host_dir" || \
        die "qaac64.exe or CoreAudioToolbox.dll not found in: $qaac_host_dir"
else
    qaac_host_dir="$managed_qaac_dir"
    mkdir -p -- "$qaac_host_dir"

    if ! managed_qaac_ready "$qaac_host_dir"; then
        if [[ "$qaac_auto_download" != "1" ]]; then
            die "qaac runtime is missing from $qaac_host_dir and QAAC_AUTO_DOWNLOAD=0"
        fi
        bootstrap_qaac "$qaac_host_dir"
    fi

    managed_qaac_ready "$qaac_host_dir" || \
        die "qaac runtime bootstrap did not produce a complete installation in: $qaac_host_dir"
fi

qaac_host_dir=$(cd -- "$qaac_host_dir" && pwd -P) || \
    die "could not resolve qaac host directory: $qaac_host_dir"

mkdir -p -- "$wineprefix_cache"

docker_args=(
    run
    --rm
    --init
    --network none
    --cap-drop ALL
    --security-opt no-new-privileges
    --user "$(id -u):$(id -g)"
    -e HOME=/tmp
    -e WINEDEBUG=-all
    -e WINEPREFIX=/wineprefix
    -e QAAC_PATH=/opt/qaac/qaac64.exe
    -v "$wineprefix_cache:/wineprefix"
    -v "$qaac_host_dir:/opt/qaac:ro"
    -v "$PWD:/media"
    -w /media
)

exec docker "${docker_args[@]}" "$image_name" "$@"
