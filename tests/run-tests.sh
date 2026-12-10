#!/usr/bin/env bash

set -Eeuo pipefail

TEST_ROOT=$(mktemp -d /tmp/dts2aac-tests.XXXXXXXX)
trap 'rm -rf -- "$TEST_ROOT"' EXIT

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
SRC="$REPO_ROOT/dts2aac.sh"
ASSETS="$TEST_ROOT/assets"

test_log() {
    printf '[tests] %s\n' "$*"
}

fail() {
    printf '[tests] error: %s\n' "$*" >&2
    exit 1
}

require_command() {
    command -v "$1" >/dev/null 2>&1 || fail "required command not found: $1"
}

assert_eq() {
    local actual="$1"
    local expected="$2"
    local message="$3"
    if [[ "$actual" != "$expected" ]]; then
        fail "$message: expected <$expected>, got <$actual>"
    fi
    test_log "ok: $message"
}

assert_file_exists() {
    local path="$1"
    local message="$2"
    [[ -f "$path" ]] || fail "$message: file not found: $path"
    test_log "ok: $message"
}

audio_summary() {
    mkvmerge -J "$1" | jq -r '[.tracks[] | select(.type == "audio") | [.properties.language, .codec, (.properties.default_track|tostring)] | join(":")] | join(",")'
}

prepare_variant() {
    local directory="$1"
    shift
    mkdir -p "$directory"
    cp "$SRC" "$directory/dts2aac.sh"
    python3 - "$directory/dts2aac.sh" "$@" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
content = path.read_text()
for spec in sys.argv[2:]:
    old, new = spec.split('=>', 1)
    if old not in content:
        raise SystemExit(f'missing replacement source: {old}')
    content = content.replace(old, new, 1)
path.write_text(content)
PY
}

generate_assets() {
    mkdir -p "$ASSETS"
    cd "$ASSETS"

    ffmpeg -y -hide_banner -loglevel error \
        -f lavfi -i testsrc=size=128x96:rate=5:duration=1 \
        -c:v mpeg4 -an video.mkv

    local spec
    for spec in 'eng 440' 'ger 550' 'jpn 660' 'fra 770'; do
        local language frequency
        read -r language frequency <<<"$spec"
        ffmpeg -y -hide_banner -loglevel error \
            -f lavfi -i "sine=frequency=$frequency:duration=1" \
            -c:a ac3 "$language.ac3"
    done

    ffmpeg -y -hide_banner -loglevel error \
        -f lavfi -i sine=frequency=440:duration=1 \
        -c:a aac -b:a 96k eng.aac
    ffmpeg -y -hide_banner -loglevel error \
        -f lavfi -i sine=frequency=440:duration=1 \
        -c:a flac ger.flac

    printf '1\n00:00:00,000 --> 00:00:00,500\ntest subtitle\n' > ger.srt

    mkvmerge -q -o multi.AC3.mkv video.mkv \
        --language 0:eng --default-track-flag 0:no eng.ac3 \
        --language 0:ger --default-track-flag 0:yes ger.ac3 \
        --language 0:jpn --default-track-flag 0:no jpn.ac3

    mkvmerge -q -o four.AC3.mkv video.mkv \
        --language 0:eng --default-track-flag 0:no eng.ac3 \
        --language 0:ger --default-track-flag 0:yes ger.ac3 \
        --language 0:jpn --default-track-flag 0:no jpn.ac3 \
        --language 0:fra --default-track-flag 0:no fra.ac3

    mkvmerge -q -o mixed.AC3.mkv video.mkv \
        --language 0:eng --default-track-flag 0:no eng.aac \
        --language 0:ger --default-track-flag 0:yes ger.ac3

    mkvmerge -q -o retained-order.AC3.mkv \
        --track-order 0:0,1:0,2:0,3:0,4:0,5:0 \
        video.mkv \
        --language 0:jpn --default-track-flag 0:no eng.aac \
        --language 0:ger --default-track-flag 0:yes ger.ac3 \
        --language 0:ger --default-track-flag 0:no ger.srt \
        --language 0:eng --default-track-flag 0:no eng.aac \
        --language 0:fra --default-track-flag 0:no fra.ac3

    mkvmerge -q -o engonly.AC3.mkv video.mkv \
        --language 0:eng --default-track-flag 0:yes eng.ac3

    mkvmerge -q -o jpnfirst.AC3.mkv video.mkv \
        --language 0:jpn --default-track-flag 0:yes jpn.ac3 \
        --language 0:ger --default-track-flag 0:yes ger.ac3

    mkvmerge -q -o flags.AC3.mkv video.mkv \
        --language 0:ger --track-name 0:'German Déjà' --default-track-flag 0:yes \
        --forced-display-flag 0:yes --hearing-impaired-flag 0:yes \
        --visual-impaired-flag 0:yes --text-descriptions-flag 0:yes \
        --original-flag 0:yes --commentary-flag 0:yes ger.ac3

    mkvmerge -q -o aacname.FLAC.mkv video.mkv \
        --language 0:ger --default-track-flag 0:yes ger.flac
}

