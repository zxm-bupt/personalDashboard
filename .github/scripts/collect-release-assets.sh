#!/usr/bin/env bash
# 把 macOS 构建产物整理成发布用的文件。
#
#   collect-release-assets.sh <tag，如 v0.8.1> <下载的产物目录> <输出目录>
#
# 1. tag 必须和 App/Info.plist 的版本号一致：避免忘了升版本号就打 tag，发出一个安装包里版本号对不上的 Release。
# 2. DMG 必须正好一个，少了或多了都直接失败，不发出缺文件的 Release。
# 3. 统一成 ASCII 文件名（GitHub 会改写资源名里的非 ASCII 字符）。bundle-app.sh 已经用了这个名字，这里再保证一次。
set -euo pipefail

if [[ $# -ne 3 ]]; then
  echo "用法：$0 <tag> <产物目录> <输出目录>" >&2
  exit 2
fi

TAG="$1"
ARTIFACTS="$2"
OUT="$3"
VERSION="${TAG#v}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

fail() {
  echo "::error::$1" >&2
  exit 1
}

[[ "$TAG" == v* ]] || fail "tag “$TAG” 不是 v 开头"

# 版本号只在 App/Info.plist（和 Windows 版同号）。publish 跑在 Linux 上，用 python 读 plist
plist_version="$(python3 -c 'import plistlib,sys; print(plistlib.load(open(sys.argv[1],"rb"))["CFBundleShortVersionString"])' "$ROOT/App/Info.plist")"
[[ "$plist_version" == "$VERSION" ]] || fail "tag 是 $TAG，但 App/Info.plist 里的版本号是 $plist_version。先升版本号再打 tag。"

mkdir -p "$OUT"

pick() {
  local pattern="$1" target="$2"
  local found=()
  while IFS= read -r -d '' file; do
    found+=("$file")
  done < <(find "$ARTIFACTS" -type f -name "$pattern" -print0)

  if [[ ${#found[@]} -ne 1 ]]; then
    printf '  %s\n' "${found[@]}" >&2
    fail "需要正好一个 $pattern，实际找到 ${#found[@]} 个"
  fi
  cp "${found[0]}" "$OUT/$target"
  echo "$(basename "${found[0]}")  →  $target"
}

pick '*.dmg' "personal-workbench_${VERSION}_macos-arm64.dmg"
