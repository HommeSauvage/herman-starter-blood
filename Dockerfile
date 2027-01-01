# syntax=docker/dockerfile:1
# Production image for the Herman Blood starter.
#
# Build from the repository root:
#   docker build -t herman-blood-starter .
# Run standalone (mount /data so SQLite persists):
#   docker run --rm -p 8080:8080 -v "$PWD/data:/data" -e APP_URL=http://localhost:8080 herman-blood-starter
# One-shot commands use the same image, workdir, and env as the platform:
#   docker run --rm -v "$PWD/data:/data" herman-blood-starter /app/target/app migrate
#   docker run --rm -v "$PWD/data:/data" herman-blood-starter /app/target/app seed
#
# Hosting assumptions (clique hosting engine):
#   - The platform builds this Dockerfile with the repo root as context and
#     runs herman.yaml's releaseCommand (./target/app migrate), seed commands,
#     and the web process in this image. WORKDIR is /app, so ./target/app
#     resolves for those commands.
#   - Managed SQLite mounts its volume at /data and injects DATABASE_PATH=/data/db
#     (the platform's canonical path), overriding the standalone default
#     DATABASE_PATH=/data/app.db below. The app creates its own schema/tables.
#   - The platform runs the image as its default user (root). Its managed-
#     volume helper containers write /data/.herman as root, so setting a
#     non-root USER here could leave SQLite files unwritable on the volume.
#   - PORT is injected from herman.yaml runtime.port (8080) and the proxy
#     checks /health. APP_ENV is not injected by the platform, so the image
#     sets APP_ENV=production; HOST=0.0.0.0 listens on all interfaces.
#     CSRF compares Origin with Host; keep the proxy forwarding the public
#     Host. Only set TRUST_FORWARDED_HOST=1 when the platform overwrites
#     X-Forwarded-Host and the app is not reachable directly.
#   - No Node, Bun, or package manager is present at runtime: target/app is a
#     self-contained native binary and public/ is the only asset tree it reads
#     (APP_ROOT=/app -> /app/public).
#   - The build stage supports linux/amd64 and linux/arm64 buildx platforms;
#     the Blood release asset and pinned SHA-256 are selected from TARGETARCH.
#   - debian:trixie-slim (Debian 13, glibc 2.41, clang 19) is used for both
#     stages so the release binary links against the runtime glibc. Bump both
#     tags together, and keep the Blood version/hashes in sync with
#     scripts/toolchain.sh and the toolchain pin in package.blood.

ARG BLOOD_VERSION=0.0.30

# ---- Build stage ----------------------------------------------------------
FROM debian:trixie-slim AS build

ARG TARGETARCH
ARG BLOOD_VERSION

ENV DEBIAN_FRONTEND=noninteractive \
    BLOOD_TOOLCHAIN=local \
    BLOOD_PKG_CACHE=/root/.cache/blood/v1/pkgs

# git for package.blood's Git deps; clang + lld + libc6-dev for native
# compilation and --lto full linking; curl + ca-certificates for the download.
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        ca-certificates \
        clang \
        curl \
        git \
        libc6-dev \
        lld \
    && rm -rf /var/lib/apt/lists/*

# Install the pinned Blood compiler into /opt/blood. Both the GitHub release
# and the anoma.ly mirror serve the same content-addressed asset; the SHA-256
# check is fail-closed. Hashes come from the v0.0.30 SHA256SUMS.txt.
RUN set -eux; \
    case "${TARGETARCH:-$(dpkg --print-architecture)}" in \
        amd64) asset="blood-${BLOOD_VERSION}-linux-x86_64.tar.gz"; sha="634709a5df3dcea0b6922ad6d48c426cfe92987f1457c4a13e678ab4915cf1ab" ;; \
        arm64) asset="blood-${BLOOD_VERSION}-linux-arm64.tar.gz"; sha="db755c912a1de54152ba1cb7bebcc0cf7266356416df4f29e650df3bae96a387" ;; \
        *) echo "unsupported TARGETARCH: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    mkdir -p /opt/blood; \
    downloaded=0; \
    for url in \
        "https://github.com/anomalyco/blood/releases/download/v${BLOOD_VERSION}/${asset}" \
        "https://anoma.ly/release/blood/files/${sha}/${asset}"; do \
        if curl -fsSL --retry 3 --retry-delay 2 --connect-timeout 20 -o /tmp/blood.tar.gz "$url"; then \
            downloaded=1; break; \
        fi; \
    done; \
    [ "$downloaded" = 1 ]; \
    echo "${sha}  /tmp/blood.tar.gz" | sha256sum -c -; \
    tar -xzf /tmp/blood.tar.gz -C /opt/blood; \
    rm -f /tmp/blood.tar.gz; \
    /opt/blood/blood --version

ENV PATH="/opt/blood:${PATH}"

WORKDIR /app

# Fetch the locked Git dependencies first (package.lock pins blood-web and
# Blood's own packages), so this layer caches across application edits.
COPY package.blood package.lock ./
RUN blood pkg fetch

# Copy the app source (modules/** are compile-time copy-in sources) and build
# the release binary offline against the fetched cache and frozen lockfile.
COPY . .
RUN blood build app.main -o target/app --opt 3 --lto full --offline --frozen

# ---- Runtime stage --------------------------------------------------------
FROM debian:trixie-slim AS runtime

ENV APP_ENV=production \
    HOST=0.0.0.0 \
    PORT=8080 \
    DATABASE_PATH=/data/app.db \
    APP_ROOT=/app

# ca-certificates keeps future outbound HTTPS integrations working; the libc
# runtime is in the base image. No toolchain, git, or JS runtime is installed.
RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates \
    && rm -rf /var/lib/apt/lists/* \
    && mkdir -p /app/target /app/data /data

WORKDIR /app

COPY --from=build /app/target/app ./target/app
COPY public ./public

EXPOSE 8080

# The platform probes /health through its proxy. Running this image directly
# answers GET /health on PORT. Migrations also run automatically on server
# start; migrate/seed remain available as one-shot commands shown above.
CMD ["/app/target/app"]
