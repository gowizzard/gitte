#!/bin/sh
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
version=$(sed -n 's/^ *\.version = "\(.*\)",$/\1/p' "$root/build.zig.zon")
sums="$root/dist/checksums.txt"
base="https://github.com/gowizzard/gitte/releases/download/v$version"

if [ ! -f "$sums" ]; then
  echo "formula.sh: run scripts/package.sh first" >&2
  exit 1
fi

sum() {
  awk -v file="gitte-$version-$1.tar.gz" '$2 == file { print $1 }' "$sums"
}

cat <<EOF
class Gitte < Formula
  desc "Simple Git client for the terminal"
  homepage "https://github.com/gowizzard/gitte"
  version "$version"
  license "MIT"

  on_macos do
    on_arm do
      url "$base/gitte-$version-aarch64-macos.tar.gz"
      sha256 "$(sum aarch64-macos)"
    end
    on_intel do
      url "$base/gitte-$version-x86_64-macos.tar.gz"
      sha256 "$(sum x86_64-macos)"
    end
  end

  on_linux do
    on_arm do
      url "$base/gitte-$version-aarch64-linux.tar.gz"
      sha256 "$(sum aarch64-linux)"
    end
    on_intel do
      url "$base/gitte-$version-x86_64-linux.tar.gz"
      sha256 "$(sum x86_64-linux)"
    end
  end

  def install
    bin.install "gitte"
  end

  test do
    assert_match version.to_s, shell_output("#{bin}/gitte --version")
  end
end
EOF
