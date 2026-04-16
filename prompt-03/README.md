# Claude Code 向け: pre-commit-review

Claude Code の **スキル＋サブエージェント方式** でプレコミットレビューを実行します。

`/pre-commit-review` コマンドを打つだけで、ゲートチェック → コードレビュー → コミットまでを自動で行います。

## 仕組み

```
/pre-commit-review を実行
       ↓
  SKILL.md（オーケストレイター）
       ↓ 順番に起動
  ┌────────────────────────┐
  │ pre-commit-review-gate   │  lint/typecheck/test/build を実行・修正
  │ pre-commit-review-plan   │  変更をレビュー単位に分割
  │ pre-commit-review-unit   │  A〜P 16項目をチェック・修正（単位ごと＋最終）
  │ pre-commit-review-commit │  責務ごとに分割してコミット
  └────────────────────────┘
```

## 前提

- [Claude Code](https://claude.ai/code) がインストールされていること

```bash
npm install -g @anthropic-ai/claude-code
```

## インストール

ユーザーレベル（`~/.claude/`、全プロジェクト共通）またはプロジェクトレベル（`<project>/.claude/`、特定プロジェクトのみ）を選択してください。以下、インストール先を `$TARGET` と表記します。

| レベル | `$TARGET` | 特徴 |
|--------|-----------|------|
| ユーザー | `~/.claude` | どのプロジェクトからでも使える |
| プロジェクト | `<project>/.claude` | そのプロジェクト専用。git にコミットしてチーム共有可能 |

### 1. ファイルのコピー

```bash
# このリポジトリの claude-code/ ディレクトリで実行
cd /path/to/this-repo/claude-code

# スキル
mkdir -p $TARGET/skills
cp -r skills/pre-commit-review $TARGET/skills/

# サブエージェント
mkdir -p $TARGET/agents
cp agents/*.md $TARGET/agents/

# Hook
mkdir -p $TARGET/hooks
cp hooks/pre-commit-review-permission.sh $TARGET/hooks/
chmod +x $TARGET/hooks/pre-commit-review-permission.sh
```

### 2. settings.json の設定

`$TARGET/settings.json` に以下を追加してください（既存の設定にマージする形で）:

```json
{
  "hooks": {
    "PermissionRequest": [
      {
        "matcher": "Edit|Write",
        "hooks": [
          {
            "type": "command",
            "command": "$TARGET/hooks/pre-commit-review-permission.sh"
          }
        ]
      }
    ]
  },
  "permissions": {
    "allow": [
      "Bash(git:*)",
      "Bash(npm:*)",
      "Bash(npx:*)",
      "Bash(pnpm:*)",
      "Bash(yarn:*)",
      "Bash(bun:*)",
      "Bash(ruff:*)",
      "Bash(mypy:*)",
      "Bash(pytest:*)",
      "Bash(python:*)",
      "Bash(uv:*)",
      "Bash(poetry:*)"
    ]
  }
}
```

`$TARGET` の部分は実際のパスに置き換えてください:
- ユーザーレベル: `~/.claude/hooks/pre-commit-review-permission.sh`
- プロジェクトレベル: `.claude/hooks/pre-commit-review-permission.sh`

> プロジェクトレベルの場合、`.claude/settings.json` は git にコミットしてチームで共有できます。個人用の上書きは `.claude/settings.local.json`（gitignore 推奨）を使ってください。

### 設定の説明

| 設定 | 役割 |
|------|------|
| **Hook** (`PermissionRequest`) | 「編集の承認 → 自動修正」選択時に、サブエージェントの Edit/Write を自動許可する。pre-commit-review が起動していないときは通常通り許可ダイアログが表示される。 |
| **permissions.allow** | サブエージェントが実行する Bash コマンド（git, npm, npx 等）を許可する。 |

### インストール後のファイル配置

```
$TARGET/
├── settings.json          ← hooks と permissions を追加
├── hooks/
│   └── pre-commit-review-permission.sh
├── skills/
│   └── pre-commit-review/
│       ├── SKILL.md
│       └── references/
│           ├── review-checklist.md
│           └── commit-rules.md
└── agents/
    ├── pre-commit-review-gate.md
    ├── pre-commit-review-plan.md
    ├── pre-commit-review-unit.md
    └── pre-commit-review-commit.md
```

## 使い方

### 1. レビューしたいリポジトリで Claude Code を起動

```bash
cd /path/to/your-repo
claude
```

### 2. `/pre-commit-review` を実行

Claude Code のチャットで以下を入力:

```
/pre-commit-review
```

### 3. 設定に回答

起動時に選択式の質問が表示されます:

| 設定 | 選択肢 | デフォルト |
|------|--------|--------|
| レビュー対象 | カレントディレクトリ / パスを指定 | カレントディレクトリ |
| レビュースコープ | 自動判定 / staged / all / all_files | 自動判定 |
| 編集の承認 | 自動修正 / 承認あり | 自動修正 |
| コミット | 自動コミット / 承認あり / コミットしない | 自動コミット |

### レビュースコープについて

| スコープ | 対象 | 向いている場面 |
|----------|------|--------------|
| `staged` | `git add` 済みのファイルのみ | 特定の変更だけコミットしたいとき |
| `all` | 未コミットの全変更＋未追跡ファイル | まとめてレビュー・コミットしたいとき |
| `all_files` | リポジトリ内の全ファイル | 全体を見直したいとき |
| 自動判定 | staged ファイルがあれば staged、なければ all | どちらでもいいとき |

`staged` モードを使う場合は、実行前に `git add` で対象ファイルをステージしてください。

## 実行の流れ

```
1. バックアップ
   → 現在の変更を git stash で保存（ロールバック可能に）

2. ゲートチェック（lint/typecheck/test/build）
   → 問題を自動修正

3. レビュー計画
   → 変更ファイルを 15ファイル・400行 以内の単位に分割

4. 単位レビュー（各単位ごと）
   → チェック項目 A〜P を全て確認
   → 問題を自動修正

5. 最終レビュー
   → 単位をまたぐ不整合を確認・修正

6. ゲート再チェック
   → 修正後もゲートが通ることを確認

7. コミット
   → 変更を責務ごとに分割して適切なメッセージでコミット
```

### ロールバック

レビューの修正で問題が発生した場合、バックアップから復元できます:

```bash
# バックアップ一覧を確認
git stash list

# 復元する（Nはバックアップの番号）
git checkout .
git stash apply stash@{N}
```

## アンインストール

```bash
rm -rf $TARGET/skills/pre-commit-review
rm $TARGET/agents/pre-commit-review-*.md
rm $TARGET/hooks/pre-commit-review-permission.sh
```

`$TARGET/settings.json` から、インストール時に追加した `hooks.PermissionRequest` と `permissions.allow` のエントリを手動で削除してください。
