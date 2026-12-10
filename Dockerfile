FROM ubuntu:24.04@sha256:168a88cc61bdd95c8f871e3903d4e0a525e340c2b28a70dadd6d1503ecc7c391 AS qaac-native-build

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        build-essential \
        ca-certificates \
        cmake \
        git \
        ninja-build \
    && rm -rf /var/lib/apt/lists/*

ARG QAAC_LINUX_REPOSITORY=https://github.com/luni/qaac-linux.git
ARG QAAC_LINUX_COMMIT=29eb3d6aef1dec4a472b12a0e81dd03933997fc3
ARG QAAC_LOADLIBRARY_COMMIT=9643240bb38645c636354d7fc5e5f321e58bb1c0

RUN test "$(uname -m)" = x86_64

RUN git clone "$QAAC_LINUX_REPOSITORY" /src \
    && git -C /src -c advice.detachedHead=false checkout "$QAAC_LINUX_COMMIT" \
    && git -C /src submodule update --init loadlibrary \
    && git -C /src/loadlibrary submodule update --init intercept/subhook \
    && test "$(git -C /src/loadlibrary rev-parse HEAD)" = "$QAAC_LOADLIBRARY_COMMIT"

RUN cmake -S /src -B /build -G Ninja \
        -DCMAKE_BUILD_TYPE=RelWithDebInfo \
        -DQAAC_UNIX_COREAUDIO=ON \
    && cmake --build /build --target qaac \
    && strip -o /qaac /build/qaac

FROM ubuntu:24.04@sha256:168a88cc61bdd95c8f871e3903d4e0a525e340c2b28a70dadd6d1503ecc7c391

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

COPY dts2aac.sh docker/qaac-bootstrap.sh /usr/local/bin/
COPY --from=qaac-native-build /qaac /usr/local/bin/qaac
RUN chmod +x /usr/local/bin/dts2aac.sh /usr/local/bin/qaac-bootstrap.sh /usr/local/bin/qaac \
    && mkdir -p /media \
    && chown ubuntu:ubuntu /media

ARG DTS2AAC_BUILD_REVISION=unknown
LABEL org.dts2aac.build-revision="$DTS2AAC_BUILD_REVISION"

USER ubuntu
WORKDIR /media

ENTRYPOINT ["/usr/local/bin/dts2aac.sh"]
