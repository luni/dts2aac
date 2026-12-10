#!/usr/bin/env bash

set -Eeuo pipefail

readonly QAAC_VERSION="3.07"
readonly QAAC_URL="https://github.com/nu774/qaac/releases/download/v${QAAC_VERSION}/qaac_${QAAC_VERSION}.zip"
readonly QAAC_SHA256="1fb3ab4aa81725e2607ac1b31afa0e13d2617ee6eb5900f5070c092f5271cbb3"

readonly QTFILES_VERSION="12.13.9.1"
readonly QTFILES_URL="https://github.com/AnimMouse/QTFiles/releases/download/v${QTFILES_VERSION}/QTfiles.7z"
readonly QTFILES_SHA256="bedacd2ce8d84838f57a79f22f22f6db31c22c3fa734c8bbe988f6b151ce2e01"

log() {
    printf '[qaac-bootstrap] %s\n' "$*" >&2
}

die() {
    log "error: $*"
    exit 1
}

verify_sha256() {
    local file="$1"
    local expected="$2"

    if ! printf '%s  %s\n' "$expected" "$file" | sha256sum --check --status -; then
        die "SHA-256 verification failed for $file"
    fi
}

download() {
    local url="$1"
    local output="$2"
    local expected="$3"

    curl --fail --location --proto '=https' --proto-redir '=https' \
        --retry 3 --retry-delay 2 --connect-timeout 20 \
        --output "$output" "$url"
    verify_sha256 "$output" "$expected"
}

require_file() {
    [[ -f "$1" ]] || die "required file missing after extraction: $1"
}

target_dir="${1:-/qaac}"
mkdir -p -- "$target_dir"
[[ -d "$target_dir" ]] || die "target directory not found: $target_dir"

exec 9>"$target_dir/.bootstrap.lock"
flock -x 9

if [[ -f "$target_dir/qaac.exe" && -f "$target_dir/QTfiles/CoreAudioToolbox.dll" && -f "$target_dir/.bootstrap-info" ]]; then
    log "qaac runtime is already present in $target_dir"
    exit 0
fi

tmp_dir=$(mktemp -d /tmp/qaac-bootstrap.XXXXXX)
trap 'rm -rf -- "$tmp_dir"' EXIT

log "downloading qaac $QAAC_VERSION"
download "$QAAC_URL" "$tmp_dir/qaac.zip" "$QAAC_SHA256"

log "downloading QTFiles $QTFILES_VERSION"
download "$QTFILES_URL" "$tmp_dir/QTfiles.7z" "$QTFILES_SHA256"

mkdir -p -- "$tmp_dir/qaac" "$tmp_dir/qtfiles"
unzip -q -j "$tmp_dir/qaac.zip" 'qaac_*/x86/*' -d "$tmp_dir/qaac"
7z e -y "$tmp_dir/QTfiles.7z" -o"$tmp_dir/qtfiles" >/dev/null

require_file "$tmp_dir/qaac/qaac.exe"
require_file "$tmp_dir/qaac/libsoxr.dll"
require_file "$tmp_dir/qtfiles/ASL.dll"
require_file "$tmp_dir/qtfiles/CoreAudioToolbox.dll"
require_file "$tmp_dir/qtfiles/CoreFoundation.dll"
require_file "$tmp_dir/qtfiles/icudt62.dll"
require_file "$tmp_dir/qtfiles/libdispatch.dll"
require_file "$tmp_dir/qtfiles/libicuin.dll"
require_file "$tmp_dir/qtfiles/libicuuc.dll"
require_file "$tmp_dir/qtfiles/objc.dll"

rm -rf -- "$target_dir/QTfiles"
rm -f -- \
    "$target_dir/qaac.exe" \
    "$target_dir/refalac.exe" \
    "$target_dir/libsoxr.dll" \
    "$target_dir/.bootstrap-info"

cp -a -- "$tmp_dir/qaac/." "$target_dir/"
mkdir -p -- "$target_dir/QTfiles"
cp -a -- "$tmp_dir/qtfiles/." "$target_dir/QTfiles/"

cat >"$target_dir/.bootstrap-info" <<EOF
qaac_version=$QAAC_VERSION
qtfiles_version=$QTFILES_VERSION
qaac_url=$QAAC_URL
qtfiles_url=$QTFILES_URL
EOF

log "installed qaac $QAAC_VERSION and QTFiles $QTFILES_VERSION in $target_dir"
