# Multi-stage Docker build for Cercis MoonBit Apps
# Builds native MoonBit `cercis-server` + `cercis` CLI + `respo.mbt` JS web console,
# and bundles `wasmtime` + `libsqlite3` into a minimal Debian runtime image.

FROM debian:bookworm-slim AS builder

RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates curl gcc git libc6-dev libsqlite3-dev xz-utils \
    && rm -rf /var/lib/apt/lists/*

# Install MoonBit toolchain
RUN curl -fsSL https://cli.moonbitlang.com/install/unix.sh | bash
ENV PATH="/root/.moon/bin:${PATH}"

WORKDIR /src
COPY . .

# 1. Build native MoonBit server & CLI binaries
RUN moon update \
    && moon build --target native --release cmd/cercis_server \
    && moon build --target native --release cmd/cercis

# 2. Build respo.mbt JS web console
RUN cd web && moon update && moon build --target js --release \
    && mkdir -p dist \
    && cp index.html favicon.svg favicon.ico apple-touch-icon.png dist/ \
    && mkdir -p dist/_build/js/release/build/src \
    && cp _build/js/release/build/src/src.js dist/_build/js/release/build/src/src.js

# 3. Install Wasmtime CLI for tenant WASI execution
ARG WASMTIME_VERSION=v30.0.2
RUN ARCH="$(uname -m)" && \
    case "$ARCH" in \
      x86_64) WT_ARCH="x86_64-linux" ;; \
      aarch64) WT_ARCH="aarch64-linux" ;; \
      *) echo "Unsupported arch: $ARCH" && exit 1 ;; \
    esac && \
    curl -fsSL "https://github.com/bytecodealliance/wasmtime/releases/download/${WASMTIME_VERSION}/wasmtime-${WASMTIME_VERSION}-${WT_ARCH}.tar.xz" \
      | tar -xJ --strip-components=1 -C /usr/local/bin "wasmtime-${WASMTIME_VERSION}-${WT_ARCH}/wasmtime"

FROM debian:bookworm-slim AS runtime

LABEL org.opencontainers.image.title="cercis-moonbit-apps" \
      org.opencontainers.image.description="Experimental MoonBit 1.0 full-stack snapshot PaaS (production version: worktools/cercis-apps)" \
      org.opencontainers.image.source="https://github.com/worktools/cercis-moonbit-apps" \
      org.opencontainers.image.url="https://github.com/worktools/cercis-moonbit-apps" \
      org.opencontainers.image.licenses="MIT"

RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates libsqlite3-0 \
    && rm -rf /var/lib/apt/lists/*

COPY --from=builder /src/_build/native/release/build/cmd/cercis_server/cercis_server.exe /usr/local/bin/cercis-server
COPY --from=builder /src/_build/native/release/build/cmd/cercis/cercis.exe /usr/local/bin/cercis
COPY --from=builder /usr/local/bin/wasmtime /usr/local/bin/wasmtime
COPY --from=builder /src/web/dist /opt/cercis/web-dist

EXPOSE 7900
VOLUME ["/var/lib/cercis"]

ENTRYPOINT ["/usr/local/bin/cercis-server"]
CMD ["--listen", "0.0.0.0:7900", "--data-dir", "/var/lib/cercis", "--web-dist", "/opt/cercis/web-dist"]
