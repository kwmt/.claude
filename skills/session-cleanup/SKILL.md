---
name: session-cleanup
description: 作業が終わった Claude Code（desktop の Code タブ）のセッションをアーカイブし、それに紐づく git worktree（.claude/worktrees/*）とマージ済みブランチを整理する。未コミット・未 push のものは残し、一覧を見せて承認を取ってから消す。「アーカイブして」「セッションをアーカイブして」「worktree 整理して」「worktree 消して」「後片付けして」「終わったセッションを片付けて」「セッション整理」「/session-cleanup」と言われたときに使う。リポジトリを問わず使える。
---

# セッションと worktree の後片付け

終わったセッションをアーカイブし、残った worktree とブランチを片付ける。**消す前に必ず一覧を見せて承認を取る。** 「一覧だけ」「ドライラン」と言われたら手順 3 で止める。

## 守ること

- 未コミット（untracked を含む）・未 push のコミットがある worktree は消さない。PR がオープンのものも消さない。
- `git worktree remove --force`、`git clean`、`git reset --hard` は使わない。`git stash` は他セッションと共有なので触らない。
- `git branch -D` は、手順 4 の「ブランチ削除」の確認を通ったブランチにだけ、ユーザーの承認を取ってから使う。
- 状態が `working` / `needs_input` / `unread`（未読の結果がある）のセッションはアーカイブ候補にしない。ピン留め・`group` に入っているものは候補に入れてよいが、表で目立たせる。
- このセッション自身（`get_session "self"` の cwd）と、このセッションを起動した親セッションは対象外。
- `.claude/worktrees/` の外の worktree（手で作った `LIPS-Android-review` など）とメインのチェックアウトは、既定では触らない。表には「対象外」として出す。
- 承認は項目ごと。「全部消して」と言われても、表に出した DELETE 候補だけが対象。

## 手順

### 1. 状態を集める（読み取りのみ）

対象リポジトリは、引数で指定があればそれ、無ければ現在の作業ディレクトリのリポジトリ（worktree ならそのメインのリポジトリ）。

1. `ToolSearch` で `select:mcp__ccd_session_mgmt__list_sessions,mcp__ccd_session_mgmt__archive_session,mcp__ccd_session_mgmt__get_session` を読み込む。
2. `list_sessions`（`limit: 100`）でセッションを取る。`cwd` が対象リポジトリの配下のものだけ残す。`get_session "self"` で自分の ID と親（`parentSessionId`）を確かめて除く。
3. worktree の状態をスクリプトで取る。gh と `git fetch` はサンドボックス内で落ちるので、**最初から `dangerouslyDisableSandbox: true` で実行する**（読み取りと fetch だけなので安全）。
   ```bash
   bash ~/.claude/skills/session-cleanup/scripts/worktree-status.sh <リポジトリのパス>
   ```
   TSV の列: `verdict path branch dirty unpushed pr pr_state in_base note`。verdict の意味はスクリプト冒頭のコメントを参照（DELETE_OK / KEEP / PRUNABLE / MAIN / EXTERNAL）。

### 2. セッションと worktree を突き合わせる

セッションの `cwd` と worktree の `path` で結びつける（**ブランチ名では結ばない**。セッションの `branch` と worktree で今チェックアウトしているブランチは食い違うことがある）。

最終的な分類:

| 分類 | 条件 | やること |
|---|---|---|
| **アーカイブ（worktree ごと）** | worktree が DELETE_OK、かつ紐づくセッションの state が `idle` | `archive_session` のあと、残った worktree を `git worktree remove`、ブランチを削除 |
| **アーカイブ（worktree なし）** | セッションの cwd に worktree が無い/対象外で、`prState` が MERGED/CLOSED、state が `idle` | `archive_session` |
| **worktree だけ削除** | DELETE_OK で、紐づくセッションが無い（アーカイブ済み・別アプリ製） | `git worktree remove <path>` のあと、ブランチを削除 |
| **prune** | PRUNABLE | `git worktree prune` |
| **残す** | KEEP、または state が working / needs_input / unread、または自分・親セッション、または上のどれにも当たらないもの（worktree が無く PR もマージ・クローズされていないセッションなど） | 何もしない。理由を表に書く。worktree の無い調査だけのセッションは、会話の内容次第で片付けてよいので「コミットなし」と添えてユーザーに判断を委ねる |
| **対象外** | MAIN / EXTERNAL | 何もしない |

注意:
- DELETE_OK で PR が無く `in_base=yes` のもの（コミットを1つも積んでいない worktree）は、調査だけのセッションなど「成果がブランチに無い」ものが多い。消してよいかは会話の内容次第なので、表で「コミットなし」と明記してユーザーに判断を委ねる。
- KEEP でも `note` が「未コミットあり」だけで PR が MERGED のものは、マージ後にビルド生成物などが残っただけのことがある。中身を `git -C <path> status --short` で見せ、消すかどうかはユーザーに任せる（消すならユーザー自身がコミットか破棄をしてから。こちらで破棄はしない）。

### 3. 一覧を見せて承認を取る

次の形の表を出す。消す候補には番号を振る。

```
## 消してよい候補
| # | セッション | worktree | ブランチ | PR | やること |
| 1 | [タイトル](#local_xxx) | fix-github-action-812706 | claude/fix-github-action-812706 | #7329 MERGED | アーカイブ（worktree も削除） |
| 2 | （セッションなし） | agent-afb0642e... | refactor/auth-token-repository | #7237 MERGED | worktree 削除 + ブランチ削除 |

## 残すもの
| セッション / worktree | 理由 |
| catjack | 未 push 3 件・PR #7091 オープン |

## 対象外
メインのチェックアウト、LIPS-Android-review（.claude/worktrees の外）など
```

セッションは `[タイトル](#local_<id>)` でリンクする。最後に「どれを片付けますか（番号 / 全部 / やめる）」と聞いて **ターンを終える**。ドライランならここで終わり。

### 4. 承認されたものだけ実行する

承認された番号ごとに、実行直前にもう一度その worktree の状態を確かめる（`git -C <path> status --porcelain` が空、未 push 0）。変わっていたら飛ばして報告する。このとき、**その worktree のブランチ名を控えておく**（アーカイブすると worktree が detached HEAD になり、あとからブランチ名が読めなくなる）。

- **アーカイブ**: `archive_session`（`reason` に「PR #7329 merged」など）。アプリが確認カードを出すことがある。working / ピン留め / 画面に開いているセッションはアプリに断られるので、その旨を報告して次へ。
  - auto モードでは、アプリのフックが入力に `session` を足すため、1 回目が「hook changed this call's input」で断られることがある。断りの文に出ている入力（`session` を含む）のまま、もう一度呼ぶ。
  - **アーカイブしても worktree は消えないことがある**（アプリが detached HEAD にして残す）。アーカイブ後に `git worktree list` で確かめ、残っていれば `git -C <path> status --porcelain` が空なのを確かめてから、下の「worktree 削除」と「ブランチ削除」を行う。控えたブランチ名を使う。
- **worktree 削除**: `.git/worktrees` はサンドボックスで読み取り専用なので `dangerouslyDisableSandbox: true` で実行する。
  ```bash
  git -C <メインのリポジトリ> worktree remove <path>
  ```
  `--force` は付けない。失敗したら（未追跡ファイルがある等）消さずに報告する。
- **ブランチ削除**: worktree を消したあと、そのブランチがどの worktree にもチェックアウトされていなければ `git -C <メインのリポジトリ> branch -d <branch>`。
  - `-d` はよく「not fully merged」で断られる。squash マージで元のコミットがベースに無いときや、コミットの無いブランチがメインのチェックアウトの HEAD より新しいときに起きる。断られても `-D` にすぐ切り替えない。
  - 断られたブランチは、中身が GitHub に残っているかを確かめる。どちらかを満たせば「消しても失われない」とする:
    - リモートに無いコミットが無い: `git -C <メインのリポジトリ> log --oneline <branch> --not --remotes` が空
    - 先端がマージ済み PR の head と同じ（マージ後にリモートのブランチが消えた場合）: `git rev-parse <branch>` と `gh pr view <番号> --json headRefOid,state` の `headRefOid` が一致し、`state` が MERGED
  - 満たしたブランチを一覧にして「`git branch -D` で消してよいか」を聞き、承認されたら `git -C <メインのリポジトリ> branch -D <branch...>` で消す（sandbox の外で実行）。満たさないブランチは消さずに報告する。
- **prune**: `git -C <メインのリポジトリ> worktree prune`（ディレクトリが無いものの管理情報だけを消す）。

### 5. 結果を報告する

やったこと（アーカイブしたセッション、消した worktree・ブランチ）、断られた・飛ばしたものとその理由、残したものの件数を短くまとめる。アーカイブはアプリの Archived 一覧から戻せること、消した worktree のブランチは（消していなければ）残っていることも添える。`-D` で消したブランチは、中身が GitHub（リモートのブランチか PR）に残っていることを添える。