test_automatic_names() {
    test_log 'testing automatic codec filename replacement'
    awk '/^validate_config$/ { exit } { print }' "$SRC" > "$TEST_ROOT/functions.sh"
    # shellcheck source=/dev/null
    # shellcheck disable=SC1091
    source "$TEST_ROOT/functions.sh"
    # shellcheck disable=SC2034
    OUTPUT_EXT=m4a

    check_name() {
        local input="$1"
        local expected="$2"
        shift 2
        local actual
        actual=$(automatic_output_name "$input" "$@")
        assert_eq "$actual" "$expected" "automatic name for $input"
    }

    check_name 'Movie.FLAC.mkv' 'Movie.AAC.mkv' A_FLAC
    check_name 'Movie.flac.1080p.mkv' 'Movie.AAC.1080p.mkv' A_FLAC
    check_name 'Movie.DTS.mkv' 'Movie.AAC.mkv' A_DTS
    check_name 'Movie.DTS-HD.MA.2024.mkv' 'Movie.AAC.2024.mkv' A_DTS
    check_name 'Movie.DTSHD.2024.mkv' 'Movie.AAC.2024.mkv' A_DTS
    check_name 'Movie.TrueHD.Atmos.2024.mkv' 'Movie.AAC.2024.mkv' A_TRUEHD
    check_name 'Movie.E-AC3.2024.mkv' 'Movie.AAC.2024.mkv' A_EAC3
    check_name 'Movie.AC3.2024.mkv' 'Movie.AAC.2024.mkv' A_AC3
    check_name 'Movie.PCM.DTS.2024.mkv' 'Movie.AAC.2024.mkv' A_PCM A_DTS
    check_name 'MovieDTStest.mkv' 'MovieDTStest.mkv' A_DTS
    check_name 'Movie.FLAC.MKV' 'Movie.AAC.mkv' A_FLAC
    check_name 'äöü.FLAC.mkv' 'äöü.AAC.mkv' A_FLAC
}

