#!/bin/bash
# PreToolUse（Bash）のフック。`gh pr create` の前に、E2E が要る変更に E2E を書いたかを確かめる。
#
# プロジェクトごとの対象は、そのリポジトリの git のローカル設定に書く（コミットされず、worktree 間で共有される）。
# 設定の無いリポジトリでは何もしない。
#
#   git config --add e2e-guard.target 'app/src/main/'          # E2E が要る変更（パスの先頭。glob 可）
#   git config --add e2e-guard.target 'feature/*/src/main/'
#   git config --add e2e-guard.scenario '.maestro/smoke/'      # E2E のシナリオの置き場（ここを変えたら「書いた」とみなす）
#   git config e2e-guard.base develop                           # 比べる相手（省略時は --base、無ければ origin/HEAD）
#
# target に当たる変更があり、scenario の変更が無ければ、PR の作成を止める（exit 2）。
# 書かないと決めたときは、ブランチのどれかのコミットにトレーラ `E2E-Skip: <理由>` を書けば通る。
# 判定できないとき（比べる相手が無いなど）は止めない。

input=$(cat)
[ "$(jq -r '.tool_name // empty' <<<"$input" 2>/dev/null)" = "Bash" ] || exit 0
command=$(jq -r '.tool_input.command // empty' <<<"$input" 2>/dev/null)
cwd=$(jq -r '.cwd // empty' <<<"$input" 2>/dev/null)

# gh pr create だけを見る（文字列の中に書いただけのものも拾うが、止めるのは下の判定に当たったときだけ）
grep -qE '(^|[;&|(`[:space:]])gh[[:space:]]+pr[[:space:]]+create([[:space:]]|$)' <<<"$command" || exit 0

if [ -n "$cwd" ]; then
  cd "$cwd" 2>/dev/null || exit 0
fi
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || exit 0

targets=$(git config --get-all e2e-guard.target 2>/dev/null)
[ -n "$targets" ] || exit 0
scenarios=$(git config --get-all e2e-guard.scenario 2>/dev/null)

# 比べる相手: --base > e2e-guard.base > origin/HEAD
base=$(grep -oE -- '(--base|-B)(=|[[:space:]]+)[^[:space:];&|]+' <<<"$command" | head -1 | sed -E 's/^(--base|-B)(=|[[:space:]]+)//; s/^["'\'']//; s/["'\'']$//')
[ -n "$base" ] || base=$(git config --get e2e-guard.base 2>/dev/null)
if [ -n "$base" ]; then
  base_ref="origin/$base"
else
  base_ref=$(git symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null)
fi
if [ -z "$base_ref" ] || ! git rev-parse -q --verify "$base_ref^{commit}" >/dev/null; then
  echo "require-e2e: 比べる相手（${base_ref:-origin/HEAD}）が無いので、E2E の確認を飛ばします" >&2
  exit 0
fi

changed=$(git diff --name-only "$base_ref...HEAD" 2>/dev/null)
[ -n "$changed" ] || exit 0

matches() { # $1=パス $2=パターンの一覧（改行区切り）。パターンはパスの先頭として照らす
  local path="$1" pattern
  while IFS= read -r pattern; do
    [ -n "$pattern" ] || continue
    # shellcheck disable=SC2053
    [[ "$path" == $pattern* ]] && return 0
  done <<<"$2"
  return 1
}

hits=()
wrote=0
while IFS= read -r file; do
  if [ -n "$scenarios" ] && matches "$file" "$scenarios"; then
    wrote=1
  elif matches "$file" "$targets"; then
    hits+=("$file")
  fi
done <<<"$changed"

[ ${#hits[@]} -gt 0 ] || exit 0
[ "$wrote" = 1 ] && exit 0

skip=$(git log --format='%(trailers:key=E2E-Skip,valueonly,separator=%x0a)' "$base_ref..HEAD" 2>/dev/null | grep -m1 '[^[:space:]]')
[ -n "$skip" ] && exit 0

{
  echo "E2E を書いていないので、PR の作成を止めました（~/.claude/scripts/require-e2e.sh）。"
  echo "$base_ref からの差分に、E2E が要る変更（git config e2e-guard.target）があります:"
  printf '  %s\n' "${hits[@]:0:15}"
  [ ${#hits[@]} -gt 15 ] && echo "  ほか $(( ${#hits[@]} - 15 )) 件"
  if [ -n "$scenarios" ]; then
    echo "E2E のシナリオの置き場（git config e2e-guard.scenario）に変更がありません:"
    while IFS= read -r scenario; do echo "  $scenario"; done <<<"$scenarios"
  fi
  echo "次のどちらかをしてから、もう一度 PR を作ってください。"
  echo "  - 変更した振る舞いを確かめる E2E のシナリオを足す・直す（プロジェクトに E2E の手順やスキルがあれば、それに従う）"
  echo "  - E2E を書かないなら、その理由をコミットのトレーラ「E2E-Skip: <理由>」に書く（例: 既存の <シナリオ> で確かめている）"
} >&2
exit 2
