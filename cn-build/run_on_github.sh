#!/usr/bin/env bash
# 我这边用：拿到 fork 仓库名和一个细粒度 PAT 后，把 cn-build 推上 cn 分支、配 Secrets、
# 触发 starling-cn workflow、等到结束并下载 APK。
#
#   GH_TOKEN=github_pat_xxx bash cn-build/run_on_github.sh 你的账号/starling [分支=cn]
#
# PAT 权限（只选这一个仓库）：Contents: Read and write、Actions: Read and write、
# Workflows: Read and write、Secrets: Read and write。仓库建议公开（runner 免费不限分钟）。
set -euo pipefail

repo=${1:?用法: GH_TOKEN=xxx bash cn-build/run_on_github.sh owner/repo [branch]}
branch=${2:-cn}
here=$(cd "$(dirname "$0")" && pwd)          # starling-cn/cn-build
delivery=$(cd "$here/.." && pwd)             # starling-cn
work=${WORK:-$HOME/starling-cn-run}

: "${GH_TOKEN:?先 export GH_TOKEN=你的 PAT}"
export GH_TOKEN
gh auth status -R "$repo" > /dev/null 2>&1 || gh auth status > /dev/null 2>&1 || {
  echo "run_on_github.sh: PAT 不可用" >&2; exit 1; }

echo "== 1/5 克隆 $repo"
rm -rf "$work"
gh repo clone "$repo" "$work" -- --depth 1
cd "$work"

echo "== 2/5 放到 $branch 分支"
git checkout -B "$branch"
mkdir -p .github/workflows cn-build .devcontainer
cp "$delivery/.github/workflows/starling-cn.yml" .github/workflows/
cp "$here/apply.py" "$here/setup.sh" "$here/build.sh" "$here/slashblade.hmod" cn-build/
cp "$delivery/.devcontainer/devcontainer.json" .devcontainer/ 2>/dev/null || true
git config user.name "starling-cn build"
git config user.email "starling-cn@users.noreply.github.com"
git add .github cn-build .devcontainer
git commit -m "starling-cn: 汉化 + 内置 SlashBlade 的构建（cn-build）"
git push -u origin "$branch" --force

echo "== 3/5 配 Secrets"
gh secret set STARLING_CN_KEYSTORE_BASE64 --body "$(cat "$delivery/keystore/starling-cn.b64")" -R "$repo"
gh secret set STARLING_CN_STORE_PASSWORD --body "StarlingCN2026" -R "$repo"
gh secret set STARLING_CN_KEY_PASSWORD --body "StarlingCN2026" -R "$repo"

echo "== 4/5 触发 workflow"
gh workflow run starling-cn.yml -R "$repo" --ref "$branch"
sleep 15
run=$(gh run list -R "$repo" --workflow starling-cn.yml --limit 1 --json databaseId --jq '.[0].databaseId')
echo "run id: $run"

echo "== 5/5 等待（最长 4 小时）"
deadline=$(( $(date +%s) + 4 * 3600 ))
while :; do
  state=$(gh api "repos/$repo/actions/runs/$run" --jq '.status + " " + (.conclusion // "")')
  echo "$(date +%H:%M) $state"
  case "$state" in
    "completed success") break ;;
    "completed "*) echo "run_on_github.sh: 构建失败，日志：" >&2
                   gh run view "$run" -R "$repo" --log-failed 2>/dev/null | tail -60 >&2
                   exit 1 ;;
  esac
  [ "$(date +%s)" -lt "$deadline" ] || { echo "run_on_github.sh: 超时" >&2; exit 1; }
  sleep 60
done

out="$work/apk"
mkdir -p "$out"
gh run download "$run" -R "$repo" -n starling-cn-apk -D "$out"
echo "== 完成"
find "$out" -name '*.apk' -exec ls -lh {} \;
