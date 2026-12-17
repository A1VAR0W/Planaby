#!/bin/bash
# XcodeGen (y ldid con `ldid`) ya compilados, con versión y huella fijas. Con brew se compilaban
# desde cero en el Mac Intel de GitHub: unos 18 minutos por build.
set -euo pipefail

dir="$RUNNER_TEMP/tools"
mkdir -p "$dir/bin"

fetch() { # url destino sha256
  curl -fsSL --retry 3 -o "$2" "$1"
  echo "$3  $2" | shasum -a 256 -c -
}

fetch https://github.com/yonaskolb/XcodeGen/releases/download/2.49.1/xcodegen.zip "$dir/xcodegen.zip" \
  85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b
unzip -q -o "$dir/xcodegen.zip" -d "$dir"
xcodegen=$(find "$dir" -type f -name xcodegen -perm -u+x | head -1)
test -n "$xcodegen"
echo "$(dirname "$xcodegen")" >> "$GITHUB_PATH"

if [ "${1:-}" = ldid ]; then
  case "$(uname -m)" in
    arm64) name=ldid_macosx_arm64 sum=99b8c3052c188184e259b9c512f8ceb7c40ca89e44c99bb96b38c4bd635ff4df ;;
    *) name=ldid_macosx_x86_64 sum=d15baf446b7908b202210f3d852e8ba794c6fba4d7f83fe55f9db89b2a2ff9f6 ;;
  esac
  fetch "https://github.com/ProcursusTeam/ldid/releases/download/v2.1.5-procursus8/$name" "$dir/bin/ldid" "$sum"
  chmod +x "$dir/bin/ldid"
  echo "$dir/bin" >> "$GITHUB_PATH"
fi
