FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive

RUN dpkg --add-architecture i386 \
    && apt-get update \
    && apt-get install -y --no-install-recommends \
        bash \
        ca-certificates \
        coreutils \
        curl \
        ffmpeg \
        findutils \
        flac \
        jq \
        mkvtoolnix \
        p7zip-full \
        unzip \
        wine \
        wine32:i386 \
    && rm -rf /var/lib/apt/lists/*

COPY dts2aac.sh docker/qaac-bootstrap.sh /usr/local/bin/
RUN chmod +x /usr/local/bin/dts2aac.sh /usr/local/bin/qaac-bootstrap.sh \
    && mkdir -p /media \
    && chown ubuntu:ubuntu /media

USER ubuntu
WORKDIR /media

ENTRYPOINT ["/usr/local/bin/dts2aac.sh"]
