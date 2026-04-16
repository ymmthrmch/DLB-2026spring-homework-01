#!/bin/bash
# pre-commit-review PermissionRequest Hook
#
# pre-commit-review がアクティブかつ edit_mode=auto のとき、
# Edit/Write ツールの権限リクエストを自動許可する。
#
# アクティブ判定:
#   {cwd}/.claude/tmp/pre-commit-review/config.json が存在し、
#   created_at が1時間以内であること。

INPUT=$(cat)
TOOL_NAME=$(echo "$INPUT" | jq -r '.tool_name // empty')

# Edit/Write 以外は関与しない（通常のダイアログを表示）
if [[ "$TOOL_NAME" != "Edit" && "$TOOL_NAME" != "Write" ]]; then
  exit 0
fi

# cwd を Hook 入力の JSON から取得
CWD=$(echo "$INPUT" | jq -r '.cwd // empty')
CONFIG_FILE="$CWD/.claude/tmp/pre-commit-review/config.json"

# config.json が存在しなければ関与しない
if [[ ! -f "$CONFIG_FILE" ]]; then
  exit 0
fi

# created_at を取得し、1時間以内かチェック
CREATED_AT=$(jq -r '.created_at // empty' "$CONFIG_FILE")
if [[ -z "$CREATED_AT" ]]; then
  exit 0
fi

# created_at を UNIX タイムスタンプに変換
CREATED_TS=$(date -j -u -f "%Y-%m-%dT%H:%M:%SZ" "$CREATED_AT" +%s 2>/dev/null)
if [[ -z "$CREATED_TS" ]]; then
  exit 0
fi

NOW_TS=$(date -u +%s)
DIFF=$(( NOW_TS - CREATED_TS ))

# 1時間（3600秒）を超えていたら関与しない
if [[ $DIFF -gt 3600 ]]; then
  exit 0
fi

# edit_mode を確認
EDIT_MODE=$(jq -r '.edit_mode // empty' "$CONFIG_FILE")
if [[ "$EDIT_MODE" != "auto" ]]; then
  exit 0
fi

# 条件を全て満たした: 自動許可
echo '{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}'
exit 0
