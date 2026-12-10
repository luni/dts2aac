#!/usr/bin/env bash

set -Eeuo pipefail
shopt -s nullglob

export LC_ALL=C.UTF-8

FILTER_TYPE="A_DTS|A_PCM|A_FLAC|A_EAC3|A_AC3|A_TRUEHD"
FILE_EXT="dts"
DEFAULT_TRACK="ger"
OUTPUT_EXT="m4a"
JOBS_PARALLEL=8
TRACKS_PARALLEL=2
DOWNMIX=0

SKIP_CONVERSION_LANGUAGES=()
DROP_LANGUAGES=()
LANG_OVERRIDE=()
# LANG_OVERRIDE=("ger" "jpn")

QAAC_BACKEND="${QAAC_BACKEND:-wine}"
QAAC_PATH="${QAAC_PATH:-$HOME/.wine/drive_c/qaac/qaac.exe}"

if [[ "${DEBUG:-0}" == "1" ]]; then
    set -x
fi

log() {
    printf '[dts2aac.sh] %s\n' "$*" >&2
}

die() {
    log "error: $*"
    exit 1
}

require_command() {
    command -v "$1" >/dev/null 2>&1 || die "required command not found: $1"
}

language_in_list() {
    local needle="$1"
    shift
    local entry
    for entry in "$@"; do
        [[ "$entry" == "$needle" ]] && return 0
    done
    return 1
}

validate_language_entries() {
    local label="$1"
    shift
    local entry
    for entry in "$@"; do
        [[ -n "$entry" ]] || die "$label entries must not be empty"
    done
}

validate_config() {
    [[ -n "$FILTER_TYPE" ]] || die "FILTER_TYPE must not be empty"
    [[ -n "$FILE_EXT" ]] || die "FILE_EXT must not be empty"
    [[ "$FILE_EXT" =~ ^[A-Za-z0-9._-]+$ ]] || die "FILE_EXT contains unsafe characters: $FILE_EXT"
    [[ "$FILE_EXT" != "$OUTPUT_EXT" ]] || die "FILE_EXT and OUTPUT_EXT must be different"
    [[ "$JOBS_PARALLEL" =~ ^[1-9][0-9]*$ ]] || die "JOBS_PARALLEL must be a positive integer"
    [[ "$TRACKS_PARALLEL" =~ ^[1-9][0-9]*$ ]] || die "TRACKS_PARALLEL must be a positive integer"
    [[ "$DOWNMIX" == "0" || "$DOWNMIX" == "1" ]] || die "DOWNMIX must be 0 or 1"
    case "$QAAC_BACKEND" in
        native|wine) ;;
        *) die "QAAC_BACKEND must be native or wine, got: $QAAC_BACKEND" ;;
    esac
    validate_language_entries "SKIP_CONVERSION_LANGUAGES" "${SKIP_CONVERSION_LANGUAGES[@]}"
    validate_language_entries "DROP_LANGUAGES" "${DROP_LANGUAGES[@]}"

    local dropped_language
    for dropped_language in "${DROP_LANGUAGES[@]}"; do
        if language_in_list "$dropped_language" "${SKIP_CONVERSION_LANGUAGES[@]}"; then
            die "language cannot be in both DROP_LANGUAGES and SKIP_CONVERSION_LANGUAGES: $dropped_language"
        fi
    done
}

check_dependencies() {
    local cmd
    for cmd in mkvmerge mkvextract ffmpeg jq base64 xargs; do
        require_command "$cmd"
    done

    case "$OUTPUT_EXT" in
        m4a)
            case "$QAAC_BACKEND" in
                native)
                    [[ -f "$QAAC_PATH" ]] || die "native qaac executable not found: $QAAC_PATH"
                    [[ -x "$QAAC_PATH" ]] || die "native qaac path is not executable: $QAAC_PATH"
                    ;;
                wine)
                    require_command wine
                    require_command wineboot
                    require_command flock
                    [[ -f "$QAAC_PATH" ]] || die "qaac executable not found: $QAAC_PATH"
                    ;;
            esac
            ;;
        flac)
            require_command flac
            ;;
        *)
            die "OUTPUT_EXT must be m4a or flac, got: $OUTPUT_EXT"
            ;;
    esac
}

