# Create Branch and Pull Request

ブランチ作成からPR作成までを一括で行うコマンド

## 実行手順

1. **変更の確認**
   - `git status` で未コミットの変更を確認
   - 変更がある場合はコミットする

2. **ブランチ作成**
   - 現在のブランチがmain/stagingの場合、新しいブランチを作成
   - ブランチ名は変更内容に基づいて自動生成（例: `feat/add-login-feature`）
   - ブランチ名の形式: `{type}/{description}`
     - type: feat, fix, refactor, docs, chore, test など

3. **リモートへプッシュ**
   - `git push -u origin {branch-name}` でリモートにプッシュ

4. **PR作成**
   - プロジェクトの `.claude/commands/pr.md` が存在する場合は、その手順に従う
   - 存在しない場合は、`~/.claude/commands/create-pr.md` の「PR の書き方」と「VRT の画像と E2E の録画を PR に貼る」に従って PR を作る（テンプレート・タイトル・ベースブランチ・draft・画像と録画）

## PRタイトル形式

絵文字 + スコープ + 説明の形式を使用:
- `✨(feature): 新機能の説明`
- `🐛(fix): バグ修正の説明`
- `♻️(refactor): リファクタリングの説明`
- `📝(docs): ドキュメント更新`
- `🔧(config): 設定変更`
- `✅(test): テスト追加・修正`

## 使用例

```bash
# 基本的な使い方
/create-branch-pr

# 実行されるコマンドの流れ
git checkout -b feat/new-feature
git push -u origin feat/new-feature

# プロジェクトに .claude/commands/pr.md がある場合はその手順で、
# ない場合は create-pr の「PR の書き方」に従って作る
gh pr create --draft --title "✨(scope): タイトル" --body-file - --base main
```
