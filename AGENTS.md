# Project notes

- Validate shell changes with: `bash -n dts2aac.sh dts2aac-docker.sh docker/qaac-bootstrap.sh install_deps.sh tests/run-tests.sh`
- Run static checks with: `shellcheck -x dts2aac.sh dts2aac-docker.sh docker/qaac-bootstrap.sh install_deps.sh tests/run-tests.sh`
- Run synthetic integration tests with: `./tests/run-tests.sh`
- The Docker image build downloads a pinned, SHA-256-verified native x86-64 qaac release binary from `luni/qaac-linux`; conversion runs it with `QAAC_BACKEND=native`. Wine is not installed in the Docker image.
- The direct-host default AAC backend is still `wine` with qaac at `~/.wine/drive_c/qaac/qaac.exe`.
- The direct native backend requires `QAAC_BACKEND=native`, an executable native `qaac` in `QAAC_PATH`, and the full 64-bit CoreAudio DLL closure in `QAAC_COREAUDIO_DIR` or beside `QAAC_PATH`.
- The `flac` output path requires the `flac` command instead of qaac.