test_language_filtering() {
    test_log 'testing language filtering'

    local case_dir="$TEST_ROOT/lang-skip"
    prepare_variant "$case_dir" \
        'OUTPUT_EXT="m4a"=>OUTPUT_EXT="flac"' \
        'SKIP_CONVERSION_LANGUAGES=()=>SKIP_CONVERSION_LANGUAGES=("eng")'
    cp "$ASSETS/multi.AC3.mkv" "$case_dir/"
    cd "$case_dir"
    bash ./dts2aac.sh multi.AC3.mkv >run.log 2>&1
    assert_eq "$(audio_summary output/multi.FLAC.mkv)" \
        'eng:AC-3:false,ger:FLAC:true,jpn:FLAC:false' \
        'SKIP_CONVERSION_LANGUAGES retains the skipped source track'

    case_dir="$TEST_ROOT/lang-drop"
    prepare_variant "$case_dir" \
        'OUTPUT_EXT="m4a"=>OUTPUT_EXT="flac"' \
        'DROP_LANGUAGES=()=>DROP_LANGUAGES=("eng")'
    cp "$ASSETS/multi.AC3.mkv" "$case_dir/"
    cd "$case_dir"
    bash ./dts2aac.sh multi.AC3.mkv >run.log 2>&1
    assert_eq "$(audio_summary output/multi.FLAC.mkv)" \
        'ger:FLAC:true,jpn:FLAC:false' \
        'DROP_LANGUAGES removes matching convertible tracks'

    case_dir="$TEST_ROOT/lang-drop-aac"
    prepare_variant "$case_dir" \
        'OUTPUT_EXT="m4a"=>OUTPUT_EXT="flac"' \
        'DROP_LANGUAGES=()=>DROP_LANGUAGES=("eng")'
    cp "$ASSETS/mixed.AC3.mkv" "$case_dir/"
    cd "$case_dir"
    bash ./dts2aac.sh mixed.AC3.mkv >run.log 2>&1
    assert_eq "$(audio_summary output/mixed.FLAC.mkv)" \
        'ger:FLAC:true' \
        'DROP_LANGUAGES also removes non-converted audio codecs'

    case_dir="$TEST_ROOT/lang-drop-all"
    prepare_variant "$case_dir" \
        'OUTPUT_EXT="m4a"=>OUTPUT_EXT="flac"' \
        'DROP_LANGUAGES=()=>DROP_LANGUAGES=("eng")'
    cp "$ASSETS/engonly.AC3.mkv" "$case_dir/"
    cd "$case_dir"
    bash ./dts2aac.sh engonly.AC3.mkv >run.log 2>&1
    assert_eq "$(audio_summary output/engonly.AC3.mkv)" '' 'mux-only dropping can remove all audio'
    grep -q 'DROP_LANGUAGES removes all audio' run.log || fail 'missing all-audio drop warning'
    test_log 'ok: mux-only drop warning'

    case_dir="$TEST_ROOT/lang-skip-all"
    prepare_variant "$case_dir" \
        'OUTPUT_EXT="m4a"=>OUTPUT_EXT="flac"' \
        'SKIP_CONVERSION_LANGUAGES=()=>SKIP_CONVERSION_LANGUAGES=("eng")'
    cp "$ASSETS/engonly.AC3.mkv" "$case_dir/"
    cd "$case_dir"
    bash ./dts2aac.sh engonly.AC3.mkv >run.log 2>&1
    [[ ! -e output/engonly.FLAC.mkv ]] || fail 'skip-all unexpectedly produced an output file'
    test_log 'ok: skipping every conversion is a no-op'

    case_dir="$TEST_ROOT/lang-overlap"
    prepare_variant "$case_dir" \
        'OUTPUT_EXT="m4a"=>OUTPUT_EXT="flac"' \
        'SKIP_CONVERSION_LANGUAGES=()=>SKIP_CONVERSION_LANGUAGES=("eng")' \
        'DROP_LANGUAGES=()=>DROP_LANGUAGES=("eng")'
    cp "$ASSETS/multi.AC3.mkv" "$case_dir/"
    cd "$case_dir"
    if bash ./dts2aac.sh multi.AC3.mkv >run.log 2>&1; then
        fail 'contradictory language configuration unexpectedly succeeded'
    fi
    grep -q 'cannot be in both' run.log || fail 'missing overlap validation error'
    test_log 'ok: overlapping language configuration is rejected'
}

