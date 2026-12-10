# DTS2AAC

`DTS2AAC` is a Bash utility for processing Matroska (`.mkv`) files with surround or lossless-capable audio tracks. It extracts matching audio tracks, converts them to AAC or FLAC, and muxes the result back into a new `.mkv` file under `output/`.

The default configuration targets DTS, DTS-HD, DTS:X, TrueHD, Dolby Atmos, E-AC-3, AC-3, FLAC, and PCM audio tracks.

## Features

- Processes one file, several files, or every `.mkv` file in the current directory.
- Preserves video, subtitle, attachment, and non-target audio tracks.
- Replaces converted audio tracks with AAC `.m4a` or FLAC `.flac` tracks.
- Supports per-language conversion skipping and complete language dropping.
- Preserves useful track flags such as forced, commentary, original, hearing-impaired, visual-impaired, and text-description flags.
- Chooses the default audio track from `DEFAULT_TRACK`, falling back to the original default track when necessary.
- Runs files and tracks in parallel with configurable limits.
- Automatically replaces codec tokens such as `DTS`, `FLAC`, `TrueHD`, or `E-AC-3` in output filenames with `AAC` or `FLAC`.
- Skips files whose output already exists and does not modify the source `.mkv` files.
- Uses a temporary directory for extracted and converted tracks.

## Requirements