initialize_wine_prefix() {
    [[ "$OUTPUT_EXT" == "m4a" && "$QAAC_BACKEND" == "wine" ]] || return 0

    local wine_prefix="${WINEPREFIX:-$HOME/.wine}"
    local lock_file="$wine_prefix/.dts2aac-wineboot.lock"
    local wineboot_output

    mkdir -p -- "$wine_prefix"
    if ! wineboot_output=$(flock -x -o "$lock_file" wineboot --init 2>&1); then
        [[ -z "$wineboot_output" ]] || printf '%s\n' "$wineboot_output" >&2
        die "Wine prefix initialization failed"
    fi
}

native_coreaudio_dir() {
    if [[ -n "${QAAC_COREAUDIO_DIR:-}" ]]; then
        printf '%s\n' "$QAAC_COREAUDIO_DIR"
    else
        dirname -- "$QAAC_PATH"
    fi
}

validate_native_qaac_runtime() {
    [[ "$OUTPUT_EXT" == "m4a" && "$QAAC_BACKEND" == "native" ]] || return 0

    local coreaudio_dir qaac_check_output
    coreaudio_dir=$(native_coreaudio_dir)
    if ! qaac_check_output=$(QAAC_COREAUDIO_DIR="$coreaudio_dir" "$QAAC_PATH" --check 2>&1); then
        [[ -z "$qaac_check_output" ]] || printf '%s\n' "$qaac_check_output" >&2
        die "native qaac runtime initialization failed"
    fi
}

initialize_encoder_runtime() {
    initialize_wine_prefix
    validate_native_qaac_runtime
}

codec_file_extension() {
    case "$1" in
        A_DTS*) printf '%s\n' "dts" ;;
        A_PCM*) printf '%s\n' "wav" ;;
        A_FLAC*) printf '%s\n' "flac" ;;
        A_EAC3*) printf '%s\n' "eac3" ;;
        A_AC3*) printf '%s\n' "ac3" ;;
        A_TRUEHD*) printf '%s\n' "thd" ;;
        *) printf '%s\n' "$FILE_EXT" ;;
    esac
}

output_codec_label() {
    case "$OUTPUT_EXT" in
        m4a) printf '%s\n' "AAC" ;;
        flac) printf '%s\n' "FLAC" ;;
    esac
}

codec_token_keys() {
    case "$1" in
        A_DTS*) printf '%s\n' DTSHDMA DTSX DTSHD DTS ;;
        A_TRUEHD*) printf '%s\n' TRUEHDATMOS TRUEHD ATMOS ;;
        A_EAC3*) printf '%s\n' EAC3ATMOS DDPATMOS EAC3 DDP ATMOS DD ;;
        A_AC3*) printf '%s\n' AC3 DD ;;
        A_FLAC*) printf '%s\n' FLAC ;;
        A_PCM*) printf '%s\n' LPCM PCM WAV ;;
    esac
}

