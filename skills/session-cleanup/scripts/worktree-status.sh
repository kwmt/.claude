#!/usr/bin/env bash
# 読み取り専用: git worktree ごとの状態を TSV で出す。何も削除・変更しない（git fetch --prune を除く）。
#
# 使い方: worktree-status.sh [リポジトリのパス] [--no-fetch]
# 出力列（タブ区切り、1行目はヘッダ）:
#   verdict  path  branch  dirty  unpushed  pr  pr_state  in_base  note
#   verdict: DELETE_OK / KEEP / PRUNABLE / MAIN / EXTERNAL
#     DELETE_OK = 未コミット 0・未 push 0、かつ (PR が MERGED/CLOSED、またはベースブランチに取り込み済み)
#     KEEP      = それ以外（作業中・未 push・PR オープン・判定不能）
#     PRUNABLE  = ディレクトリが消えていて git worktree prune で片付くだけのもの
#     MAIN      = メインのチェックアウト（対象外）
#     EXTERNAL  = .claude/worktrees の外に手で作った worktree（既定では対象外、情報として出す）
# セッションの状態（working など）はこのスクリプトでは見ない。SKILL.md の手順で list_sessions と突き合わせる。
set -uo pipefail

repo="${1:-.}"
fetch=1
[[ "${2:-}" == "--no-fetch" || "${1:-}" == "--no-fetch" ]] && fetch=0
[[ "${1:-}" == "--no-fetch" ]] && repo="."

main=$(git -C "$repo" worktree list --porcelain | awk 'NR==1{print $2; exit}')
[[ -z "$main" ]] && { echo "git リポジトリではありません: $repo" >&2; exit 1; }

if (( fetch )); then
  git -C "$main" fetch --prune --quiet origin 2>/dev/null || echo "# warn: git fetch に失敗（ネットワーク/サンドボックス）。remote の情報が古い可能性あり" >&2
fi

base=$(git -C "$main" symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null)
if [[ -z "$base" ]]; then
  for b in origin/develop origin/main origin/master; do
    git -C "$main" rev-parse --verify --quiet "$b" >/dev/null && { base=$b; break; }
  done
fi

# PR 情報は 1 回でまとめて取る（ブランチ名 -> 番号/状態/head の SHA）
prs="" prs_ok=""
if command -v gh >/dev/null; then
  if prs=$(cd "$main" && gh pr list --state all --author @me --limit 500 \
        --json number,state,headRefName,headRefOid \
        --jq '.[] | [.headRefName, (.number|tostring), .state, .headRefOid] | @tsv' 2>/dev/null); then
    prs_ok=1
  else
    echo "# warn: gh pr list に失敗（サンドボックス外で実行してください）。PR 列は空になります" >&2
  fi
fi

printf 'verdict\tpath\tbranch\tdirty\tunpushed\tpr\tpr_state\tin_base\tnote\n'

# porcelain をブロック単位で読む
path="" branch="" prunable="" locked=""
emit() {
  [[ -z "$path" ]] && return
  local verdict note="" dirty="-" unpushed="-" pr="-" pr_state="-" in_base="-"
  local br="${branch#refs/heads/}"; [[ -z "$br" ]] && br="(detached)"
  [[ -n "$locked" ]] && note="locked "
  if [[ "$path" == "$main" ]]; then
    printf 'MAIN\t%s\t%s\t-\t-\t-\t-\t-\tメインのチェックアウト\n' "$path" "$br"; return
  fi
  if [[ -n "$prunable" || ! -d "$path" ]]; then
    printf 'PRUNABLE\t%s\t%s\t-\t-\t-\t-\t-\tディレクトリが無い\n' "$path" "$br"; return
  fi

  dirty=$(git -C "$path" status --porcelain 2>/dev/null | wc -l | tr -d ' ')

  # PR（ブランチ名で引く）
  local line
  line=$(printf '%s\n' "$prs" | awk -F'\t' -v b="$br" '$1==b{print; exit}')
  local pr_head=""
  # 自分の PR に無ければ、他人の PR（レビューのためにチェックアウトしたもの等）をブランチ名で引き直す
  if [[ -z "$line" && "$br" != "(detached)" && -n "$prs_ok" ]]; then
    line=$(cd "$main" && gh pr list --state all --head "$br" --limit 1 \
           --json number,state,headRefName,headRefOid \
           --jq '.[] | [.headRefName, (.number|tostring), .state, .headRefOid] | @tsv' 2>/dev/null)
  fi
  if [[ -n "$line" ]]; then
    pr=$(cut -f2 <<<"$line"); pr_state=$(cut -f3 <<<"$line"); pr_head=$(cut -f4 <<<"$line")
  fi

  # 未 push: どの remote ブランチからも辿れないコミット数。
  # ただし PR の head（マージ後に remote ブランチが消えていても GitHub に残る）に含まれるなら push 済みとみなす。
  unpushed=$(git -C "$path" rev-list --count HEAD --not --remotes 2>/dev/null || echo "?")
  if [[ "$unpushed" != "0" && -n "$pr_head" ]]; then
    if [[ "$(git -C "$path" rev-parse HEAD)" == "$pr_head" ]] \
       || git -C "$path" merge-base --is-ancestor HEAD "$pr_head" 2>/dev/null; then
      unpushed=0; note+="PRのheadで push 済み "
    fi
  fi

  if [[ -n "$base" ]]; then
    if git -C "$path" merge-base --is-ancestor HEAD "$base" 2>/dev/null; then in_base=yes; else in_base=no; fi
  fi

  [[ "$path" != *"/.claude/worktrees/"* ]] && { verdict=EXTERNAL; note+=".claude/worktrees の外"; }
  if [[ -z "${verdict:-}" ]]; then
    if [[ "$dirty" == "0" && "$unpushed" == "0" ]] \
       && [[ "$pr_state" == "MERGED" || "$pr_state" == "CLOSED" || ( "$pr" == "-" && "$in_base" == "yes" ) ]]; then
      verdict=DELETE_OK
    else
      verdict=KEEP
      [[ "$dirty" != "0" ]] && note+="未コミットあり "
      [[ "$unpushed" != "0" ]] && note+="未pushあり "
      [[ "$pr_state" == "OPEN" ]] && note+="PRオープン "
      [[ "$pr" == "-" && "$in_base" == "no" ]] && note+="PRなし・ベース未取り込み "
    fi
  fi
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$verdict" "$path" "$br" "$dirty" "$unpushed" "$pr" "$pr_state" "$in_base" "${note% }"
}

while IFS= read -r l; do
  case "$l" in
    worktree\ *) emit; path="${l#worktree }"; branch="" prunable="" locked="" ;;
    branch\ *) branch="${l#branch }" ;;
    prunable*) prunable=1 ;;
    locked*) locked=1 ;;
  esac
done < <(git -C "$main" worktree list --porcelain)
emit
