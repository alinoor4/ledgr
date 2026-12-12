#!/usr/bin/env bash
# Publishes the version in pubspec.yaml as a GitHub Release: tests, builds the signed APK, checks it, tags, uploads.
# Before running: bump `version:` in pubspec.yaml, add its section to CHANGELOG.md, commit both on main.
# Usage: tool/release.sh            (takes ~15 minutes, most of it the release build)
set -euo pipefail
cd "$(dirname "$0")/.."

full=$(sed -n 's/^version: *//p' pubspec.yaml)
version=${full%%+*}
tag="v$version"
tools="${LOCALAPPDATA:-$HOME/AppData/Local}/Android/Sdk/build-tools/37.0.0"
apk=build/app/outputs/flutter-apk/app-release.apk
fail() { echo "release: $*" >&2; exit 1; }

# The checks that keep a bad release from going out
[ "$(git branch --show-current)" = main ] || fail "not on main"
[ -z "$(git status --porcelain)" ] || fail "uncommitted changes"
git fetch -q origin
[ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || fail "main differs from origin/main: push or pull first"
git rev-parse -q --verify "refs/tags/$tag" >/dev/null && fail "tag $tag exists: bump the version in pubspec.yaml"
[ -f android/key.properties ] || fail "android/key.properties missing: the APK would be signed with the debug key"
notes=$(awk -v h="## $version " 'index($0, h) == 1 {f = 1; next} /^## / {f = 0} f' CHANGELOG.md)
[ -n "$notes" ] || fail "CHANGELOG.md has no '## $version ' section"

echo "== $tag: tests"
flutter test
echo "== $tag: release build"
flutter build apk --release

# A wrong key strands every installed copy; an INTERNET permission breaks the privacy promise
"$tools/apksigner.bat" verify --print-certs "$apk" | grep -q "CN=LEDGR" || fail "APK not signed with the LEDGR release key"
! "$tools/aapt2.exe" dump permissions "$apk" | grep -q "android.permission.INTERNET" || fail "APK asks for INTERNET"

cp "$apk" build/ledgr.apk # the README links releases/latest/download/ledgr.apk: keep this name
git tag -a "$tag" -m "LEDGR $version"
git push origin "$tag"
gh release create "$tag" build/ledgr.apk --title "LEDGR $version" --notes "$notes"
echo "== published: https://github.com/alinoor4/ledgr/releases/tag/$tag"