match_codec_token_at() {
    local upper_text="$1"
    local start="$2"
    local canonical="$3"
    local text_length=${#upper_text}
    local token_length=${#canonical}
    local text_pos="$start"
    local token_pos expected

    match_token_end=-1
    for (( token_pos=0; token_pos<token_length; token_pos++ )); do
        expected="${canonical:token_pos:1}"
        if (( token_pos > 0 )); then
            while (( text_pos < text_length )) && [[ ! "${upper_text:text_pos:1}" =~ [[:alnum:]] ]]; do
                text_pos=$((text_pos + 1))
            done
        fi
        if (( text_pos >= text_length )) || [[ "${upper_text:text_pos:1}" != "$expected" ]]; then
            return 1
        fi
        text_pos=$((text_pos + 1))
    done
    if (( text_pos < text_length )) && [[ "${upper_text:text_pos:1}" =~ [[:alnum:]] ]]; then
        return 1
    fi
    match_token_end=$text_pos
    return 0
}

replace_codec_tokens() {
    local text="$1"
    local replacement="$2"
    shift 2
    local -a tokens=("$@")
    if (( ${#tokens[@]} == 0 )); then
        printf '%s\n' "$text"
        return 0
    fi

    local upper_text="${text^^}"
    local result=""
    local pos=0
    local length=${#text}
    local token result_core
    local match_token_end=-1
    local matched

    while (( pos < length )); do
        matched=0
        if (( pos == 0 )) || [[ ! "${upper_text:pos-1:1}" =~ [[:alnum:]] ]]; then
            for token in "${tokens[@]}"; do
                if match_codec_token_at "$upper_text" "$pos" "$token"; then
                    result_core="$result"
                    while [[ "$result_core" =~ [^[:alnum:]]$ ]]; do
                        result_core="${result_core%?}"
                    done
                    if [[ "$result_core" == "$replacement" || "$result_core" =~ [^[:alnum:]]${replacement}$ ]]; then
                        result="$result_core"
                    else
                        result+="$replacement"
                    fi
                    pos=$match_token_end
                    matched=1
                    break
                fi
            done
        fi
        if (( matched == 0 )); then
            result+="${text:pos:1}"
            pos=$((pos + 1))
        fi
    done
    printf '%s\n' "$result"
}

automatic_output_name() {
    local input_basename="$1"
    shift
    local replacement
    replacement=$(output_codec_label)

    local -A wanted_tokens=()
    local -a token_order=(DTSHDMA TRUEHDATMOS EAC3ATMOS DDPATMOS DTSX DTSHD TRUEHD ATMOS EAC3 FLAC LPCM AC3 DDP PCM DTS WAV DD)
    local codec token ordered_token
    for codec in "$@"; do
        while IFS= read -r token; do
            [[ -n "$token" ]] && wanted_tokens["$token"]=1
        done < <(codec_token_keys "$codec")
    done

    local -a rename_tokens=()
    for ordered_token in "${token_order[@]}"; do
        if [[ -n "${wanted_tokens[$ordered_token]+x}" ]]; then
            rename_tokens+=("$ordered_token")
        fi
    done

    local output_stem="$input_basename"
    local stripped_stem="${input_basename%.*}"
    if [[ "$input_basename" == *.* && -n "$stripped_stem" ]]; then
        output_stem="$stripped_stem"
    fi

    if (( ${#rename_tokens[@]} > 0 )); then
        output_stem=$(replace_codec_tokens "$output_stem" "$replacement" "${rename_tokens[@]}")
    fi
    printf '%s.mkv\n' "$output_stem"
}

convert_audio_file() {
    local source_file="$1"
    local wav_file="$2"
    local output_file="$3"

    local -a ffmpeg_cmd=(
        ffmpeg
        -hide_banner
        -nostdin
        -y
        -i "$source_file"
        -map 0:a:0
        -c:a pcm_s24le
        -f wav
        -rf64 auto
    )

    if [[ "$DOWNMIX" == "1" ]]; then
        ffmpeg_cmd+=(-ac 2)
    fi

    ffmpeg_cmd+=("$wav_file")
    "${ffmpeg_cmd[@]}" || return 1
    rm -f -- "$source_file"

    case "$OUTPUT_EXT" in
        m4a)
            if [[ "$QAAC_BACKEND" == "native" ]]; then
                local coreaudio_dir
                coreaudio_dir=$(native_coreaudio_dir)
                QAAC_COREAUDIO_DIR="$coreaudio_dir" "$QAAC_PATH" --tvbr 127 --quality 2 --verbose -o "$output_file" "$wav_file" || return 1
            else
                wine "$QAAC_PATH" --tvbr 127 --quality 2 --verbose -o "$output_file" "$wav_file" || return 1
            fi
            ;;
        flac)
            flac -f -8 -o "$output_file" "$wav_file" || return 1
            ;;
    esac

    rm -f -- "$wav_file"
}

process_mkv() (
    set -Eeuo pipefail

    local input_file="$1"
    local print_output_name_only="${2:-0}"

    if [[ "$input_file" != */* && "$input_file" == -* ]]; then
        input_file="./$input_file"
    fi

    if [[ ! -f "$input_file" ]]; then
        log "error: input file not found: $input_file"
        return 1
    fi
    if [[ ! -r "$input_file" ]]; then
        log "error: input file is not readable: $input_file"
        return 1
    fi

    local input_basename="${input_file##*/}"

    log "processing $input_file"

    local identification
    if ! identification=$(mkvmerge -J "$input_file"); then
        log "error: mkvmerge could not identify: $input_file"
        return 1
    fi

    if ! jq -e '.container.supported == true and .container.type == "Matroska"' >/dev/null <<<"$identification"; then
        log "error: unsupported or non-Matroska container: $input_file"
        return 1
    fi

    local all_track_ids_text
    if ! all_track_ids_text=$(jq -r '.tracks[]?.id' <<<"$identification"); then
        log "error: could not parse track order metadata: $input_file"
        return 1
    fi

    local -a all_track_ids=()
    local ordered_track_id
    while IFS= read -r ordered_track_id; do
        [[ -n "$ordered_track_id" ]] && all_track_ids+=("$ordered_track_id")
    done <<<"$all_track_ids_text"

    local encoded_tracks
    if ! encoded_tracks=$(jq -r '.tracks[]? | select(.type == "audio") | @base64' <<<"$identification"); then
        log "error: could not parse track metadata: $input_file"
        return 1
    fi

    local -a all_audio_ids=()
    local -a all_audio_languages=()
    local -a all_audio_original_defaults=()
    local -a drop_ids=()
    local -a convert_ids=()
    local -a convert_codecs=()
    local -a convert_languages=()
    local -a convert_names=()
    local -a convert_forced=()
    local -a convert_hearing_impaired=()
    local -a convert_visual_impaired=()
    local -a convert_text_descriptions=()
    local -a convert_original=()
    local -a convert_commentary=()
    local -A convert_index_by_id=()
    local -A drop_index_by_id=()

    local encoded_track track_json track_id codec_id language track_name original_default
    local forced_track hearing_impaired visual_impaired text_descriptions original_flag commentary_flag
    while IFS= read -r encoded_track; do
        [[ -n "$encoded_track" ]] || continue

        track_json=$(printf '%s' "$encoded_track" | base64 --decode)
        track_id=$(jq -r '.id' <<<"$track_json")
        codec_id=$(jq -r '.properties.codec_id // ""' <<<"$track_json")
        language=$(jq -r '.properties.language // .properties.language_ietf // "und"' <<<"$track_json")
        track_name=$(jq -r '.properties.track_name // ""' <<<"$track_json")
        original_default=$(jq -r '.properties.default_track // false' <<<"$track_json")
        forced_track=$(jq -r '.properties.forced_track // false' <<<"$track_json")
        hearing_impaired=$(jq -r '.properties.flag_hearing_impaired // false' <<<"$track_json")
        visual_impaired=$(jq -r '.properties.flag_visual_impaired // false' <<<"$track_json")
        text_descriptions=$(jq -r '.properties.flag_text_descriptions // false' <<<"$track_json")
        original_flag=$(jq -r '.properties.flag_original // false' <<<"$track_json")
        commentary_flag=$(jq -r '.properties.flag_commentary // false' <<<"$track_json")

        [[ -n "$language" ]] || language="und"
        all_audio_ids+=("$track_id")
        all_audio_languages+=("$language")
        all_audio_original_defaults+=("$original_default")

        if language_in_list "$language" "${DROP_LANGUAGES[@]}"; then
            drop_index_by_id["$track_id"]=1
            drop_ids+=("$track_id")
        elif [[ "$codec_id" =~ ^($FILTER_TYPE)(/.*)?$ ]]; then
            if ! language_in_list "$language" "${SKIP_CONVERSION_LANGUAGES[@]}"; then
                convert_index_by_id["$track_id"]=${#convert_ids[@]}
                convert_ids+=("$track_id")
                convert_codecs+=("$codec_id")
                convert_languages+=("$language")
                convert_names+=("$track_name")
                convert_forced+=("$forced_track")
                convert_hearing_impaired+=("$hearing_impaired")
                convert_visual_impaired+=("$visual_impaired")
                convert_text_descriptions+=("$text_descriptions")
                convert_original+=("$original_flag")
                convert_commentary+=("$commentary_flag")
            fi
        fi
    done <<<"$encoded_tracks"

    if (( ${#convert_ids[@]} == 0 && ${#drop_ids[@]} == 0 )); then
        log "no audio tracks to convert or drop in $input_file"
        return 0
    fi

    if (( ${#all_audio_ids[@]} == ${#drop_ids[@]} )); then
        log "warning: DROP_LANGUAGES removes all audio tracks from $input_file"
    fi

    local output_name
    if ! output_name=$(automatic_output_name "$input_basename" "${convert_codecs[@]}"); then
        log "error: could not derive output filename for $input_file"
        return 1
    fi
    local output_file="output/$output_name"

    if [[ "$print_output_name_only" == "1" ]]; then
        if [[ ! -e "$output_file" ]]; then
            printf '%s\n' "$output_name"
        fi
        return 0
    fi

    mkdir -p -- output

    if [[ -e "$output_file" ]]; then
        log "skipping $input_file because $output_file already exists"
        return 0
    fi

    if (( ${#LANG_OVERRIDE[@]} > 0 )); then
        if (( ${#LANG_OVERRIDE[@]} != ${#convert_ids[@]} )); then
            log "error: LANG_OVERRIDE has ${#LANG_OVERRIDE[@]} entries but $input_file has ${#convert_ids[@]} matching audio tracks"
            return 1
        fi
        local override_language
        for override_language in "${LANG_OVERRIDE[@]}"; do
            if [[ -z "$override_language" ]]; then
                log "error: LANG_OVERRIDE entries must not be empty"
                return 1
            fi
        done
        convert_languages=("${LANG_OVERRIDE[@]}")
    fi

    local default_convert_index=-1
    local default_retained_id=-1
    local i position candidate_track_id convert_index effective_language

    for position in "${!all_audio_ids[@]}"; do
        candidate_track_id="${all_audio_ids[$position]}"
        if [[ -n "${drop_index_by_id[$candidate_track_id]+x}" ]]; then
            continue
        fi

        convert_index=-1
        effective_language="${all_audio_languages[$position]}"

        if [[ -n "${convert_index_by_id[$candidate_track_id]+x}" ]]; then
            convert_index="${convert_index_by_id[$candidate_track_id]}"
            effective_language="${convert_languages[$convert_index]}"
        fi

        if [[ "$effective_language" == "$DEFAULT_TRACK" ]]; then
            if (( convert_index >= 0 )); then
                default_convert_index="$convert_index"
            else
                default_retained_id="$candidate_track_id"
            fi
            break
        fi
    done

    if (( default_convert_index < 0 )) && [[ "$default_retained_id" == "-1" ]]; then
        for position in "${!all_audio_ids[@]}"; do
            if [[ "${all_audio_original_defaults[$position]}" != "true" ]]; then
                continue
            fi

            candidate_track_id="${all_audio_ids[$position]}"
            if [[ -n "${drop_index_by_id[$candidate_track_id]+x}" ]]; then
                continue
            fi
            if [[ -n "${convert_index_by_id[$candidate_track_id]+x}" ]]; then
                default_convert_index="${convert_index_by_id[$candidate_track_id]}"
            else
                default_retained_id="$candidate_track_id"
            fi
            break
        done
    fi

    local temp_dir
    temp_dir=$(mktemp -d "output/.fixtmp.XXXXXXXX")
    trap 'rm -rf -- "$temp_dir"' EXIT

    local -a extract_args=()
    local -a extracted_files=()
    local -a converted_files=()
    local conversion_failed=0

    if (( ${#convert_ids[@]} > 0 )); then
        local extracted_file extraction_extension
        for i in "${!convert_ids[@]}"; do
            extraction_extension=$(codec_file_extension "${convert_codecs[$i]}")
            extracted_file="$temp_dir/${convert_ids[$i]}.$extraction_extension"
            extracted_files[i]="$extracted_file"
            extract_args+=("${convert_ids[$i]}:$extracted_file")
        done

        if ! mkvextract "$input_file" tracks "${extract_args[@]}"; then
            log "error: audio extraction failed for $input_file"
            return 1
        fi

        local wav_file converted_file
        local running_conversions=0
        for i in "${!convert_ids[@]}"; do
            wav_file="$temp_dir/${convert_ids[$i]}.decoded.wav"
            converted_file="$temp_dir/${convert_ids[$i]}.$OUTPUT_EXT"
            converted_files[i]="$converted_file"

            (
                if ! convert_audio_file "${extracted_files[$i]}" "$wav_file" "$converted_file"; then
                    log "error: conversion failed for track ${convert_ids[$i]} in $input_file"
                    exit 1
                fi
            ) &
            running_conversions=$((running_conversions + 1))

            if (( running_conversions >= TRACKS_PARALLEL )); then
                if ! wait -n; then
                    conversion_failed=1
                fi
                running_conversions=$((running_conversions - 1))
            fi
        done

        while (( running_conversions > 0 )); do
            if ! wait -n; then
                conversion_failed=1
            fi
            running_conversions=$((running_conversions - 1))
        done

        if (( conversion_failed != 0 )); then
            log "error: one or more audio conversions failed for $input_file"
            return 1
        fi
    fi

    local -a excluded_ids=("${drop_ids[@]}" "${convert_ids[@]}")
    local exclude_tracks
    exclude_tracks=$(printf ',%s' "${excluded_ids[@]}")
    exclude_tracks="${exclude_tracks#,}"

    local temporary_output="$temp_dir/output.mkv"
    local -a merge_args=(-o "$temporary_output")
    local audio_id

    local original_default_value
    for audio_id in "${all_audio_ids[@]}"; do
        if [[ -n "${drop_index_by_id[$audio_id]+x}" || -n "${convert_index_by_id[$audio_id]+x}" ]]; then
            continue
        fi
        if [[ "$audio_id" == "$default_retained_id" ]]; then
            original_default_value="yes"
        else
            original_default_value="no"
        fi
        merge_args+=(--default-track-flag "${audio_id}:$original_default_value")
    done
    merge_args+=(--atracks "!$exclude_tracks" "$input_file")

    local default_value
    for i in "${!convert_ids[@]}"; do
        merge_args+=(--language "0:${convert_languages[$i]}")
        if [[ -n "${convert_names[$i]}" ]]; then
            merge_args+=(--track-name "0:${convert_names[$i]}")
        fi
        if [[ "${convert_forced[$i]}" == "true" ]]; then
            merge_args+=(--forced-display-flag 0:yes)
        fi
        if [[ "${convert_hearing_impaired[$i]}" == "true" ]]; then
            merge_args+=(--hearing-impaired-flag 0:yes)
        fi
        if [[ "${convert_visual_impaired[$i]}" == "true" ]]; then
            merge_args+=(--visual-impaired-flag 0:yes)
        fi
        if [[ "${convert_text_descriptions[$i]}" == "true" ]]; then
            merge_args+=(--text-descriptions-flag 0:yes)
        fi
        if [[ "${convert_original[$i]}" == "true" ]]; then
            merge_args+=(--original-flag 0:yes)
        fi
        if [[ "${convert_commentary[$i]}" == "true" ]]; then
            merge_args+=(--commentary-flag 0:yes)
        fi
        if (( i == default_convert_index )); then
            default_value="yes"
        else
            default_value="no"
        fi
        merge_args+=(--default-track-flag "0:$default_value")
        merge_args+=("${converted_files[$i]}")
    done

    local -a track_order_entries=()
    local track_order_file_index
    for ordered_track_id in "${all_track_ids[@]}"; do
        if [[ -n "${drop_index_by_id[$ordered_track_id]+x}" ]]; then
            continue
        fi
        if [[ -n "${convert_index_by_id[$ordered_track_id]+x}" ]]; then
            track_order_file_index=$((convert_index_by_id[$ordered_track_id] + 1))
            track_order_entries+=("$track_order_file_index:0")
        else
            track_order_entries+=("0:$ordered_track_id")
        fi
    done

    if (( ${#track_order_entries[@]} > 0 )); then
        local track_order
        track_order=$(printf ',%s' "${track_order_entries[@]}")
        track_order="${track_order#,}"
        merge_args+=(--track-order "$track_order")
    fi

    if ! mkvmerge "${merge_args[@]}"; then
        log "error: muxing failed for $input_file"
        return 1
    fi

    if [[ -e "$output_file" ]]; then
        log "error: output file appeared while processing, not overwriting: $output_file"
        return 1
    fi

    if ! mv -n -- "$temporary_output" "$output_file"; then
        log "error: could not move output into place: $output_file"
        return 1
    fi
    if [[ -e "$temporary_output" ]]; then
        log "error: output file appeared while processing, not overwriting: $output_file"
        return 1
    fi
    log "finished $output_file"
)

check_output_collisions() {
    (( $# > 1 )) || return 0

    local -A first_input_by_output=()
    local input_file planned_output first_input

    for input_file in "$@"; do
        if ! planned_output=$(process_mkv "$input_file" 1 2>/dev/null); then
            continue
        fi
        [[ -n "$planned_output" ]] || continue

        if [[ -n "${first_input_by_output[$planned_output]+x}" ]]; then
            first_input="${first_input_by_output[$planned_output]}"
            log "error: output filename collision: $first_input and $input_file both produce output/$planned_output"
            return 1
        fi
        first_input_by_output[$planned_output]="$input_file"
    done
}

run_batch() {
    local -a files=(*.mkv)
    if (( ${#files[@]} == 0 )); then
        log "no .mkv files found"
        return 0
    fi

    local script_path="$0"
    if [[ "$script_path" != */* ]]; then
        if command -v "$script_path" >/dev/null 2>&1; then
            script_path=$(command -v "$script_path")
        elif [[ -e "$script_path" ]]; then
            script_path="./$script_path"
        else
            die "could not resolve script path: $0"
        fi
    fi

    if ! check_output_collisions "${files[@]}"; then
        return 1
    fi

    if ! printf '%s\0' "${files[@]}" | xargs -0 -r -n 1 -P "$JOBS_PARALLEL" bash "$script_path" --worker; then
        log "error: one or more batch jobs failed"
        return 1
    fi
}

validate_config

if [[ "${1:-}" == "--worker" ]]; then
    if (( $# != 2 )); then
        die "usage: $0 --worker FILE"
    fi
    check_dependencies
    if ! process_mkv "$2"; then
        exit 1
    fi
    exit 0
fi

if (( $# > 0 )); then
    check_dependencies
    if ! check_output_collisions "$@"; then
        exit 1
    fi
    initialize_encoder_runtime
    status=0
    for input_file in "$@"; do
        if ! process_mkv "$input_file"; then
            status=1
        fi
    done
    exit "$status"
fi

if compgen -G '*.mkv' >/dev/null; then
    check_dependencies
    initialize_encoder_runtime
    if ! run_batch; then
        exit 1
    fi
    exit 0
fi

log "no .mkv files found"
