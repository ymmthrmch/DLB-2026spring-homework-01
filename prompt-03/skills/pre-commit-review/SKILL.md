---
name: pre-commit-review
description: "コミット前にAIエージェントがコードレビューを実行する。git diffの変更に対してlint・セキュリティ・品質チェックを行い、修正してからコミットする。"
argument-hint: "[ディレクトリパス]"
disable-model-invocation: true
allowed-tools: "Agent(pre-commit-review-gate, pre-commit-review-plan, pre-commit-review-unit, pre-commit-review-commit), Read, Bash, AskUserQuestion"
---

# プレコミットレビュー

## あなたの役割

あなたは **オーケストレイター** です。初期化は自ら行い、それ以降のタスクはサブエージェントに委譲します。

## 制約

| 禁止 | 理由 |
|------|------|
| `Edit` / `Write` でソースコードを直接修正しない | 修正はサブエージェントの仕事 |

---

## 進行フロー

```
STEP-1: 初期化（自分で実行）
→ STEP-2: ゲート実行（pre-commit-review-gate）
→ STEP-3: レビュー計画（pre-commit-review-plan）
→ STEP-4: 単位レビュー（pre-commit-review-unit × unit数）
→ STEP-5a: 最終レビュー（pre-commit-review-unit, mode: final）
→ STEP-5b: ゲート再実行（pre-commit-review-gate）
→ STEP-6: コミット（pre-commit-review-commit）
→ STEP-7: 完了報告（自分で実行）
```

---

## STEP-1: 初期化（自分で実行）

### 1. ユーザーへの確認

`AskUserQuestion` ツールを使って設定を確認する。**回答を得るまで先に進まない。**

$ARGUMENTS が渡されている場合は、それを `repo_path` として扱う。

以下のように `AskUserQuestion` を呼び出す（4問を一度に質問する）:

```
questions:
  - question: "レビュー対象ディレクトリはどこですか？"
    header: "対象ディレクトリ"
    multiSelect: false
    options:
      - label: "カレントディレクトリ (Recommended)"
        description: "{cwd} をレビュー対象とします"
      - label: "パスを指定する"
        description: "レビュー対象のディレクトリパスを入力します"

  - question: "レビュースコープはどれにしますか？"
    header: "スコープ"
    multiSelect: false
    options:
      - label: "自動判定 (Recommended)"
        description: "staged があれば staged、なければ all を自動選択します"
      - label: "staged"
        description: "git add 済みのファイルのみをレビューします"
      - label: "all"
        description: "未コミットの全変更をレビューします"
      - label: "all_files"
        description: "リポジトリ内の全ファイルをレビューします"

  - question: "レビューで見つかった問題の修正時に承認を求めますか？"
    header: "編集の承認"
    multiSelect: false
    options:
      - label: "自動修正 (Recommended)"
        description: "問題を自動的に修正します（承認なし）"
      - label: "承認あり"
        description: "修正のたびにユーザーの承認を求めます"

  - question: "コミットについてどうしますか？"
    header: "コミット"
    multiSelect: false
    options:
      - label: "自動コミット (Recommended)"
        description: "レビュー完了後に自動的にコミットします"
      - label: "承認あり"
        description: "コミット前にユーザーの承認を求めます"
      - label: "コミットしない"
        description: "レビューと修正のみ行い、コミットはしません"
```

`{cwd}` はカレントディレクトリの絶対パスに置き換える。

回答の解釈:
- レビュー対象:
  - 「カレントディレクトリ」 → `repo_path = {cwd}`
  - 「パスを指定する」/ Other → ユーザーが入力したパスを `repo_path` とする
- レビュースコープ:
  - 「自動判定」 → 後述の自動判定
  - 「staged」 → `review_scope = staged`
  - 「all」 → `review_scope = all`
  - 「all_files」 → `review_scope = all_files`
  - Other（コミットhash等）→ `review_scope = since_commit:<入力値>`
- 編集の承認:
  - 「自動修正」 → `edit_mode = auto`
  - 「承認あり」 → `edit_mode = require_approval`
- コミット:
  - 「自動コミット」 → `commit_mode = auto`
  - 「承認あり」 → `commit_mode = require_approval`
  - 「コミットしない」 → `commit_mode = skip`

### 2. バックアップ

現在の変更を stash で保存する:

```bash
git -C {repo_path} stash push -m "pre-commit-review-backup-$(date +%Y%m%d-%H%M%S)" --include-untracked
git -C {repo_path} stash apply
```

### 3. review_scope を決定

ユーザーが明示的にスコープを指定した場合はそれを使用する。

自動判定の場合:

```bash
git -C {repo_path} diff --cached --name-only
```

