#!/usr/bin/env bash
# 决定这次 CI 要不要发布新版本（规则和 Windows 仓库的同名脚本相同）。
#
#   release-version.sh <事件名，如 push> <ref，如 refs/heads/main>
#
# 版本号只来自 App/Info.plist 的 CFBundleShortVersionString（和 Windows 版同号）。规则：
#   - 版本号必须是 X.Y.Z，CFBundleVersion 必须和它相同。
#   - v<版本号> 这个 tag 已存在：这个版本已经发过，这次只构建 / 测试，不发布。
#     （改了代码没升版本号 → 不会重新发布，也不会覆盖已有的 Release。）
#   - tag 不存在：版本号必须比已发布的最新版本高，否则直接失败（防止版本号倒退或写错）。
#     只有推送到 main 时才发布；PR 和手动运行只做这项检查。
#
# 结果写到 $GITHUB_OUTPUT（version / tag / release），本地运行时打印到标准输出。
# 需要完整的 tag 列表：checkout 时用 fetch-depth: 0。
set -euo pipefail

EVENT="${1:?缺少事件名}"
REF="${2:?缺少 ref}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

fail() {
  echo "::error::$1" >&2
  exit 1
}

read_plist() {
  python3 -c 'import plistlib,sys; print(plistlib.load(open(sys.argv[1],"rb")).get(sys.argv[2],""))' "$ROOT/App/Info.plist" "$1"
}
version="$(read_plist CFBundleShortVersionString)"
build="$(read_plist CFBundleVersion)"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "App/Info.plist 的版本号“$version”不是 X.Y.Z 格式"
[[ "$build" == "$version" ]] || fail "App/Info.plist 里 CFBundleVersion（$build）和 CFBundleShortVersionString（$version）不一致，两个一起改。"
tag="v$version"

latest="$(git -C "$ROOT" tag --list 'v[0-9]*' | sort -V | tail -n 1)"

if git -C "$ROOT" rev-parse -q --verify "refs/tags/$tag" >/dev/null; then
  release=false
  echo "版本 $version 已经发布过（$tag 已存在），这次只构建和测试。要发布请先升 App/Info.plist 的版本号。"
else
  if [[ -n "$latest" ]]; then
    highest="$(printf '%s\n%s\n' "$latest" "$tag" | sort -V | tail -n 1)"
    [[ "$highest" == "$tag" ]] || fail "版本号 $version 低于已发布的最新版本 ${latest#v}，不能倒退。"
  fi
  if [[ "$EVENT" == "push" && "$REF" == "refs/heads/main" ]]; then
    release=true
    echo "新版本 $version（上一个：${latest:-无}），构建通过后发布 $tag。"
  else
    release=false
    echo "新版本 $version（上一个：${latest:-无}），合并到 main 后发布。"
  fi
fi

out="${GITHUB_OUTPUT:-/dev/stdout}"
{
  echo "version=$version"
  echo "tag=$tag"
  echo "release=$release"
} >> "$out"