When using the Docker image, only Docker is required on the host. The image build downloads a pinned, SHA-256-verified native Linux x86-64 `qaac` release binary from [`luni/qaac-linux`](https://github.com/luni/qaac-linux); Wine is not installed in or required by the image. For direct host execution, the script requires Bash 4.3 or newer for `wait -n`, plus:

- `mkvmerge` and `mkvextract` from MKVToolNix
- `ffmpeg`
- `jq`
- `base64`
- `xargs`
- `flac` when `OUTPUT_EXT="flac"`
- for `OUTPUT_EXT="m4a"` with the default `QAAC_BACKEND="wine"`: `wine`, `wineboot`, `flock`, and a Windows `qaac.exe`
- for `OUTPUT_EXT="m4a"` with `QAAC_BACKEND="native"`: an executable native Linux `qaac` binary and its 64-bit CoreAudio runtime DLLs

For direct host execution with the Wine backend, the default AAC encoder path is:

```text
~/.wine/drive_c/qaac/qaac.exe
```

Set `QAAC_PATH` if the encoder is installed elsewhere. With `QAAC_BACKEND="native"`, `QAAC_PATH` must instead point to the native Linux `qaac` executable. `QAAC_COREAUDIO_DIR` selects the CoreAudio runtime directory; if unset, it defaults to the directory containing `QAAC_PATH`. This manual encoder setup is not needed when using the Docker wrapper.

## Installation

```bash
git clone git@github.com:luni/dts2aac.git
cd dts2aac
chmod +x dts2aac.sh dts2aac-docker.sh install_deps.sh
```

### Running with Docker

The Docker image uses a native Linux x86-64 `qaac` executable rather than Wine. It contains MKVToolNix, ffmpeg, FLAC, the CoreAudio runtime bootstrapper, and a pinned release binary from `luni/qaac-linux`. Only Docker is required on the host at build and conversion time.

Build the image:

```bash
./dts2aac-docker.sh --build
```

Run it from the directory containing the input `.mkv` files:

```bash
cd /path/to/mkv/files
/path/to/dts2aac/dts2aac-docker.sh movie.mkv
/path/to/dts2aac/dts2aac-docker.sh
```

The wrapper mounts the current directory at `/media`, so input paths should be relative to that directory. Output files retain the invoking user's ownership. No Wine prefix is created or needed.

The native `qaac` executable is downloaded into the image as a pinned, SHA-256-verified release binary. Apple's CoreAudio implementation is proprietary and is therefore not distributed inside the image. On the first conversion run, the wrapper assembles a pinned CoreAudio runtime in `~/.cache/dts2aac/qaac` from these sources:

- `QTfiles64.7z` 12.13.9.1 from [`AnimMouse/QTFiles`](https://github.com/AnimMouse/QTFiles), a third-party redistribution of Apple CoreAudio support files extracted from the iTunes installer
- `QTfiles64-icudt62.dll.zst` 12.13.9.1, supplying the full ICU data library
- `QTfiles64-MSVC.7z` 12.13.9.1, supplying the current MSVC runtime files
- Microsoft Visual C++ 2015 Redistributable x64 14.0.24123.0, downloaded directly from Microsoft and used only for `ucrtbase.dll`

All downloaded artifacts are SHA-256 verified before extraction. The decompressed ICU data and extracted UCRT library are also hash-verified. Only the short-lived bootstrap container has network access; conversion containers run with `--network none`. The wrapper refreshes the managed runtime automatically when the pinned versions or bootstrap logic change. Runtimes are installed in immutable revision-specific directories beneath `~/.cache/dts2aac/qaac/revisions` and selected through an atomically updated `current` symlink, so an update cannot replace files while an active conversion is using them. Older revisions are retained because they may still be in use.

The native backend uses the `qaac-linux` Win32/CoreFoundation compatibility layer rather than Wine. That layer implements the surface needed by the validated encoding paths, but it is intentionally less complete than a full Wine runtime. DTS2AAC uses a narrow and tested path - PCM WAV input encoded as AAC-LC with TVBR - so uncommon qaac input formats, DSP combinations, metadata paths, and playback features are outside the supported scope here.

Set `DTS2AAC_CACHE_DIR` to change the cache location:

```bash
DTS2AAC_CACHE_DIR=/fast/cache/dts2aac /path/to/dts2aac/dts2aac-docker.sh
```

Set `QAAC_AUTO_DOWNLOAD=0` to disable the automatic download. To use your own CoreAudio runtime instead, set `QAAC_HOST_DIR`; the directory must contain these 64-bit DLLs either directly or in a `QTfiles64` subdirectory:

```text
ASL.dll
CoreAudioToolbox.dll
CoreFoundation.dll
icudt62.dll
libdispatch.dll
libicuin.dll
libicuuc.dll
msvcp140.dll
objc.dll
ucrtbase.dll
vcruntime140.dll
vcruntime140_1.dll
```

The `icudt62.dll` file must be the full approximately 27 MiB ICU data library, not the placeholder contained in `QTfiles64.7z`:

```bash
QAAC_HOST_DIR=/path/to/coreaudio-runtime ./dts2aac-docker.sh movie.mkv
```

If you do not want to use the third-party QTFiles distribution, extract the required Apple support files and Microsoft runtime files yourself from legally obtained installers and use `QAAC_HOST_DIR`.

The image is named `dts2aac:latest` by default. Set `DTS2AAC_IMAGE` to use another image name. The wrapper rebuilds the image automatically when the local Docker inputs change; `./dts2aac-docker.sh --build` can be used to force a rebuild without converting anything.

### Installing dependencies on Debian/Ubuntu

Install the runtime dependencies directly on the host, including Wine and 32-bit Wine support for the 32-bit `qaac.exe`:

```bash
./install_deps.sh
```

On amd64 systems the installer enables the `i386` package architecture when necessary so `wine32:i386` can be installed. It uses `sudo` automatically when run as an unprivileged user.

For direct native qaac use without Wine, including the tools needed to assemble the CoreAudio runtime:

```bash
./install_deps.sh --native
```

For FLAC-only use without Wine:

```bash
./install_deps.sh --no-wine
```

For development and testing dependencies:

```bash
./install_deps.sh --dev
```

`qaac.exe` and Apple's `CoreAudioToolbox.dll` are not Debian/Ubuntu packages and must be installed separately when using the default Wine backend. Set `QAAC_PATH` if they are not under `~/.wine/drive_c/qaac/qaac.exe`. For direct use of the native backend instead, download the x86-64 release binary from the [`luni/qaac-linux` releases](https://github.com/luni/qaac-linux/releases) and verify it against the published `SHA256SUMS`, or build `qaac` from the `unix-coreaudio` branch. Then set `QAAC_BACKEND=native`, `QAAC_PATH`, and if necessary `QAAC_COREAUDIO_DIR`.

The same CoreAudio runtime used by Docker can be assembled directly on Debian/Ubuntu hosts when `curl`, `7z`, `cabextract`, `zstd`, and `flock` are installed:

```bash
./docker/qaac-bootstrap.sh "$HOME/.cache/dts2aac/qaac"
QAAC_BACKEND=native \
QAAC_PATH=/path/to/native/qaac \
QAAC_COREAUDIO_DIR="$HOME/.cache/dts2aac/qaac/current" \
./dts2aac.sh movie.mkv
```

## Usage

When using Docker, replace `./dts2aac.sh` with `./dts2aac-docker.sh` in the examples below and run the wrapper from the directory containing the input files.

Process explicit files:

```bash
./dts2aac.sh movie.mkv
./dts2aac.sh movie-a.mkv movie-b.mkv
```

Process every `.mkv` file in the current directory:

```bash
./dts2aac.sh
```

Create `output/` automatically if needed. The input files are not changed; converted results are written to `output/`.

For shell tracing during debugging:

```bash
DEBUG=1 ./dts2aac.sh movie.mkv
```

`--worker` is an internal implementation detail used for parallel batch processing. Do not call it directly.

## Configuration

Configuration is done through variables near the top of `dts2aac.sh`.

```bash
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
```

### Common settings

| Variable | Purpose |
| --- | --- |
| `FILTER_TYPE` | Regular expression matched against Matroska audio codec IDs. |
| `FILE_EXT` | Fallback extension for extracted tracks whose codec is not mapped by `codec_file_extension`. |
| `DEFAULT_TRACK` | Preferred output language for the default audio track. |
| `OUTPUT_EXT` | Audio output format: `m4a` for AAC through `qaac`, or `flac` for native FLAC. |
| `JOBS_PARALLEL` | Maximum number of input files processed concurrently. |
| `TRACKS_PARALLEL` | Maximum number of audio tracks converted concurrently within one file. |
| `DOWNMIX` | Set to `1` to request stereo output from `ffmpeg`; otherwise surround channels are retained. |
| `SKIP_CONVERSION_LANGUAGES` | Keep matching tracks in their original codec instead of converting them. |
| `DROP_LANGUAGES` | Remove matching audio tracks from the output entirely. |
| `LANG_OVERRIDE` | Replace output language codes for converted tracks; its entry count must match the number of converted tracks. |
| `QAAC_BACKEND` | AAC backend: `wine` for Windows `qaac.exe` through Wine, or `native` for a native Linux x86-64 `qaac` executable. The Docker wrapper always selects `native`. |
| `QAAC_PATH` | Path to the Windows `qaac.exe` or native `qaac` executable, used only for `OUTPUT_EXT="m4a"`. |
| `QAAC_COREAUDIO_DIR` | Directory containing the 64-bit CoreAudio runtime DLLs for the native backend. Defaults to the directory containing `QAAC_PATH`. |

A language cannot appear in both `SKIP_CONVERSION_LANGUAGES` and `DROP_LANGUAGES`.

### FLAC output example

```bash
OUTPUT_EXT="flac"
```

This requires the `flac` command. The final file is still a Matroska `.mkv`; `flac` refers to the encoded audio track inside it.

### Parallelism example

```bash
JOBS_PARALLEL=4
TRACKS_PARALLEL=1
```

## Output naming and structure

Output files are written to `output/` as `.mkv` files. The script derives the filename from the input basename, normalizes the container extension to lowercase `.mkv`, and replaces recognized codec tokens for the tracks actually being converted with the output codec label (`AAC` for `m4a`, or `FLAC` for `flac`).

For example, with `OUTPUT_EXT="m4a"`:

```text
Movie.German.DL.FLAC.1080p.mkv -> output/Movie.German.DL.AAC.1080p.mkv
Movie.DTS-HD.MA.2024.mkv       -> output/Movie.AAC.2024.mkv
```

No manual rename pattern is required. Tokens embedded in larger alphanumeric words are left unchanged.

If the destination file already exists, the input is skipped. Before conversion starts, the script also checks whether distinct inputs in the same invocation would produce the same output path; such collisions are reported as errors instead of silently skipping one input or racing in batch mode. Temporary work files are created below `output/.fixtmp.*` and removed when processing finishes.

## Processing details

For each input file, the script:

1. Identifies the container and audio tracks with `mkvmerge -J` and `jq`.
2. Selects audio tracks matching `FILTER_TYPE`.
3. Drops tracks listed in `DROP_LANGUAGES` and skips conversion for tracks listed in `SKIP_CONVERSION_LANGUAGES`.
4. Extracts selected tracks with `mkvextract`.
5. Converts each extracted track to 24-bit PCM WAV with `ffmpeg`, using RF64 automatically when a WAV intermediate exceeds the normal 4 GiB RIFF limit.
6. Encodes the WAV as AAC through `qaac` or as FLAC through `flac`.
7. Muxes retained tracks and converted tracks into a temporary `.mkv`, preserving the original relative audio-track positions.
8. Moves the temporary result into `output/` without overwriting an existing file.

AAC encoding currently uses these `qaac` options:

```text
--tvbr 127 --quality 2 --verbose
```

FLAC encoding uses:

```text
flac -f -8 -o OUTPUT INPUT
```

## Troubleshooting

- `required command not found`: install the missing dependency listed above.
- `QAAC_BACKEND must be native or wine`: use one of the two supported backend names.
- `qaac executable not found` with the Wine backend: install `qaac.exe` under Wine or set `QAAC_PATH`.
- `native qaac executable not found` or `not executable`: set `QAAC_PATH` to the native Linux `qaac` executable.
- `native qaac runtime initialization failed`: check `QAAC_COREAUDIO_DIR` and run `QAAC_COREAUDIO_DIR=... /path/to/native/qaac --check` directly for details.
- `incomplete 64-bit CoreAudio runtime`: the managed download failed or `QAAC_HOST_DIR` lacks one of the twelve required DLLs.
- `OUTPUT_EXT must be m4a or flac`: use one of the two supported values.
- `LANG_OVERRIDE has N entries but FILE has M matching audio tracks`: make the override list length match the number of tracks selected for conversion.
- A file is skipped: check whether its expected output already exists in `output/`.

## Testing

Run the syntax and static checks:

```bash
bash -n dts2aac.sh dts2aac-docker.sh docker/qaac-bootstrap.sh install_deps.sh tests/run-tests.sh
shellcheck -x dts2aac.sh dts2aac-docker.sh docker/qaac-bootstrap.sh install_deps.sh tests/run-tests.sh
```

Run the synthetic integration test suite:

```bash
./tests/run-tests.sh
```

The tests generate small temporary Matroska files and cover codec-token renaming, language skipping and dropping, metadata preservation, original audio-track ordering, output filename collision detection, RF64-safe ffmpeg arguments, difficult filenames, batch processing, conversion parallelism, failure cleanup, native runtime preflight, and both AAC encoder command paths through controlled Wine and native `qaac` shims. They do not require a real Wine or CoreAudio installation.

GitHub Actions runs the same checks automatically for pushes and pull requests.

## License

This project is licensed under the MIT License. See `LICENSE`.
