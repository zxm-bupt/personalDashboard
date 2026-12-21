#!/usr/bin/env bash
# 把 macOS 构建产物整理成发布用的文件。
#
#   collect-release-assets.sh <版本号，如 0.9.2> <下载的产物目录> <输出目录>
#
# 1. DMG 必须正好一个，少了或多了都直接失败，不发出缺文件的 Release。
# 2. 统一成 ASCII 文件名（GitHub 会改写资源名里的非 ASCII 字符）。bundle-app.sh 已经用了这个名字，这里再保证一次。
# 版本号由 release-version.sh 从 App/Info.plist 读出并检查过。
set -euo pipefail
if [[ $# -ne 3 ]]; then
  echo "用法：$0 <版本号> <产物目录> <输出目录>" >&2
  exit 2
fi
VERSION="$1"
ARTIFACTS="$2"
OUT="$3"

fail() {
  echo "::error::$1" >&2
  exit 1
}

mkdir -p "$OUT"
found=()
while IFS= read -r -d '' file; do
  found+=("$file")
done < <(find "$ARTIFACTS" -type f -name '*.dmg' -print0)

if [[ ${#found[@]} -ne 1 ]]; then
  printf '  %s\n' "${found[@]}" >&2
  fail "需要正好一个 DMG，实际找到 ${#found[@]} 个"
fi
target="personal-workbench_${VERSION}_macos-arm64.dmg"
cp "${found[0]}" "$OUT/$target"
echo "$(basename "${found[0]}")  →  $target"
