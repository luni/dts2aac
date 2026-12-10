FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive

RUN dpkg --add-architecture i386 \
    && apt-get update \
    && apt-get install -y --no-install-recommends \
        bash \
        coreutils \
        ffmpeg \
        findutils \
        flac \
        jq \
        mkvtoolnix \
        wine \
        wine32:i386 \
    && rm -rf /var/lib/apt/lists/*

COPY dts2aac.sh /usr/local/bin/dts2aac.sh
RUN chmod +x /usr/local/bin/dts2aac.sh \
    && mkdir -p /media \
    && chown ubuntu:ubuntu /media

USER ubuntu
WORKDIR /media

ENTRYPOINT ["/usr/local/bin/dts2aac.sh"]