test_metadata_and_tracks() {
    test_log 'testing metadata, default-track handling, and retained tracks'

    local case_dir="$TEST_ROOT/metadata"
    prepare_variant "$case_dir" 'OUTPUT_EXT="m4a"=>OUTPUT_EXT="flac"'
    cp "$ASSETS/flags.AC3.mkv" "$case_dir/"
    cd "$case_dir"
    bash ./dts2aac.sh flags.AC3.mkv >run.log 2>&1
    local metadata
    metadata=$(mkvmerge -J output/flags.FLAC.mkv | jq -r '.tracks[] | select(.type == "audio") | [
        .properties.language,
        .properties.track_name,
        (.properties.default_track|tostring),
        (.properties.forced_track|tostring),
        (.properties.flag_hearing_impaired|tostring),
        (.properties.flag_visual_impaired|tostring),
        (.properties.flag_text_descriptions|tostring),
        (.properties.flag_original|tostring),
        (.properties.flag_commentary|tostring)
    ] | join("|")')
    assert_eq "$metadata" 'ger|German Déjà|true|true|true|true|true|true|true' 'audio metadata and accessibility flags are preserved'

    case_dir="$TEST_ROOT/default-order"
    prepare_variant "$case_dir" 'OUTPUT_EXT="m4a"=>OUTPUT_EXT="flac"'
    cp "$ASSETS/jpnfirst.AC3.mkv" "$case_dir/"
    cd "$case_dir"
    bash ./dts2aac.sh jpnfirst.AC3.mkv >run.log 2>&1
    assert_eq "$(audio_summary output/jpnfirst.FLAC.mkv)" \
        'jpn:FLAC:false,ger:FLAC:true' \
        'DEFAULT_TRACK selects German even when Japanese is first'

    case_dir="$TEST_ROOT/retained-aac"
    prepare_variant "$case_dir" 'OUTPUT_EXT="m4a"=>OUTPUT_EXT="flac"'
    cp "$ASSETS/mixed.AC3.mkv" "$case_dir/"
    cd "$case_dir"
    bash ./dts2aac.sh mixed.AC3.mkv >run.log 2>&1
    assert_eq "$(audio_summary output/mixed.FLAC.mkv)" \
        'eng:AAC:false,ger:FLAC:true' \
        'non-matching audio tracks are retained unchanged'

    case_dir="$TEST_ROOT/track-order"
    prepare_variant "$case_dir" 'OUTPUT_EXT="m4a"=>OUTPUT_EXT="flac"'
    cp "$ASSETS/retained-order.AC3.mkv" "$case_dir/"
    cd "$case_dir"
    bash ./dts2aac.sh retained-order.AC3.mkv >run.log 2>&1
    assert_eq "$(audio_summary output/retained-order.FLAC.mkv)" \
        'jpn:AAC:false,ger:FLAC:true,eng:AAC:false,fre:FLAC:false' \
        'converted replacement tracks retain their original audio positions'
    local full_track_order
    full_track_order=$(mkvmerge -J output/retained-order.FLAC.mkv | jq -r \
        '[.tracks[] | [.type, (.properties.language // "und")] | join(":")] | join(",")')
    assert_eq "$full_track_order" \
        'video:und,audio:jpn,audio:ger,subtitles:ger,audio:eng,audio:fre' \
        'track ordering around non-audio tracks is preserved'
}

