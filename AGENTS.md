# Project notes

- Validate shell scripts with: `bash -n dts2aac.sh dts2aac-docker.sh docker/qaac-bootstrap.sh install_deps.sh tests/run-tests.sh && shellcheck -x dts2aac.sh dts2aac-docker.sh docker/qaac-bootstrap.sh install_deps.sh tests/run-tests.sh`
- Run the synthetic integration test suite with: `./tests/run-tests.sh`
- Build the Docker image with: `./dts2aac-docker.sh --build`
- The default `m4a` output path requires `wine` in `PATH` and qaac at `~/.wine/drive_c/qaac/qaac.exe`.
- The `flac` output path requires the `flac` command instead of `wine`.
