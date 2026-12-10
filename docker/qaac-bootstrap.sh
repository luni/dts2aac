#!/usr/bin/env bash

set -Eeuo pipefail

readonly QAAC_VERSION="3.07"
readonly QAAC_URL="https://github.com/nu774/qaac/releases/download/v${QAAC_VERSION}/qaac_${QAAC_VERSION}.zip"
readonly QAAC_SHA256="1fb3ab4aa81725e2607ac1b31afa0e13d2617ee6eb5900f5070c092f5271cbb3"

readonly QTFILES_VERSION="12.13.9.1"
readonly QTFILES_URL="https://github.com/AnimMouse/QTFiles/releases/download/v${QTFILES_VERSION}/QTfiles64.7z"
readonly QTFILES_SHA256="a81ac9146e8daec8c681e1c8d49548a950f62bb5fe44bdcdaca5aabe3afb3b8f"

bootstrap_revision=$(sha256sum < "$0")
bootstrap_revision=${bootstrap_revision%% *}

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

runtime_complete() {
    local runtime_dir="$1"

    [[ -f "$runtime_dir/qaac64.exe" ]] || return 1
    [[ -f "$runtime_dir/QTfiles64/CoreAudioToolbox.dll" ]] || return 1
    [[ -f "$runtime_dir/.bootstrap-info" ]] || return 1
    grep -qx "bootstrap_revision=$bootstrap_revision" "$runtime_dir/.bootstrap-info"
}

publish_current() {
    local target_dir="$1"
    local current_link="$target_dir/current"
    local temporary_link="$target_dir/.current.tmp"

    if [[ -e "$current_link" && ! -L "$current_link" ]]; then
        die "managed runtime path is not a symlink: $current_link"
    fi

    rm -f -- "$temporary_link"
    ln -s -- "revisions/$bootstrap_revision" "$temporary_link"
    mv -T -- "$temporary_link" "$current_link"
}

target_dir="${1:-/qaac}"
mkdir -p -- "$target_dir"
[[ -d "$target_dir" ]] || die "target directory not found: $target_dir"

exec 9>"$target_dir/.bootstrap.lock"
flock -x 9

chmod 700 "$target_dir"
revisions_dir="$target_dir/revisions"
mkdir -p -- "$revisions_dir"
chmod 700 "$revisions_dir"

revision_dir="$revisions_dir/$bootstrap_revision"
current_link="$target_dir/current"

if [[ -L "$current_link" ]]; then
    current_target=$(readlink -- "$current_link")
    if [[ "$current_target" == "revisions/$bootstrap_revision" ]] && runtime_complete "$revision_dir"; then
        log "qaac runtime is already present in $revision_dir"
        exit 0
    fi
fi

if runtime_complete "$revision_dir"; then
    publish_current "$target_dir"
    log "qaac runtime is already present in $revision_dir"
    exit 0
fi

tmp_dir=$(mktemp -d /tmp/qaac-bootstrap.XXXXXX)
trap 'rm -rf -- "$tmp_dir"' EXIT

log "downloading qaac $QAAC_VERSION"
download "$QAAC_URL" "$tmp_dir/qaac.zip" "$QAAC_SHA256"

log "downloading QTFiles64 $QTFILES_VERSION"
download "$QTFILES_URL" "$tmp_dir/QTfiles64.7z" "$QTFILES_SHA256"

mkdir -p -- "$tmp_dir/qaac" "$tmp_dir/qtfiles"
unzip -q -j "$tmp_dir/qaac.zip" 'qaac_*/x64/*' -d "$tmp_dir/qaac"
7z e -y "$tmp_dir/QTfiles64.7z" -o"$tmp_dir/qtfiles" >/dev/null

require_file "$tmp_dir/qaac/qaac64.exe"
require_file "$tmp_dir/qaac/libsoxr64.dll"
require_file "$tmp_dir/qtfiles/ASL.dll"
require_file "$tmp_dir/qtfiles/CoreAudioToolbox.dll"
require_file "$tmp_dir/qtfiles/CoreFoundation.dll"
require_file "$tmp_dir/qtfiles/icudt62.dll"
require_file "$tmp_dir/qtfiles/libdispatch.dll"
require_file "$tmp_dir/qtfiles/libicuin.dll"
require_file "$tmp_dir/qtfiles/libicuuc.dll"
require_file "$tmp_dir/qtfiles/objc.dll"

chmod -R u=rwX,go= "$tmp_dir/qaac" "$tmp_dir/qtfiles"

staging_dir="$target_dir/.staging"
rm -rf -- "$staging_dir"
mkdir -p -- "$staging_dir"
chmod 700 "$staging_dir"

cp -a -- "$tmp_dir/qaac/." "$staging_dir/"
mkdir -p -- "$staging_dir/QTfiles64"
cp -a -- "$tmp_dir/qtfiles/." "$staging_dir/QTfiles64/"
chmod -R u=rwX,go= "$staging_dir"

cat >"$staging_dir/.bootstrap-info" <<EOF
bootstrap_revision=$bootstrap_revision
qaac_version=$QAAC_VERSION
qtfiles_version=$QTFILES_VERSION
qaac_url=$QAAC_URL
qtfiles_url=$QTFILES_URL
EOF
chmod 600 "$staging_dir/.bootstrap-info"

runtime_complete "$staging_dir" || die "staged qaac runtime is incomplete"

if [[ -e "$revision_dir" || -L "$revision_dir" ]]; then
    if [[ -L "$current_link" ]] && [[ "$(readlink -- "$current_link")" == "revisions/$bootstrap_revision" ]]; then
        die "active managed runtime is incomplete: $revision_dir"
    fi
    rm -rf -- "$revision_dir"
fi

mv -T -- "$staging_dir" "$revision_dir"
publish_current "$target_dir"

log "installed qaac64 $QAAC_VERSION and QTFiles64 $QTFILES_VERSION in $revision_dir"
