# syntax=docker/dockerfile:1
# Admin panel (Flutter Web) served by nginx. ONE image for every environment: the API and
# Keycloak addresses come from environment variables at container start (config.json).
#
# Build context = mobile/ (pub workspace: the app uses packages/core and packages/api_client):
#   docker build -f mobile/apps/admin_web/Dockerfile -t podwozka-admin mobile

# --- build: official Flutter SDK archive (no maintained image for 3.47.1), checksum-verified ---
FROM debian:13-slim AS build

ARG FLUTTER_VERSION=3.47.1
ARG FLUTTER_SHA256=a1d8166c0309267cb7dc99f1424eecf08b86946ad3b50723c6f59945964aea45

RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates curl git unzip xz-utils \
    && rm -rf /var/lib/apt/lists/*

RUN curl -fsSL -o /tmp/flutter.tar.xz \
      "https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_${FLUTTER_VERSION}-stable.tar.xz" \
    && echo "${FLUTTER_SHA256}  /tmp/flutter.tar.xz" | sha256sum -c - \
    && tar -xJf /tmp/flutter.tar.xz -C /opt \
    && rm /tmp/flutter.tar.xz \
    && git config --global --add safe.directory /opt/flutter

ENV PATH="/opt/flutter/bin:${PATH}" \
    FLUTTER_SUPPRESS_ANALYTICS=true \
    PUB_CACHE=/root/.pub-cache

RUN flutter config --no-analytics --no-cli-animations >/dev/null \
    && flutter precache --web --no-android --no-ios

WORKDIR /src
# Workspace manifests first (cached `pub get`): every member's pubspec must be present.
COPY pubspec.yaml pubspec.lock analysis_options.yaml ./
COPY packages/core/pubspec.yaml packages/core/
COPY packages/api_client/pubspec.yaml packages/api_client/
COPY apps/passenger/pubspec.yaml apps/passenger/
COPY apps/driver/pubspec.yaml apps/driver/
COPY apps/admin_web/pubspec.yaml apps/admin_web/
RUN flutter pub get --enforce-lockfile

COPY packages/ packages/
COPY apps/admin_web/ apps/admin_web/
WORKDIR /src/apps/admin_web
# --no-web-resources-cdn: CanvasKit is served by nginx, not fetched from gstatic.com.
RUN flutter build web --release --no-web-resources-cdn

# --- runtime: nginx as a non-root user (uid 101), port 8080 ---
FROM nginxinc/nginx-unprivileged:1.30.1-alpine

COPY apps/admin_web/docker/nginx.conf /etc/nginx/conf.d/default.conf
COPY apps/admin_web/docker/security-headers.inc /etc/nginx/conf.d/security-headers.inc
COPY --chmod=0755 apps/admin_web/docker/40-admin-config.sh /docker-entrypoint.d/40-admin-config.sh
COPY --from=build /src/apps/admin_web/build/web /usr/share/nginx/html

# Defaults = local docker compose stack; Azure sets both (infra/azure/resources.bicep).
ENV API_BASE_URL=http://localhost:8000 \
    OIDC_ISSUER=http://localhost:8080/realms/podwozka

EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=3s CMD wget -q -O /dev/null http://127.0.0.1:8080/healthz || exit 1
