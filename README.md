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

When using the Docker image, only Docker is required on the host; the image contains the other runtime dependencies. For direct host execution, the script requires Bash 4.3 or newer for `wait -n`, plus:

- `mkvmerge` and `mkvextract` from MKVToolNix
- `ffmpeg`
- `jq`
- `base64`
- `xargs`
- `flock` when `OUTPUT_EXT="m4a"`
- `flac` when `OUTPUT_EXT="flac"`
- `wine` and a Windows `qaac.exe` when `OUTPUT_EXT="m4a"`

For direct host execution, the default AAC encoder path is:

```text
~/.wine/drive_c/qaac/qaac.exe
```

Set `QAAC_PATH` if `qaac.exe` is installed elsewhere. This manual qaac setup is not needed when using the Docker wrapper's managed runtime.

## Installation

```bash
git clone git@github.com:luni/dts2aac.git
cd dts2aac
chmod +x dts2aac.sh dts2aac-docker.sh install_deps.sh
```

### Running with Docker

If you do not want to install Wine and its dependencies on the host, use the Docker image instead. It contains MKVToolNix, ffmpeg, FLAC, and 64-bit Wine support for `qaac64.exe`. Docker is the only required host dependency.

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

The wrapper mounts the current directory at `/media`, so input paths should be relative to that directory. Output files retain the invoking user's ownership. The Wine prefix is cached in `~/.cache/dts2aac/wineprefix64` so it does not need to be recreated for every run.

On the first conversion run, the wrapper automatically downloads a pinned qaac runtime into `~/.cache/dts2aac/qaac`:

- qaac 3.07 from [`nu774/qaac`](https://github.com/nu774/qaac)
- QTFiles64 12.13.9.1 from [`AnimMouse/QTFiles`](https://github.com/AnimMouse/QTFiles), a third-party redistribution of Apple CoreAudio support files extracted from the iTunes installer

Both archives are SHA-256 verified before use. Apple's files are proprietary, so they are downloaded at runtime into the user's cache instead of being distributed inside the Docker image. Only the short-lived bootstrap container has network access; conversion containers run with `--network none`. The wrapper refreshes the managed runtime automatically when the pinned versions or bootstrap logic change. Runtimes are installed in immutable revision-specific directories beneath `~/.cache/dts2aac/qaac/revisions` and selected through an atomically updated `current` symlink, so an update cannot replace files while an active conversion is using them. Older revisions are retained because they may still be in use.

Set `DTS2AAC_CACHE_DIR` to change the cache location:

```bash
DTS2AAC_CACHE_DIR=/fast/cache/dts2aac /path/to/dts2aac/dts2aac-docker.sh
```

Set `QAAC_AUTO_DOWNLOAD=0` to disable the automatic download. To use your own qaac installation instead, set `QAAC_HOST_DIR`; the directory must contain `qaac64.exe` plus 64-bit `CoreAudioToolbox.dll` either directly or in a `QTfiles64` subdirectory:

```bash
QAAC_HOST_DIR=/path/to/qaac ./dts2aac-docker.sh movie.mkv
```

If you do not want to use the third-party QTFiles distribution, extract the Apple support files yourself and use `QAAC_HOST_DIR`.

The image is named `dts2aac:latest` by default. Set `DTS2AAC_IMAGE` to use another image name. The wrapper rebuilds the image automatically when the local Docker inputs change; `./dts2aac-docker.sh --build` can be used to force a rebuild without converting anything.

### Installing dependencies on Debian/Ubuntu

Install the runtime dependencies directly on the host, including Wine and 32-bit Wine support for the 32-bit `qaac.exe`:

```bash
./install_deps.sh
```

On amd64 systems the installer enables the `i386` package architecture when necessary so `wine32:i386` can be installed. It uses `sudo` automatically when run as an unprivileged user.

For FLAC-only use without Wine:

```bash
./install_deps.sh --no-wine
```

For development and testing dependencies:

```bash
./install_deps.sh --dev
```

`qaac.exe` and Apple's `CoreAudioToolbox.dll` are not Debian/Ubuntu packages and must be installed separately. Set `QAAC_PATH` if they are not under `~/.wine/drive_c/qaac/qaac.exe`.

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
| `QAAC_PATH` | Path to the Windows `qaac.exe` executable, used only for `OUTPUT_EXT="m4a"`. |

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
- `qaac.exe not found`: install `qaac.exe` under Wine or set `QAAC_PATH`.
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

The tests generate small temporary Matroska files and cover codec-token renaming, language skipping and dropping, metadata preservation, original audio-track ordering, output filename collision detection, RF64-safe ffmpeg arguments, difficult filenames, batch processing, conversion parallelism, failure cleanup, and the AAC encoder command path through a controlled `qaac`/`wine` shim. They do not require a real Wine installation.

GitHub Actions runs the same checks automatically for pushes and pull requests.

## License

This project is licensed under the MIT License. See `LICENSE`.