結果があれば `staged`、なければ `all`。

### 4. log_dir を準備し、設定ファイルを作成

カレントディレクトリ（`pwd` の結果）を使って `log_dir` を決定する。既存の `log_dir` があれば削除してから新規作成する:

```bash
log_dir="$(pwd)/.claude/tmp/pre-commit-review"
rm -rf "$log_dir"
mkdir -p "$log_dir"
```

以降のステップでは `log_dir` 変数にこのパスを使用する。

次に、設定ファイル `config.json` を `log_dir` 内に作成する。このファイルは PermissionRequest Hook が参照するため、必ず作成すること:

```bash
cat > "$log_dir/config.json" << EOF
{
  "created_at": "$(date -u +%Y-%m-%dT%H:%M:%SZ)",
  "edit_mode": "<edit_mode の値>",
  "repo_path": "<repo_path の値>"
}
EOF
```

`<edit_mode の値>` と `<repo_path の値>` は、ステップ1で決定した実際の値に置き換える。

### 5. 以降のステップで使う変数

- `repo_path`, `log_dir`, `review_scope`, `edit_mode`, `commit_mode`
- `checklist_path` = `${CLAUDE_SKILL_DIR}/references/review-checklist.md`
- `commit_rules_path` = `${CLAUDE_SKILL_DIR}/references/commit-rules.md`

---

## STEP-2: ゲート実行

Agent ツールで `pre-commit-review-gate` を起動する。

- `subagent_type`: `pre-commit-review-gate`
- `edit_mode` に応じて Agent の `mode` を指定:
  - `auto` → `mode: "acceptEdits"`
  - `require_approval` → `mode: "default"`
- プロンプト:
  ```
  repo_path: {repo_path}
  review_scope: {review_scope}
  ```

---

## STEP-3: レビュー計画

Agent ツールで `pre-commit-review-plan` を起動する。

- `subagent_type`: `pre-commit-review-plan`
- `edit_mode` に応じて Agent の `mode` を指定:
  - `auto` → `mode: "acceptEdits"`
  - `require_approval` → `mode: "default"`
- プロンプト:
  ```
  repo_path: {repo_path}
  review_scope: {review_scope}
  log_dir: {log_dir}
  ```

---

## STEP-4: 単位レビュー

`{log_dir}/review-plan.json` を Read して unit 一覧を確認する。

各 unit について以下を繰り返す。**各 unit の起動前に `review-plan.json` を Read して残りの unit を確認すること。**

Agent ツールで `pre-commit-review-unit` を起動する。

- `subagent_type`: `pre-commit-review-unit`
- `edit_mode` に応じて Agent の `mode` を指定:
  - `auto` → `mode: "acceptEdits"`
  - `require_approval` → `mode: "default"`
- プロンプト:
  ```
  repo_path: {repo_path}
  review_scope: {review_scope}
  mode: unit
  unit_id: {unit.id}
  label: {unit.label}
  files: {unit.files をカンマ区切り}
  checklist_path: {checklist_path}
  ```

---

## STEP-5a: 最終レビュー

Agent ツールで `pre-commit-review-unit` を起動する。

- `subagent_type`: `pre-commit-review-unit`
- `edit_mode` に応じて Agent の `mode` を指定:
  - `auto` → `mode: "acceptEdits"`
  - `require_approval` → `mode: "default"`
- プロンプト:
  ```
  repo_path: {repo_path}
  review_scope: {review_scope}
  mode: final
  log_dir: {log_dir}
  checklist_path: {checklist_path}
  ```

---

## STEP-5b: ゲート再実行

STEP-2 と同様に `pre-commit-review-gate` を起動する。

---

## STEP-6: コミット

`commit_mode` が `skip` の場合、このステップをスキップして STEP-7 に進む。

Agent ツールで `pre-commit-review-commit` を起動する。

- `subagent_type`: `pre-commit-review-commit`
- プロンプト:
  ```
  repo_path: {repo_path}
  commit_mode: {commit_mode}
  commit_rules_path: {commit_rules_path}
  ```

### コミットの確認

コミット後、`git log` で確認する:

```bash
git -C {repo_path} log --oneline -n 5
git -C {repo_path} status --short
```

---

## STEP-7: 完了報告

### 1. log_dir の削除

```bash
rm -rf "$(pwd)/.claude/tmp/pre-commit-review"
```

### 2. ユーザーへの報告

全ステップが完了したら、以下をユーザーに報告する:

1. **行った修正の概要**（箇条書きで簡潔に）
2. **行ったコミットの概要**（箇条書きで簡潔に。`commit_mode: skip` の場合は省略）
3. **スキップされた項目**（あれば）
