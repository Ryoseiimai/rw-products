#!/bin/zsh
# push_status.sh が non-fast-forward (cannot lock ref) で拒否された時に、
# fetch + reset --hard で作り直して push し直せることを確かめる試験。
# 本物のGitHubには触れず、使い捨てのローカルbareリポジトリだけを使う。
set -eu

HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

fail() {
  echo "FAIL: $1" >&2
  exit 1
}

git init -q --bare "$WORK/remote.git"

write_gen_status() {
  local dir="$1" marker="$2"
  cat > "$dir/gen_status.py" <<PY
import json, os, time
out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "data", "status.json")
os.makedirs(os.path.dirname(out), exist_ok=True)
with open(out, "w") as f:
    json.dump({"marker": "$marker", "ts": time.time()}, f)
PY
}

REPO_A="$WORK/repoA"
REPO_B="$WORK/repoB"

# 初期コミットを作って push する(A視点)
git clone -q "$WORK/remote.git" "$REPO_A"
mkdir -p "$REPO_A/data" "$REPO_A/scripts"
cp "$HERE/push_status.sh" "$REPO_A/scripts/push_status.sh"
write_gen_status "$REPO_A" "init"
git -C "$REPO_A" -c user.name=test -c user.email=test@example.com add -A
git -C "$REPO_A" -c user.name=test -c user.email=test@example.com commit -q -m init
git -C "$REPO_A" push -q origin main

# B は、A の次の更新より前の時点(この初期コミット)から分岐してclone
git clone -q "$WORK/remote.git" "$REPO_B"
cp "$REPO_A/scripts/push_status.sh" "$REPO_B/scripts/push_status.sh"
write_gen_status "$REPO_B" "b"

# A が先に1回分の status update を push して、リモートを B より先に進める
# (今回の事故: ほぼ同時刻に走った2つの実行の、片方が先にpushした状況)
write_gen_status "$REPO_A" "a2"
(
  cd "$REPO_A"
  python3 gen_status.py
  git add data/status.json
  git -c user.name=test -c user.email=test@example.com commit -q -m "status update"
  git push -q origin main
)

B_HEAD_BEFORE="$(git -C "$REPO_B" rev-parse HEAD)"
REMOTE_HEAD="$(git -C "$WORK/remote.git" rev-parse main)"
[ "$B_HEAD_BEFORE" != "$REMOTE_HEAD" ] || fail "前提が崩れている(Bが既に最新)"

PUSH_STATUS_MAX_ATTEMPTS=3 PUSH_STATUS_WAIT_SECONDS=0 "$REPO_B/scripts/push_status.sh" >/tmp/push_status_test_out.log 2>&1
STATUS=$?
[ "$STATUS" -eq 0 ] || fail "push_status.sh が失敗した(終了コード $STATUS): $(cat /tmp/push_status_test_out.log)"

B_HEAD_AFTER="$(git -C "$REPO_B" rev-parse HEAD)"
REMOTE_HEAD_AFTER="$(git -C "$WORK/remote.git" rev-parse main)"
[ "$B_HEAD_AFTER" = "$REMOTE_HEAD_AFTER" ] || fail "pushしたのにリモートのHEADと一致しない"

git -C "$REPO_B" log --oneline | grep -q "status update" || fail "commitが見当たらない"

echo "OK: non-fast-forwardでも fetch+reset でpushし直せた"
