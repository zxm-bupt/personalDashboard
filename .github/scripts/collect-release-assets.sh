#!/usr/bin/env bash
# 把两个平台的构建产物整理成发布用的文件。
#
#   collect-release-assets.sh <tag，如 v0.8.1> <下载的产物目录> <输出目录>
#
# 1. tag 必须和三个版本号文件一致：避免忘了升版本号就打 tag，发出一个安装包里版本号对不上的 Release。
# 2. 每种安装包必须正好一个，少了或多了都直接失败，不发出缺文件的 Release。
# 3. 换成 ASCII 文件名：应用名是中文，Tauri 生成的 DMG 名会被去掉成 `_0.8.0_aarch64.dmg`，
#    GitHub 也会改写资源名里的非 ASCII 字符。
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

package_version="$(node -p "require('$ROOT/package.json').version")"
tauri_version="$(node -p "require('$ROOT/src-tauri/tauri.conf.json').version")"
cargo_version="$(sed -n 's/^version = "\(.*\)"$/\1/p' "$ROOT/src-tauri/Cargo.toml" | head -n 1)"

for pair in "package.json=$package_version" "tauri.conf.json=$tauri_version" "Cargo.toml=$cargo_version"; do
  file="${pair%%=*}"
  value="${pair#*=}"
  [[ "$value" == "$VERSION" ]] || fail "tag 是 $TAG，但 $file 里的版本号是 $value。先升版本号再打 tag。"
done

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
pick '*.msi' "personal-workbench_${VERSION}_windows-x64.msi"
pick '*-setup.exe' "personal-workbench_${VERSION}_windows-x64-setup.exe"
