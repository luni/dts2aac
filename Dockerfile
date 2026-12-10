FROM ubuntu:26.04@sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        bash \
        ca-certificates \
        cabextract \
        coreutils \
        curl \
        ffmpeg \
        findutils \
        flac \
        jq \
        libstdc++6 \
        mkvtoolnix \
        p7zip-full \
        util-linux \
        zstd \
    && rm -rf /var/lib/apt/lists/*

ARG QAAC_LINUX_RELEASE_VERSION=v3.07-coreaudio.1
ARG QAAC_LINUX_RELEASE_SHA256=3c369a5a96683c245a85622891913c426d270ed9201f2f57c39cdd1bb05d1e46

RUN if [ "$(uname -m)" != x86_64 ]; then \
        echo "the qaac-linux release binary requires an x86_64 build platform" >&2; \
        exit 1; \
    fi \
    && curl --fail --location --proto '=https' --proto-redir '=https' \
        --retry 5 --retry-delay 2 --connect-timeout 20 \
        --output /tmp/qaac-linux.tar.gz \
        "https://github.com/luni/qaac-linux/releases/download/${QAAC_LINUX_RELEASE_VERSION}/qaac-linux-${QAAC_LINUX_RELEASE_VERSION}-linux-x86_64.tar.gz" \
    && printf '%s  %s\n' "$QAAC_LINUX_RELEASE_SHA256" /tmp/qaac-linux.tar.gz | sha256sum --check --status - \
    && mkdir -p /tmp/qaac-release \
    && tar -xzf /tmp/qaac-linux.tar.gz -C /tmp/qaac-release --strip-components=1 \
    && install -m 0755 /tmp/qaac-release/bin/qaac /usr/local/bin/qaac \
    && install -d -m 0755 /usr/local/share/doc/qaac-linux \
    && cp -a /tmp/qaac-release/licenses/. /usr/local/share/doc/qaac-linux/ \
    && install -m 0644 /tmp/qaac-release/NOTICE.txt /usr/local/share/doc/qaac-linux/NOTICE.txt \
    && rm -rf /tmp/qaac-linux.tar.gz /tmp/qaac-release

COPY dts2aac.sh docker/qaac-bootstrap.sh /usr/local/bin/
RUN chmod +x /usr/local/bin/dts2aac.sh /usr/local/bin/qaac-bootstrap.sh /usr/local/bin/qaac \
    && mkdir -p /media \
    && chown ubuntu:ubuntu /media

ENV QAAC_BACKEND=native \
    QAAC_PATH=/usr/local/bin/qaac \
    QAAC_COREAUDIO_DIR=/opt/qaac

ARG DTS2AAC_BUILD_REVISION=unknown
LABEL org.dts2aac.build-revision="$DTS2AAC_BUILD_REVISION"

USER ubuntu
WORKDIR /media

ENTRYPOINT ["/usr/local/bin/dts2aac.sh"]
