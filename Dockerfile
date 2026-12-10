FROM ubuntu:24.04@sha256:168a88cc61bdd95c8f871e3903d4e0a525e340c2b28a70dadd6d1503ecc7c391

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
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
        wine64 \
    && rm -rf /var/lib/apt/lists/*

COPY dts2aac.sh docker/qaac-bootstrap.sh /usr/local/bin/
RUN chmod +x /usr/local/bin/dts2aac.sh /usr/local/bin/qaac-bootstrap.sh \
    && mkdir -p /media \
    && chown ubuntu:ubuntu /media

ARG DTS2AAC_BUILD_REVISION=unknown
LABEL org.dts2aac.build-revision="$DTS2AAC_BUILD_REVISION"

USER ubuntu
WORKDIR /media

ENTRYPOINT ["/usr/local/bin/dts2aac.sh"]
