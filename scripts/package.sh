#!/bin/sh
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
version=$(sed -n 's/^ *\.version = "\(.*\)",$/\1/p' "$root/build.zig.zon")
dist="$root/dist"
targets="aarch64-macos x86_64-macos aarch64-linux-musl x86_64-linux-musl"

if [ -z "$version" ]; then
  echo "package.sh: no version in build.zig.zon" >&2
  exit 1
fi

rm -rf "$dist"
mkdir -p "$dist"

for target in $targets; do
  name="gitte-$version-${target%-musl}"
  stage="$dist/$name"
  (cd "$root" && zig build -Dtarget="$target" -Doptimize=ReleaseSafe --prefix "$stage/build")
  cp "$stage/build/bin/gitte" "$stage/gitte"
  rm -rf "$stage/build"
  cp "$root/LICENSE" "$root/README.md" "$stage/"
  cp -R "$root/licenses" "$stage/"
  tar -C "$dist" -czf "$dist/$name.tar.gz" "$name"
  rm -rf "$stage"
done

(cd "$dist" && shasum -a 256 gitte-*.tar.gz > checksums.txt)
ls "$dist"/gitte-*.tar.gz "$dist/checksums.txt"
