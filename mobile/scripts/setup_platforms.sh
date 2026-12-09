#!/usr/bin/env bash
# One-time: generates android/ and ios/ folders for both apps and configures:
#   - http://localhost allowed in DEBUG builds only (local Keycloak/API)
# Run from mobile/:  ./scripts/setup_platforms.sh     then commit the generated folders.
set -euo pipefail
# On Windows (Git Bash) python3 may be the Store stub: run with PYTHON=python.
cd "$(dirname "$0")/.."

setup_app() {
  local dir="$1" project="$2" scheme="$3" display="$4"
  echo "==> $dir"
  (cd "$dir" && flutter create --org pl.podwozka --project-name "$project" \
      --platforms android,ios --no-pub --no-overwrite .)
  rm -f "$dir/test/widget_test.dart" "$dir/README.md"   # template leftovers

  "${PYTHON:-python3}" - "$dir" "$scheme" "$display" <<'PY'
import pathlib, re, sys
app, scheme, display = sys.argv[1], sys.argv[2], sys.argv[3]
root = pathlib.Path(app)

# --- Android: app label ---
manifest = root / "android/app/src/main/AndroidManifest.xml"
m = manifest.read_text(encoding="utf-8")
m = re.sub(r'android:label="[^"]*"', f'android:label="{display}"', m, count=1)
manifest.write_text(m, encoding="utf-8")

# --- Android: cleartext http only in debug builds ---
debug_manifest = root / "android/app/src/debug/AndroidManifest.xml"
d = debug_manifest.read_text(encoding="utf-8")
if "usesCleartextTraffic" not in d:
    d = d.replace("</manifest>", '    <application android:usesCleartextTraffic="true" />\n</manifest>')
    debug_manifest.write_text(d, encoding="utf-8")

# --- iOS: display name + local networking (dev) ---
plist = root / "ios/Runner/Info.plist"
p = plist.read_text(encoding="utf-8")
if "NSAllowsLocalNetworking" not in p:
    block = """	<key>NSAppTransportSecurity</key>
	<dict>
		<key>NSAllowsLocalNetworking</key>
		<true/>
	</dict>
"""
    idx = p.rfind("</dict>")
    p = p[:idx] + block + p[idx:]
p = re.sub(r"(<key>CFBundleDisplayName</key>\s*<string>)[^<]*(</string>)", rf"\g<1>{display}\g<2>", p)
plist.write_text(p, encoding="utf-8")
print(f"configured {app}: scheme={scheme}")
PY
}

setup_app apps/passenger podwozka_passenger pl.podwozka.passenger "Podwózka"
setup_app apps/driver podwozka_driver pl.podwozka.driver "Podwózka Kierowca"

flutter pub get
echo "OK. Teraz: git add apps/*/android apps/*/ios && git commit"
