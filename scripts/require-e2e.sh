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
# シナリオは、足した・直したものだけを数える（消しただけでは書いたことにしない）。
# 判定するリポジトリとブランチは、コマンドの先頭の `cd <dir> &&`、`--head` を見て決める。
# `--repo` が origin と別のリポジトリを指すとき、`--help` のとき、判定できないとき（比べる相手が無いなど）は止めない。

input=$(cat)
[ "$(jq -r '.tool_name // empty' <<<"$input" 2>/dev/null)" = "Bash" ] || exit 0
command=$(jq -r '.tool_input.command // empty' <<<"$input" 2>/dev/null)
cwd=$(jq -r '.cwd // empty' <<<"$input" 2>/dev/null)

# gh pr create だけを見る（文字列の中に書いただけのものも拾うが、止めるのは下の判定に当たったときだけ）
grep -qE '(^|[;&|(`[:space:]])gh[[:space:]]+pr[[:space:]]+create([[:space:]]|$)' <<<"$command" || exit 0
# ヘルプを見るだけなら PR は作られない
grep -qE '[[:space:]](--help|-h)([[:space:]]|$)' <<<"$command" && exit 0

# オプションの値を取る（--name value / --name=value / -X value。前後の引用符は外す）
option() { # $1=長い名前 $2=短い名前
  grep -oE -- "(--$1|-$2)(=|[[:space:]]+)[^[:space:];&|]+" <<<"$command" | head -1 \
    | sed -E "s/^(--$1|-$2)(=|[[:space:]]+)//; s/^[\"']//; s/[\"']\$//"
}

if [ -n "$cwd" ]; then
  cd "$cwd" 2>/dev/null || exit 0
fi
# `cd <dir> && gh pr create` の形なら、そのディレクトリのリポジトリで判定する
dir=$(grep -oE '^[[:space:]]*cd[[:space:]]+[^;&|]+[[:space:]]*(&&|;)' <<<"$command" | head -1 \
  | sed -E 's/^[[:space:]]*cd[[:space:]]+//; s/[[:space:]]*(&&|;)$//; s/^["'\'']//; s/["'\'']$//')
if [ -n "$dir" ]; then
  dir="${dir/#\~/$HOME}"
  cd "$dir" 2>/dev/null || exit 0
fi
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || exit 0

# --repo で別のリポジトリを指していたら、手元の差分とは関係ないので見ない
repo=$(option repo R)
if [ -n "$repo" ]; then
  origin_url=$(git remote get-url origin 2>/dev/null)
  origin_url="${origin_url%.git}"
  repo="${repo%.git}"
  [[ "$origin_url" == *"/${repo#*github.com/}" || "$origin_url" == *":${repo#*github.com/}" ]] || exit 0
fi

targets=$(git config --get-all e2e-guard.target 2>/dev/null)
[ -n "$targets" ] || exit 0
scenarios=$(git config --get-all e2e-guard.scenario 2>/dev/null)

# 比べる相手: --base > e2e-guard.base > origin/HEAD
base=$(option base B)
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

# PR にするブランチ: --head（owner:branch の owner は外す。手元に無ければ origin の）> HEAD
head_ref=HEAD
head=$(option head H)
if [ -n "$head" ]; then
  head="${head#*:}"
  if git rev-parse -q --verify "refs/heads/$head^{commit}" >/dev/null; then
    head_ref="$head"
  elif git rev-parse -q --verify "refs/remotes/origin/$head^{commit}" >/dev/null; then
    head_ref="origin/$head"
  else
    echo "require-e2e: --head のブランチ（$head）が手元に無いので、E2E の確認を飛ばします" >&2
    exit 0
  fi
fi

changed=$(git diff --name-only "$base_ref...$head_ref" 2>/dev/null)
[ -n "$changed" ] || exit 0
# シナリオは、足した・直したものだけを「書いた」とみなす（消しただけでは書いたことにしない）
written=$(git diff --name-only --diff-filter=ACMR "$base_ref...$head_ref" 2>/dev/null)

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
while IFS= read -r file; do
  [ -n "$scenarios" ] && matches "$file" "$scenarios" && continue
  matches "$file" "$targets" && hits+=("$file")
done <<<"$changed"
[ ${#hits[@]} -gt 0 ] || exit 0

if [ -n "$scenarios" ]; then
  while IFS= read -r file; do
    [ -n "$file" ] && matches "$file" "$scenarios" && exit 0
  done <<<"$written"
fi

skip=$(git log --format='%(trailers:key=E2E-Skip,valueonly,separator=%x0a)' "$base_ref..$head_ref" 2>/dev/null | grep -m1 '[^[:space:]]')
[ -n "$skip" ] && exit 0

{
  echo "E2E を書いていないので、PR の作成を止めました（~/.claude/scripts/require-e2e.sh）。"
  echo "$base_ref からの差分に、E2E が要る変更（git config e2e-guard.target）があります:"
  printf '  %s\n' "${hits[@]:0:15}"
  [ ${#hits[@]} -gt 15 ] && echo "  ほか $(( ${#hits[@]} - 15 )) 件"
  if [ -n "$scenarios" ]; then
    echo "E2E のシナリオの置き場（git config e2e-guard.scenario）に、足した・直したファイルがありません:"
    while IFS= read -r scenario; do echo "  $scenario"; done <<<"$scenarios"
  fi
  echo "次のどちらかをしてから、もう一度 PR を作ってください。"
  echo "  - 変更した振る舞いを確かめる E2E のシナリオを足す・直す（プロジェクトに E2E の手順やスキルがあれば、それに従う）"
  echo "  - E2E を書かないなら、その理由をコミットのトレーラ「E2E-Skip: <理由>」に書く（例: 既存の <シナリオ> で確かめている）"
} >&2
exit 2