test_filenames_and_batch() {
    test_log 'testing difficult filenames, output normalization, idempotence, and batch mode'

    local case_dir="$TEST_ROOT/tricky"
    prepare_variant "$case_dir" 'OUTPUT_EXT="m4a"=>OUTPUT_EXT="flac"'
    local tricky_name='weird [test] * ä ö AC3?.mkv'
    cp "$ASSETS/multi.AC3.mkv" "$case_dir/$tricky_name"
    cd "$case_dir"
    bash ./dts2aac.sh "$tricky_name" >run.log 2>&1
    assert_file_exists 'output/weird [test] * ä ö FLAC?.mkv' 'filename with spaces, glob characters, and Unicode'

    case_dir="$TEST_ROOT/newline"
    prepare_variant "$case_dir" 'OUTPUT_EXT="m4a"=>OUTPUT_EXT="flac"'
    local newline_name=$'line1\nline2.AC3.mkv'
    cp "$ASSETS/multi.AC3.mkv" "$case_dir/$newline_name"
    cd "$case_dir"
    bash ./dts2aac.sh "$newline_name" >run.log 2>&1
    assert_file_exists $'output/line1\nline2.FLAC.mkv' 'filename containing a newline'

    case_dir="$TEST_ROOT/uppercase"
    prepare_variant "$case_dir" 'OUTPUT_EXT="m4a"=>OUTPUT_EXT="flac"'
    cp "$ASSETS/multi.AC3.mkv" "$case_dir/upper.AC3.MKV"
    cd "$case_dir"
    bash ./dts2aac.sh upper.AC3.MKV >run.log 2>&1
    assert_file_exists 'output/upper.FLAC.mkv' 'uppercase input extension is normalized to .mkv'

    case_dir="$TEST_ROOT/idempotent"
    prepare_variant "$case_dir" 'OUTPUT_EXT="m4a"=>OUTPUT_EXT="flac"'
    cp "$ASSETS/multi.AC3.mkv" "$case_dir/"
    cd "$case_dir"
    bash ./dts2aac.sh multi.AC3.mkv >first.log 2>&1
    bash ./dts2aac.sh multi.AC3.mkv >second.log 2>&1
    grep -q 'already exists' second.log || fail 'second run did not skip the existing output'
    test_log 'ok: existing outputs are skipped idempotently'

    case_dir="$TEST_ROOT/batch-success"
    prepare_variant "$case_dir" \
        'OUTPUT_EXT="m4a"=>OUTPUT_EXT="flac"' \
        'JOBS_PARALLEL=8=>JOBS_PARALLEL=2'
    cp "$ASSETS/multi.AC3.mkv" "$case_dir/one.AC3.mkv"
    cp "$ASSETS/multi.AC3.mkv" "$case_dir/two.AC3.mkv"
    cd "$case_dir"
    bash ./dts2aac.sh >run.log 2>&1
    assert_file_exists 'output/one.FLAC.mkv' 'batch mode processes first file'
    assert_file_exists 'output/two.FLAC.mkv' 'batch mode processes second file'

    case_dir="$TEST_ROOT/batch-failure"
    prepare_variant "$case_dir" \
        'OUTPUT_EXT="m4a"=>OUTPUT_EXT="flac"' \
        'JOBS_PARALLEL=8=>JOBS_PARALLEL=2'
    cp "$ASSETS/multi.AC3.mkv" "$case_dir/good.AC3.mkv"
    printf 'not an mkv\n' > "$case_dir/bad.AC3.mkv"
    cd "$case_dir"
    if bash ./dts2aac.sh >run.log 2>&1; then
        fail 'batch mode unexpectedly succeeded despite a corrupt input'
    fi
    grep -q 'one or more batch jobs failed' run.log || fail 'missing batch failure message'
    test_log 'ok: batch mode propagates worker failures'

    case_dir="$TEST_ROOT/collision-explicit"
    prepare_variant "$case_dir" 'OUTPUT_EXT="m4a"=>OUTPUT_EXT="flac"'
    cp "$ASSETS/multi.AC3.mkv" "$case_dir/collision.AC3.mkv"
    cp "$ASSETS/multi.AC3.mkv" "$case_dir/collision.AC3.MKV"
    cd "$case_dir"
    if bash ./dts2aac.sh collision.AC3.mkv collision.AC3.MKV >run.log 2>&1; then
        fail 'explicit output collision unexpectedly succeeded'
    fi
    grep -q 'output filename collision' run.log || fail 'missing explicit collision error'
    [[ ! -e output/collision.FLAC.mkv ]] || fail 'explicit collision produced an output despite failing'
    test_log 'ok: explicit output filename collisions are rejected before conversion'

    case_dir="$TEST_ROOT/collision-batch"
    prepare_variant "$case_dir" \
        'OUTPUT_EXT="m4a"=>OUTPUT_EXT="flac"' \
        'JOBS_PARALLEL=8=>JOBS_PARALLEL=2'
    cp "$ASSETS/multi.AC3.mkv" "$case_dir/collision.AC3.mkv"
    cp "$ASSETS/multi.AC3.mkv" "$case_dir/collision.FLAC.mkv"
    cd "$case_dir"
    if bash ./dts2aac.sh >run.log 2>&1; then
        fail 'batch output collision unexpectedly succeeded'
    fi
    grep -q 'output filename collision' run.log || fail 'missing batch collision error'
    [[ ! -e output/collision.FLAC.mkv ]] || fail 'batch collision produced an output despite failing'
    test_log 'ok: batch output filename collisions are rejected before workers start'
}

test_rf64_wav_option() {
    test_log 'testing RF64-safe WAV conversion arguments'

    local real_ffmpeg
    real_ffmpeg=$(command -v ffmpeg)
    local case_dir="$TEST_ROOT/rf64-args"
    prepare_variant "$case_dir" 'OUTPUT_EXT="m4a"=>OUTPUT_EXT="flac"'
    mkdir -p "$case_dir/bin"
    cat > "$case_dir/bin/ffmpeg" <<SH
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "\${FFMPEG_ARGS_LOG:?}"
exec "$real_ffmpeg" "\$@"
SH
    chmod +x "$case_dir/bin/ffmpeg"
    cp "$ASSETS/aacname.FLAC.mkv" "$case_dir/"
    cd "$case_dir"
    : > ffmpeg-args.log
    FFMPEG_ARGS_LOG="$case_dir/ffmpeg-args.log" PATH="$case_dir/bin:$PATH" \
        bash ./dts2aac.sh aacname.FLAC.mkv >run.log 2>&1
    assert_file_exists 'output/aacname.FLAC.mkv' 'RF64 argument regression conversion output'
    grep -Eq '(^|[[:space:]])-rf64 auto([[:space:]]|$)' ffmpeg-args.log || \
        fail 'ffmpeg WAV conversion did not use -rf64 auto'
    test_log 'ok: ffmpeg WAV conversion uses -rf64 auto'
}

