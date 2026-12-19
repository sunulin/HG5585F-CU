#!/usr/bin/env bash
# 把本目录（HG5585F-CU 定制构建仓库）推送到自己的 GitHub，并可选触发首次构建。
#
# 用法：
#   GITHUB_TOKEN=<PAT> bash push-to-github.sh
#   GITHUB_TOKEN=<PAT> REPO_NAME=HG5585F-CU TRIGGER_BUILD=1 bash push-to-github.sh
#
# PAT 需要 repo 权限（创建/推送仓库）+ workflow 权限（含 .github/workflows 改动）。
set -euo pipefail

TOKEN="${GITHUB_TOKEN:-${GH_TOKEN:-}}"
[ -n "$TOKEN" ] || {
  echo "缺少 GITHUB_TOKEN（或 GH_TOKEN）。请创建具备 repo + workflow 权限的 Personal Access Token。"
  echo "创建地址：https://github.com/settings/personal-access-tokens"
  exit 1
}
REPO_NAME="${REPO_NAME:-HG5585F-CU}"
TRIGGER_BUILD="${TRIGGER_BUILD:-1}"
FORCE_PUSH="${FORCE_PUSH:-0}"
DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$DIR"

api() {
  curl -fsSL -m 30 \
    -H "Authorization: Bearer $TOKEN" \
    -H "Accept: application/vnd.github+json" \
    -H "X-GitHub-Api-Version: 2022-11-28" "$@"
}

USER_LOGIN="$(api https://api.github.com/user | grep -m1 '"login"' | sed -E 's/.*"login": *"([^"]+)".*/\1/')"
[ -n "$USER_LOGIN" ] || { echo "无法获取 GitHub 登录名，请检查 PAT"; exit 1; }
echo "GitHub 账号: $USER_LOGIN"
echo "目标仓库:   $USER_LOGIN/$REPO_NAME"

# 仓库不存在则创建（私有 false、不自动初始化，避免 README 冲突）
CODE="$(curl -s -m 30 -o /tmp/gh-repo-check.json -w '%{http_code}' \
  -H "Authorization: Bearer $TOKEN" \
  "https://api.github.com/repos/$USER_LOGIN/$REPO_NAME")"
if [ "$CODE" = "404" ]; then
  api -X POST https://api.github.com/user/repos \
    -d "{\"name\":\"$REPO_NAME\",\"description\":\"HG5585F-CU 定制固件：PassWall / VNT 1.2.16 / EasyTier（基于 an7581-an7583 R16c）\",\"private\":false,\"has_issues\":true}" \
    > /tmp/gh-repo-create.json
  echo "已创建仓库 https://github.com/$USER_LOGIN/$REPO_NAME"
else
  echo "仓库已存在（HTTP $CODE），直接推送"
fi

# 初始化本地仓库（不修改任何已有 .git 之外的文件）
if [ ! -d .git ]; then
  git init -b main >/dev/null
fi
git add -A
if git diff --cached --quiet; then
  echo "无新提交（工作区与上次提交一致）"
else
  git -c user.name="${GIT_USER_NAME:-$USER_LOGIN}" \
      -c user.email="${GIT_USER_EMAIL:-$USER_LOGIN@users.noreply.github.com}" \
      commit -q -m "HG5585F-CU 定制版：PassWall / VNT 1.2.16 / EasyTier 单机型构建"
fi
git remote remove origin 2>/dev/null || true
git remote add origin "https://github.com/$USER_LOGIN/$REPO_NAME.git"

# 用 extraHeader 传 token，避免把凭据写进 remote URL
AUTH_BASIC="$(printf 'x-access-token:%s' "$TOKEN" | base64 -w0 2>/dev/null || printf 'x-access-token:%s' "$TOKEN" | base64)"
PUSH_ARGS=(-c "http.extraHeader=Authorization: Basic $AUTH_BASIC" push -u origin main)
[ "$FORCE_PUSH" = "1" ] && PUSH_ARGS+=(--force)
git "${PUSH_ARGS[@]}"
echo "已推送 main"

if [ "$TRIGGER_BUILD" = "1" ]; then
  RET="$(api -X POST \
    "https://api.github.com/repos/$USER_LOGIN/$REPO_NAME/actions/workflows/build-hg5585f-cu.yml/dispatches" \
    -d '{"ref":"main"}' -w '%{http_code}' -o /dev/null || true)"
  if [ "$RET" = "204" ]; then
    echo "已触发首次构建"
  else
    echo "::warning::手动触发返回 HTTP $RET（push 事件通常已自动触发，可到 Actions 页确认）"
  fi
fi

echo
echo "仓库:    https://github.com/$USER_LOGIN/$REPO_NAME"
echo "Actions: https://github.com/$USER_LOGIN/$REPO_NAME/actions"
echo "Release: https://github.com/$USER_LOGIN/$REPO_NAME/releases"
