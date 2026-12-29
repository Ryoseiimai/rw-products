#!/bin/zsh
# gen_status.py を実行し、変更があれば commit して push する。
# push は次の2種類で失敗することがあるため、指数バックオフで数回リトライする。
# 1. GitHub側の一時的なサーバーエラー（例: fatal error in commit_refs_rules）
# 2. リモートが先に進んでいて fast-forward できない（非同期実行が重なった時。
#    「cannot lock ref ... but expected ...」で拒否される）
# 2回目以降の試行では、origin/main を取り直してから作り直す（reset --hard）ことで、
# 古い base の上の commit を push しようとして毎回拒否される事故を避ける。
set -u
cd "$(dirname "$0")/.." || exit 1

max_attempts="${PUSH_STATUS_MAX_ATTEMPTS:-4}"
wait_seconds="${PUSH_STATUS_WAIT_SECONDS:-15}"
attempt=1
while [ "$attempt" -le "$max_attempts" ]; do
  if [ "$attempt" -gt 1 ]; then
    git fetch -q origin main || true
    git reset -q --hard origin/main || true
  fi

  python3 gen_status.py
  git add data/status.json

  if git diff --cached --quiet; then
    exit 0
  fi

  git commit -m "status update" -q

  if git push -q origin main; then
    exit 0
  fi

  echo "push failed (attempt ${attempt}/${max_attempts}), retrying in ${wait_seconds}s" >&2
  sleep "$wait_seconds"
  wait_seconds=$((wait_seconds * 2))
  attempt=$((attempt + 1))
done

echo "push failed after ${max_attempts} attempts" >&2
exit 1