make_fake_flac() {
    local directory="$1"
    local real_flac="$2"
    mkdir -p "$directory/bin"
    cat > "$directory/bin/flac" <<SH
#!/usr/bin/env bash
set -u
log=\${CONCURRENCY_LOG:?}
printf 'start %s %s\n' "\$(date +%s%N)" "\$\$" >> "\$log"
sleep 0.7
"$real_flac" "\$@"
rc=\$?
printf 'end %s %s\n' "\$(date +%s%N)" "\$\$" >> "\$log"
exit "\$rc"
SH
    chmod +x "$directory/bin/flac"
}

max_overlap() {
    python3 - "$1" <<'PY'
import sys

events = []
for line in open(sys.argv[1], encoding='utf-8'):
    kind, timestamp, _pid = line.split()
    events.append((int(timestamp), 1 if kind == 'start' else -1))
events.sort(key=lambda event: (event[0], event[1]))
current = maximum = 0
for _, delta in events:
    current += delta
    maximum = max(maximum, current)
print(maximum)
PY
}

test_conversion_parallelism() {
    test_log 'testing per-file conversion parallelism and failure propagation'

    local real_flac
    real_flac=$(command -v flac)

    run_parallel_case() {
        local name="$1"
        local parallel="$2"
        local expected_max="$3"
        local case_dir="$TEST_ROOT/$name"
        prepare_variant "$case_dir" \
            'OUTPUT_EXT="m4a"=>OUTPUT_EXT="flac"' \
            "TRACKS_PARALLEL=2=>TRACKS_PARALLEL=$parallel"
        cp "$ASSETS/four.AC3.mkv" "$case_dir/"
        make_fake_flac "$case_dir" "$real_flac"
        cd "$case_dir"
        : > concurrency.log
        CONCURRENCY_LOG="$case_dir/concurrency.log" PATH="$case_dir/bin:$PATH" \
            bash ./dts2aac.sh four.AC3.mkv >run.log 2>&1
        local actual
        actual=$(max_overlap concurrency.log)
        assert_eq "$actual" "$expected_max" "TRACKS_PARALLEL=$parallel maximum encoder overlap"
        assert_file_exists 'output/four.FLAC.mkv' "TRACKS_PARALLEL=$parallel output"
    }

    run_parallel_case parallel-one 1 1
    run_parallel_case parallel-two 2 2

    local case_dir="$TEST_ROOT/conversion-failure"
    prepare_variant "$case_dir" \
        'OUTPUT_EXT="m4a"=>OUTPUT_EXT="flac"' \
        'TRACKS_PARALLEL=2=>TRACKS_PARALLEL=2'
    cp "$ASSETS/four.AC3.mkv" "$case_dir/"
    mkdir -p "$case_dir/bin"
    cat > "$case_dir/bin/flac" <<SH
#!/usr/bin/env bash
set -u
original_args=("\$@")
out=''
while ((\$#)); do
    if [[ "\$1" == '-o' ]]; then
        shift
        out="\$1"
    fi
    shift || break
done
if [[ "\$out" == */2.flac ]]; then
    echo 'deliberate test failure' >&2
    exit 1
fi
exec "$real_flac" "\${original_args[@]}"
SH
    chmod +x "$case_dir/bin/flac"
    cd "$case_dir"
    if PATH="$case_dir/bin:$PATH" bash ./dts2aac.sh four.AC3.mkv >run.log 2>&1; then
        fail 'conversion failure unexpectedly succeeded'
    fi
    [[ ! -e output/four.FLAC.mkv ]] || fail 'conversion failure left a final output behind'
    [[ -z "$(find output -maxdepth 1 -name '.fixtmp.*' -print -quit 2>/dev/null)" ]] || fail 'conversion failure left a temporary directory behind'
    grep -q 'one or more audio conversions failed' run.log || fail 'missing conversion failure message'
    test_log 'ok: conversion failure propagates and temporary files are cleaned'
}

test_fake_qaac_aac_output() {
    test_log 'testing AAC output path with a controlled qaac shim'

    local case_dir="$TEST_ROOT/fake-qaac"
    prepare_variant "$case_dir"
    mkdir -p "$case_dir/bin" "$case_dir/qaac"
    : > "$case_dir/qaac/qaac.exe"
    cat > "$case_dir/bin/wine" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'wine\n' >> calls.log
out=''
input=''
while (($#)); do
    case "$1" in
        -o)
            shift
            out="${1:?missing output after -o}"
            ;;
        -*)
            ;;
        *)
            input="$1"
            ;;
    esac
    shift
done
[[ -n "$out" && -n "$input" ]] || exit 2
ffmpeg -hide_banner -loglevel error -nostdin -y -i "$input" -c:a aac -b:a 192k "$out"
SH
    chmod +x "$case_dir/bin/wine"
    cat > "$case_dir/bin/wineboot" <<'SH'
#!/usr/bin/env bash
printf 'wineboot\n' >> calls.log
exit 0
SH
    chmod +x "$case_dir/bin/wineboot"
    cp "$ASSETS/aacname.FLAC.mkv" "$case_dir/"
    cd "$case_dir"
    PATH="$case_dir/bin:$PATH" QAAC_PATH="$case_dir/qaac/qaac.exe" \
        WINEPREFIX="$case_dir/wineprefix" \
        bash ./dts2aac.sh aacname.FLAC.mkv >run.log 2>&1
    assert_file_exists 'output/aacname.AAC.mkv' 'FLAC filename token is replaced automatically in AAC mode'
    assert_eq "$(audio_summary output/aacname.AAC.mkv)" 'ger:AAC:true' 'AAC output track is muxed correctly'
    assert_eq "$(head -n 1 calls.log)" 'wineboot' 'Wine prefix is initialized before encoding'
}


test_fake_native_qaac_aac_output() {
    test_log 'testing AAC output path with a controlled native qaac shim'

    local case_dir="$TEST_ROOT/fake-native-qaac"
    prepare_variant "$case_dir"
    mkdir -p "$case_dir/bin"
    cat > "$case_dir/bin/wine" <<'SH'
#!/usr/bin/env bash
echo 'wine must not be used by the native backend' >&2
exit 99
SH
    cat > "$case_dir/bin/wineboot" <<'SH'
#!/usr/bin/env bash
echo 'wineboot must not be used by the native backend' >&2
exit 99
SH
    chmod +x "$case_dir/bin/wine" "$case_dir/bin/wineboot"
    cat > "$case_dir/qaac" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == "--check" ]]; then
    printf 'native-qaac-check\n' >> calls.log
    exit 0
