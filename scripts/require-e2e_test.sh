#!/bin/bash
# require-e2e.sh のテスト。使い捨てのリポジトリを作って、フックの入力を流し込む。
#   ~/.claude/scripts/require-e2e_test.sh
set -u
HOOK="$(cd "$(dirname "$0")" && pwd)/require-e2e.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/require-e2e-test.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t

pass=0
fail=0
check() { # $1=説明 $2=期待する終了コード $3=作業ディレクトリ $4=コマンド
  local input rc
  input=$(jq -n --arg c "$4" --arg d "$3" '{tool_name:"Bash",tool_input:{command:$c},cwd:$d}')
  "$HOOK" <<<"$input" >/dev/null 2>"$WORK/stderr"
  rc=$?
  if [ "$rc" = "$2" ]; then
    pass=$((pass + 1))
    echo "ok   $1"
  else
    fail=$((fail + 1))
    echo "FAIL $1（期待 $2、実際 $rc）"
    sed 's/^/     /' "$WORK/stderr"
  fi
}

# 共通: origin（develop が既定のブランチ）と、そこから切った作業ブランチ
new_repo() { # $1=名前。設定を入れたリポジトリを作り、パスを出す
  local origin="$WORK/$1-origin.git" repo="$WORK/$1"
  git init -q --bare -b develop "$origin"
  git init -q -b develop "$repo"
  (
    cd "$repo" || exit 1
    mkdir -p app/src/main feature/a/src/main feature/a/src/test .maestro/smoke docs
    echo a >app/src/main/A.kt
    echo s >.maestro/smoke/s.yaml
    git add -A && git commit -qm init
    git remote add origin "$origin"
    git push -q origin develop
    git remote set-head origin develop
    git switch -q -c work
  )
  echo "$repo"
}
configure() { # $1=リポジトリ
  git -C "$1" config --add e2e-guard.target 'app/src/main/'
  git -C "$1" config --add e2e-guard.target 'feature/*/src/main/'
  git -C "$1" config --add e2e-guard.scenario '.maestro/smoke/'
}
commit() { # $1=リポジトリ $2=ファイル $3=メッセージ
  mkdir -p "$(dirname "$1/$2")"
  echo "$RANDOM" >>"$1/$2"
  git -C "$1" add -A && git -C "$1" commit -qm "$3"
}

R=$(new_repo plain)
commit "$R" app/src/main/A.kt "change"
check "設定の無いリポジトリでは止めない" 0 "$R" "gh pr create --fill"

R=$(new_repo ui)
configure "$R"
commit "$R" app/src/main/A.kt "change"
check "対象の変更だけなら止める" 2 "$R" "gh pr create --fill"
[ "${VERBOSE:-0}" = 1 ] && sed 's/^/     | /' "$WORK/stderr"
check "cd してから実行しても、--base を渡しても止める" 2 "$R" "cd $R && gh pr create --base develop --title x"
check "gh pr create 以外は止めない" 0 "$R" "gh pr view 1"
check "コミットのメッセージに書いただけでは止めない" 0 "$R" 'git commit -m "gh pr create の手順を直す"'

R=$(new_repo feature)
configure "$R"
commit "$R" feature/a/src/main/F.kt "change"
check "feature/*/src/main/ の変更でも止める" 2 "$R" "gh pr create --fill"

R=$(new_repo test-only)
configure "$R"
commit "$R" feature/a/src/test/FTest.kt "test"
commit "$R" docs/x.md "doc"
check "対象外の変更だけなら止めない" 0 "$R" "gh pr create --fill"

R=$(new_repo scenario)
configure "$R"
commit "$R" app/src/main/A.kt "change"
commit "$R" .maestro/smoke/s.yaml "e2e"
check "シナリオを変えていれば止めない" 0 "$R" "gh pr create --fill"

R=$(new_repo skip)
configure "$R"
commit "$R" app/src/main/A.kt "$(printf 'change\n\nE2E-Skip: 既存の s で確かめている')"
check "E2E-Skip のトレーラがあれば止めない" 0 "$R" "gh pr create --fill"

R=$(new_repo skip-empty)
configure "$R"
commit "$R" app/src/main/A.kt "$(printf 'change\n\nE2E-Skip: ')"
check "E2E-Skip の理由が空なら止める" 2 "$R" "gh pr create --fill"

R=$(new_repo help)
configure "$R"
commit "$R" app/src/main/A.kt "change"
check "--help は止めない" 0 "$R" "gh pr create --help"

R=$(new_repo deleted)
configure "$R"
commit "$R" app/src/main/A.kt "change"
git -C "$R" rm -q .maestro/smoke/s.yaml && git -C "$R" commit -qm "rm scenario"
check "シナリオを消しただけなら止める" 2 "$R" "gh pr create --fill"

R=$(new_repo cd-target)
configure "$R"
commit "$R" app/src/main/A.kt "change"
OTHER=$(new_repo cd-other)
check "cd で対象のリポジトリに移ってから作るなら、そのリポジトリで止める" 2 "$OTHER" "cd $R && gh pr create --fill"
check "cd で設定の無いリポジトリに移ってから作るなら止めない" 0 "$R" "cd '$OTHER' && gh pr create --fill"
check "存在しないディレクトリに cd するなら止めない" 0 "$R" "cd $WORK/no-such-dir && gh pr create --fill"

R=$(new_repo repo-flag)
configure "$R"
commit "$R" app/src/main/A.kt "change"
git -C "$R" remote set-url origin git@github.com:owner/app.git
check "--repo が origin と同じなら止める" 2 "$R" "gh pr create --repo owner/app --fill"
check "-R が origin と同じなら止める（URL の形でも）" 2 "$R" "gh pr create -R https://github.com/owner/app --fill"
check "-R が .git 付きの URL でも origin と同じなら止める" 2 "$R" "gh pr create -R https://github.com/owner/app.git --fill"
check "--repo が別のリポジトリなら止めない" 0 "$R" "gh pr create --repo someone/other --fill"

R=$(new_repo head-flag)
configure "$R"
commit "$R" app/src/main/A.kt "change"
git -C "$R" switch -q develop
check "--head のブランチの差分で止める" 2 "$R" "gh pr create --head work --fill"
check "--head owner:branch の形でも止める" 2 "$R" "gh pr create -H owner:work --fill"
check "--head が無いブランチなら止めない" 0 "$R" "gh pr create --head no-such-branch --fill"
check "--head が無ければ HEAD（develop）の差分なので止めない" 0 "$R" "gh pr create --fill"

R=$(new_repo no-base)
configure "$R"
commit "$R" app/src/main/A.kt "change"
check "比べる相手が無ければ止めない" 0 "$R" "gh pr create --base no-such-branch"

echo
echo "$pass passed, $fail failed"
[ "$fail" = 0 ]
