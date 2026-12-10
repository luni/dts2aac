#!/usr/bin/env bash

set -Eeuo pipefail

readonly QTFILES_VERSION="12.13.9.1"
readonly QTFILES_URL="https://github.com/AnimMouse/QTFiles/releases/download/v${QTFILES_VERSION}/QTfiles64.7z"
readonly QTFILES_SHA256="a81ac9146e8daec8c681e1c8d49548a950f62bb5fe44bdcdaca5aabe3afb3b8f"
readonly ICU_URL="https://github.com/AnimMouse/QTFiles/releases/download/v${QTFILES_VERSION}/QTfiles64-icudt62.dll.zst"
readonly ICU_SHA256="3b40a2f936b52ae3f94eaf085bfd840069efb9a84108bf9a4e52b1f4c71250ce"
readonly ICU_DLL_SHA256="45688da18174797bbf5df81f3c360af7fd65df5bc8339b0adf19d53a9ce0f001"
readonly MSVC_URL="https://github.com/AnimMouse/QTFiles/releases/download/v${QTFILES_VERSION}/QTfiles64-MSVC.7z"
readonly MSVC_SHA256="3dcc6888507672a27210f9c24568bc5436aef7d72a2d634d4083bbd96fc46daa"

readonly VCREDIST_VERSION="14.0.24123.0"
readonly VCREDIST_URL="https://download.microsoft.com/download/0/6/4/064F84EA-D1DB-4EAA-9A5C-CC2F0FF6A638/vc_redist.x64.exe"
readonly VCREDIST_SHA256="dd479820f34498c706bd61c4e7bdafc18a739e397762d7e16d7ad0b9a4cbd79f"
readonly UCRT_CAB_SHA256="9e626c3a8ff5a31697994ac5ebfe749df96744038e822e65453ed9b2e9d6f73a"
readonly UCRT_DLL_SHA256="7e9425672e6a1e00adab301f372e3d7145d2b8484d4b6823ef13484bdf67b858"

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
        --retry 5 --retry-delay 2 --connect-timeout 20 \
        --output "$output" "$url"
    verify_sha256 "$output" "$expected"
}

require_file() {
    [[ -f "$1" ]] || die "required file missing after extraction: $1"
}

