#!/bin/sh
# Runs at container start (nginx image: /docker-entrypoint.d/*.sh), before nginx.
# Writes the panel's runtime config (config.json, read by lib/config/admin_config.dart) and
# the Content-Security-Policy header from API_BASE_URL and OIDC_ISSUER, so ONE image works
# locally and on staging. Runs as the nginx user: output goes to /tmp (writable).
set -eu

out=/tmp/admin
mkdir -p "$out"

api="${API_BASE_URL:?API_BASE_URL is required}"
issuer="${OIDC_ISSUER:?OIDC_ISSUER is required}"

# Plain http(s) URLs only: they are pasted into JSON and an nginx directive unescaped.
for value in "$api" "$issuer"; do
  if ! printf '%s' "$value" | grep -Eq '^https?://[A-Za-z0-9._:/-]+$'; then
    echo "40-admin-config: invalid URL: $value" >&2
    exit 1
  fi
done

origin() { printf '%s' "$1" | sed -E 's#^(https?://[^/]+).*#\1#'; }
api_origin=$(origin "$api")
kc_origin=$(origin "$issuer")

printf '{"apiBaseUrl":"%s","oidcIssuer":"%s"}\n' "$api" "$issuer" > "$out/config.json"

# connect-src: API + Keycloak (discovery, token endpoint), Blob Storage (document images are
# fetched when the account has the CORS rule from Bicep) and Google fonts that Flutter loads
# for missing glyphs. img-src: otherwise Image.network falls back to a plain <img> (Azurite on
# http://localhost:10000 locally has no CORS rule). wasm-unsafe-eval: CanvasKit.
# frame-src: PDF documents are previewed inside the panel in an <iframe> (lib/ui/pdf_preview_web.dart);
# without it the frame falls back to default-src and the browser blocks it.
csp="default-src 'self'; script-src 'self' 'wasm-unsafe-eval'; style-src 'self' 'unsafe-inline'"
csp="$csp; img-src 'self' data: blob: https: http://localhost:*; font-src 'self' data: https://fonts.gstatic.com"
csp="$csp; connect-src 'self' $api_origin $kc_origin https://*.blob.core.windows.net https://fonts.gstatic.com"
csp="$csp; frame-src https://*.blob.core.windows.net http://localhost:*"
csp="$csp; frame-ancestors 'none'; base-uri 'self'; form-action 'self' $kc_origin; object-src 'none'"
printf 'add_header Content-Security-Policy "%s" always;\n' "$csp" > "$out/csp.conf"

echo "40-admin-config: API $api, Keycloak $issuer"