fi
printf 'native-qaac\n' >> calls.log
printf '%s\n' "${QAAC_COREAUDIO_DIR:-missing}" > coreaudio-dir.log
out=''
input=''
while (($#)); do
    case "$1" in
        -o)
            shift
            out="${1:?missing output after -o}"
            ;;
        -*)
            ;;
        *)
            input="$1"
            ;;
    esac
    shift
done
[[ -n "$out" && -n "$input" ]] || exit 2
ffmpeg -hide_banner -loglevel error -nostdin -y -i "$input" -c:a aac -b:a 192k "$out"
SH
    chmod +x "$case_dir/qaac"
    cp "$ASSETS/aacname.FLAC.mkv" "$case_dir/"
    cd "$case_dir"
    PATH="$case_dir/bin:$PATH" QAAC_BACKEND=native QAAC_PATH="$case_dir/qaac" \
        bash ./dts2aac.sh aacname.FLAC.mkv >run.log 2>&1
    assert_file_exists 'output/aacname.AAC.mkv' 'native qaac output is muxed correctly'
    assert_eq "$(audio_summary output/aacname.AAC.mkv)" 'ger:AAC:true' 'native AAC output track codec'
    assert_eq "$(head -n 1 calls.log)" 'native-qaac-check' 'native qaac runtime is checked before encoding'
    assert_eq "$(tail -n 1 calls.log)" 'native-qaac' 'native qaac shim is invoked'
    assert_eq "$(cat coreaudio-dir.log)" "$case_dir" 'native backend derives QAAC_COREAUDIO_DIR from QAAC_PATH'
}

main() {
    for cmd in ffmpeg mkvmerge mkvextract jq flac python3 base64 xargs flock; do
        require_command "$cmd"
    done
    bash -n "$SRC"

    generate_assets
    test_automatic_names
    test_language_filtering
    test_metadata_and_tracks
    test_filenames_and_batch
    test_rf64_wav_option
    test_conversion_parallelism
    test_fake_qaac_aac_output
    test_fake_native_qaac_aac_output
    test_log 'all tests passed'
}

main "$@"
