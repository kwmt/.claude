# Create Pull Request Command

Create a new branch, commit changes, and submit a pull request.

## Behavior
- Creates a new branch based on current changes
- Formats modified files using Biome
- Analyzes changes and automatically splits into logical commits when appropriate
- Each commit focuses on a single logical change or feature
- Creates descriptive commit messages for each logical unit
- Pushes branch to remote
- Creates pull request with proper summary and test plan

## Guidelines for Automatic Commit Splitting
- Split commits by feature, component, or concern
- Keep related file changes together in the same commit
- Separate refactoring from feature additions
- Ensure each commit can be understood independently
- Multiple unrelated changes should be split into separate commits
- commitメッセージ、PRタイトルとdescriptionは日本語で書いて。

## VRT の画像と E2E の録画を PR に貼る

この変更で VRT の画像や E2E の録画ができていれば、PR 本文に貼る。

### 探すもの
- VRT の画像（基準画像・実際の画像・差分画像）と、E2E テストの録画（動画・スクリーンショット）。
  - 出力先の例: Playwright の `test-results/`（`.png` / `.webm`）、Roborazzi の `build/outputs/roborazzi/`、reg-suit の `.reg/`、swift-snapshot-testing の `__Snapshots__/`、Paparazzi の `src/test/snapshots/`、Maestro の録画（`.mp4`）。
  - ここに無いツールでも、テストの設定（`playwright.config.*` の `outputDir` など）と `.gitignore` から出力先を探す。
- 今回の変更のものだけを貼る。
  - コミットされるスナップショットは、`git diff --name-only origin/<base>...HEAD` に出た画像。
  - 出力フォルダの画像・動画は、このブランチで実行したテストのもの（ブランチの最初のコミットより後に更新されたもの）。前の実行の残りは貼らない。
- 見つからなければ何もしない。貼るためにテストを実行しに行かず、本文にも「無し」と書かない。

### 貼る前に確かめる
- 画像は Read で開いて中身を見る。秘匿値・実在の個人情報・社外に出せない画面が写っていたら貼らずに、どのファイルかをユーザーに伝える。
- 動画は中身を見られないので、どのテストの録画か・ファイル名・サイズを示して、貼ってよいかユーザーに確かめる。
- VRT の画像が多いときは、差分が出たもの（差分画像と実際の画像）に絞る。1 回のコマンドで付けられるのは 50 件まで。
- 大きすぎる動画は GitHub への添付が失敗する。`ffmpeg` で縮めるか、貼らずにパスをユーザーに伝える。

### 貼り方
`gh pr create` の `--attach` で付ける（`gh pr create --help` に `--attach` が無い古い gh なら、ファイルのパスを並べてユーザーにブラウザで貼ってもらう）。

- 本文に「## スクリーンショット・録画」の節を作り、`![説明](<パス>)` で参照する。参照した箇所はアップロード先の URL に書き換わる。参照しなかったファイルは本文の末尾に足されるので、置きたい場所で必ず参照する。
- VRT は、変更前・変更後（・差分）を表で並べる。
- 動画は `--attach` すると再生プレーヤーになる。代替テキストは付けられないので、直前の行にどのテストの録画かを書く。
- `--body-file -`（標準入力）で本文を渡すときは、本文のパスをリポジトリのルートからの相対パスで書き、ルートで実行する（パスは本文のファイルのフォルダ、無ければ作業ディレクトリから探される）。
- 例:
  ```
  gh pr create --title "..." --body-file - \
    --attach 'app/build/outputs/roborazzi/Login_compare.png#ログイン画面の差分' \
    --attach 'test-results/login/video.webm'
  ```
- 一部のアップロードに失敗しても PR は作られ、終了コードは 0 以外になる。そのときは `gh pr view <PR> --json body` で本文を見て、書き換わらずに残った参照（ローカルのパス）を直すか、`gh pr edit <PR> --attach <file>` で付け直す。
- PR を作ったあとで足すときは `gh pr edit <PR> --attach <file>`（本文はそのままで、末尾に足される）。
- 出力フォルダの画像・動画は、PR に貼るためにコミットしない。