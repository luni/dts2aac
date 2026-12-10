# Project notes

- Validate `dts2aac.sh` with: `bash -n dts2aac.sh && shellcheck -x dts2aac.sh tests/run-tests.sh`
- Run the synthetic integration test suite with: `./tests/run-tests.sh`
- The default `m4a` output path requires `wine` in `PATH` and qaac at `~/.wine/drive_c/qaac/qaac.exe`.
- The `flac` output path requires the `flac` command instead of `wine`.