runtime_complete() {
    local runtime_dir="$1"
    local qtfiles_dir="$runtime_dir/QTfiles64"
    local file

    [[ -d "$qtfiles_dir" ]] || return 1
    for file in \
        ASL.dll \
        CoreAudioToolbox.dll \
        CoreFoundation.dll \
        icudt62.dll \
        libdispatch.dll \
        libicuin.dll \
        libicuuc.dll \
        msvcp140.dll \
        objc.dll \
        ucrtbase.dll \
        vcruntime140.dll \
        vcruntime140_1.dll; do
        [[ -f "$qtfiles_dir/$file" ]] || return 1
    done
    local icu_size
    icu_size=$(stat -c %s "$qtfiles_dir/icudt62.dll" 2>/dev/null) || return 1
    [[ "$icu_size" -gt 1000000 ]] || return 1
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
        log "CoreAudio runtime is already present in $revision_dir"
        exit 0
    fi
fi

if runtime_complete "$revision_dir"; then
    publish_current "$target_dir"
    log "CoreAudio runtime is already present in $revision_dir"
    exit 0
fi

tmp_dir=$(mktemp -d /tmp/qaac-bootstrap.XXXXXX)
trap 'rm -rf -- "$tmp_dir"' EXIT

log "downloading QTFiles64 $QTFILES_VERSION"
download "$QTFILES_URL" "$tmp_dir/QTfiles64.7z" "$QTFILES_SHA256"
download "$ICU_URL" "$tmp_dir/icudt62.dll.zst" "$ICU_SHA256"
download "$MSVC_URL" "$tmp_dir/QTfiles64-MSVC.7z" "$MSVC_SHA256"

log "downloading Microsoft Visual C++ redistributable $VCREDIST_VERSION"
download "$VCREDIST_URL" "$tmp_dir/vc_redist.x64.exe" "$VCREDIST_SHA256"

mkdir -p -- "$tmp_dir/qtfiles" "$tmp_dir/msvc" "$tmp_dir/vcredist"
7z e -y "$tmp_dir/QTfiles64.7z" -o"$tmp_dir/qtfiles" >/dev/null
7z e -y "$tmp_dir/QTfiles64-MSVC.7z" -o"$tmp_dir/msvc" >/dev/null
cabextract -q -F a10 -d "$tmp_dir/vcredist" "$tmp_dir/vc_redist.x64.exe"
require_file "$tmp_dir/vcredist/a10"
verify_sha256 "$tmp_dir/vcredist/a10" "$UCRT_CAB_SHA256"
cabextract -q -F ucrtbase.dll -d "$tmp_dir/qtfiles" "$tmp_dir/vcredist/a10"
zstd -q -d -c "$tmp_dir/icudt62.dll.zst" > "$tmp_dir/qtfiles/icudt62.dll"
verify_sha256 "$tmp_dir/qtfiles/icudt62.dll" "$ICU_DLL_SHA256"

cp -- "$tmp_dir/msvc/msvcp140.dll" \
      "$tmp_dir/msvc/vcruntime140.dll" \
      "$tmp_dir/msvc/vcruntime140_1.dll" \
      "$tmp_dir/qtfiles/"
verify_sha256 "$tmp_dir/qtfiles/ucrtbase.dll" "$UCRT_DLL_SHA256"

require_file "$tmp_dir/qtfiles/ASL.dll"
require_file "$tmp_dir/qtfiles/CoreAudioToolbox.dll"
require_file "$tmp_dir/qtfiles/CoreFoundation.dll"
require_file "$tmp_dir/qtfiles/icudt62.dll"
require_file "$tmp_dir/qtfiles/libdispatch.dll"
require_file "$tmp_dir/qtfiles/libicuin.dll"
require_file "$tmp_dir/qtfiles/libicuuc.dll"
require_file "$tmp_dir/qtfiles/msvcp140.dll"
require_file "$tmp_dir/qtfiles/objc.dll"
require_file "$tmp_dir/qtfiles/ucrtbase.dll"
require_file "$tmp_dir/qtfiles/vcruntime140.dll"
require_file "$tmp_dir/qtfiles/vcruntime140_1.dll"

chmod -R u=rwX,go= "$tmp_dir/qtfiles"

staging_dir="$target_dir/.staging"
rm -rf -- "$staging_dir"
mkdir -p -- "$staging_dir/QTfiles64"
chmod 700 "$staging_dir"

cp -a -- "$tmp_dir/qtfiles/." "$staging_dir/QTfiles64/"
chmod -R u=rwX,go= "$staging_dir"

cat >"$staging_dir/.bootstrap-info" <<EOFINFO
bootstrap_revision=$bootstrap_revision
qtfiles_version=$QTFILES_VERSION
vcredist_version=$VCREDIST_VERSION
qtfiles_url=$QTFILES_URL
icu_url=$ICU_URL
msvc_url=$MSVC_URL
vcredist_url=$VCREDIST_URL
EOFINFO
chmod 600 "$staging_dir/.bootstrap-info"

runtime_complete "$staging_dir" || die "staged CoreAudio runtime is incomplete"

if [[ -e "$revision_dir" || -L "$revision_dir" ]]; then
    if [[ -L "$current_link" ]] && [[ "$(readlink -- "$current_link")" == "revisions/$bootstrap_revision" ]]; then
        die "active managed runtime is incomplete: $revision_dir"
    fi
    rm -rf -- "$revision_dir"
fi

mv -T -- "$staging_dir" "$revision_dir"
publish_current "$target_dir"

log "installed CoreAudio runtime QTFiles64 $QTFILES_VERSION in $revision_dir"
