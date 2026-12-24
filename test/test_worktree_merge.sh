#!/usr/bin/env bash
# test_worktree_merge.sh - orch.sh's --isolate merge-back must COMMIT in
# $PROJECT, so a later dependent task's worktree (created from $PROJECT's
# CURRENT HEAD) actually contains an earlier task's merged work, instead of
# being silently reverted when the later task's own cp runs. This is exactly
# the pattern plan.sh's check_boundaries() permits between a declared
# dependency edge: two tasks sharing one file is not a conflict when one
# depends on the other.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
source "$HERE/harness.sh"
begin_suite "worktree isolation: merge-back preserves prior work"
fixture_registry 3 || exit 1
sandbox_on

PROJECT_DIR="$(mktemp -d)"
git -C "$PROJECT_DIR" init -q
git -C "$PROJECT_DIR" config user.email test@test.test
git -C "$PROJECT_DIR" config user.name test
git -C "$PROJECT_DIR" commit --allow-empty -q -m init

# Stub protocol (test/stubs/{opencode,kilo,hermes}): a prompt line
# FA_STUB_WRITE:<relpath>:<base64> writes that file verbatim under --dir;
# FA_STUB_APPEND:<relpath>:<base64> reads whatever is CURRENTLY there (empty
# if absent) and appends the decoded suffix. If task b's worktree does not
# contain task a's committed content, the append reads nothing and the final
# file is just the suffix - proving the earlier work was lost, not merged.
base_b64="$(printf '%s' 'A-BASE' | base64)"
suffix_b64="$(printf '%s' '-B-EXTRA' | base64)"

mkdir -p "${PROJECT_DIR}/.orch"
cat > "${PROJECT_DIR}/.orch/tasks.json" <<EOF
{"tasks":[
  {"id":"a","prompt":"write the base file\nFA_STUB_WRITE:shared.txt:${base_b64}",
   "deps":[],"files":["shared.txt"],"category":"coding"},
  {"id":"b","prompt":"extend the base file\nFA_STUB_APPEND:shared.txt:${suffix_b64}",
   "deps":["a"],"files":["shared.txt"],"category":"coding"}
]}
EOF

ORCH_PROJECT="$PROJECT_DIR" timeout 120 "$REPO/bin/orch.sh" \
  run "${PROJECT_DIR}/.orch/tasks.json" --isolate >"${PROJECT_DIR}/out.log" 2>&1
rc=$?

assert_eq "the dependency chain completes" "$rc" "0"

JOURNAL="${PROJECT_DIR}/.orch/journal.ndjson"
done_n="$(jq -r 'select(.event=="done")|.task' "$JOURNAL" 2>/dev/null | sort -u | wc -l)"
assert_eq "both tasks reach done" "$done_n" "2"

final="$(cat "${PROJECT_DIR}/shared.txt" 2>/dev/null || echo MISSING)"
assert_eq "b's worktree saw a's merged content - nothing was reverted" \
  "$final" "A-BASE-B-EXTRA"

commit_count="$(git -C "$PROJECT_DIR" log --oneline | wc -l)"
assert_true "both tasks produced a real commit (got ${commit_count}, want >=3: init+a+b)" \
  '[[ $commit_count -ge 3 ]]'
assert_contains "task a's commit is in the log" \
  "$(git -C "$PROJECT_DIR" log --format=%s)" "fa: a"
assert_contains "task b's commit is in the log" \
  "$(git -C "$PROJECT_DIR" log --format=%s)" "fa: b"
for t in a b; do
  want="$(jq -r --arg t "$t" 'select(.event=="done" and .task==$t) | "\(.agent):\(.model)"' "$JOURNAL" | tail -1)"
  got="$(git -C "$PROJECT_DIR" log --format='%s%x09%(trailers:key=Assisted-by,valueonly,separator=%x2C)' \
         | awk -F'\t' -v s="fa: $t" '$1==s{print $2}')"
  assert_true "task ${t}'s commit names the agent and model that ran it (want ${want}, got ${got})" \
    '[[ -n "$want" && "$want" != ":" && "$got" == "$want" ]]'
done
assert_not_contains "no Assisted-by trailer names a bucket or a credential" \
  "$(git -C "$PROJECT_DIR" log --format='%(trailers:key=Assisted-by,valueonly)')" "$(jq -r 'select(.event=="done") | .bucket' "$JOURNAL" | head -1)"
assert_eq "fa commits as the project's own identity, adding no contributor" \
  "$(git -C "$PROJECT_DIR" log --format='%an <%ae> %cn <%ce>' | sort -u)" \
  "test <test@test.test> test <test@test.test>"

# The worktree POOL persists by design (see wt_pool_get in orch.sh) - a
# sequentially-run dependency pair (b waits on a) only ever needs ONE lane,
# so exactly one pool slot should exist: main + pool-1, task b reusing what
# task a returned rather than a second slot being created for it.
# (Plus the run's own worktree, where the slots' work is merged: main + run.)
wt_count="$(git -C "$PROJECT_DIR" worktree list | wc -l)"
assert_eq "exactly one pool slot was created (main + run + pool-1), reused not duplicated" "$wt_count" "3"
assert_not_contains "throwaway per-task branches are gone (there never was one)" \
  "$(git -C "$PROJECT_DIR" branch)" "fa-task-"
assert_contains "the persistent pool branch exists" \
  "$(git -C "$PROJECT_DIR" branch)" "fa-pool-1"
assert_eq "only one pool slot was ever created across both tasks" \
  "$(grep -c 'created fresh' "${PROJECT_DIR}/out.log" 2>/dev/null || echo 0)" "1"
assert_contains "task b's log shows it reusing the pool slot, not creating one" \
  "$(cat "${PROJECT_DIR}/out.log")" "reused (reset to current HEAD)"

# --- 2. two INDEPENDENT isolated tasks (no deps, disjoint files) running
# concurrently must not lose either commit under the merge lock ------------
PROJECT2="$(mktemp -d)"
git -C "$PROJECT2" init -q
git -C "$PROJECT2" config user.email test@test.test
git -C "$PROJECT2" config user.name test
git -C "$PROJECT2" commit --allow-empty -q -m init

x_b64="$(printf '%s' 'X-CONTENT' | base64)"
y_b64="$(printf '%s' 'Y-CONTENT' | base64)"
mkdir -p "${PROJECT2}/.orch"
cat > "${PROJECT2}/.orch/tasks.json" <<EOF
{"tasks":[
  {"id":"x","prompt":"write x\nFA_STUB_WRITE:x.txt:${x_b64}",
   "deps":[],"files":["x.txt"],"category":"coding"},
  {"id":"y","prompt":"write y\nFA_STUB_WRITE:y.txt:${y_b64}",
   "deps":[],"files":["y.txt"],"category":"coding"}
]}
EOF

# STUB_CONC_DIR makes the stub agents genuinely hold their lane for
# STUB_HOLD seconds (see test_concurrency.sh) - without it these stubs
# return instantly, and x can finish and release its pool slot before y
# even starts trying to acquire one, making "two distinct slots" a race
# this test would only pass by luck rather than proving anything.
STUB_CONC="$(mktemp -d)"; export STUB_CONC_DIR="$STUB_CONC"
ORCH_PROJECT="$PROJECT2" timeout 120 "$REPO/bin/orch.sh" \
  run "${PROJECT2}/.orch/tasks.json" --isolate --max-parallel 2 \
  >"${PROJECT2}/out.log" 2>&1
rc2=$?
unset STUB_CONC_DIR; rm -rf "$STUB_CONC"
assert_eq "two independent isolated tasks both complete" "$rc2" "0"
assert_eq "x.txt has its own content" "$(cat "${PROJECT2}/x.txt" 2>/dev/null)" "X-CONTENT"
assert_eq "y.txt has its own content" "$(cat "${PROJECT2}/y.txt" 2>/dev/null)" "Y-CONTENT"
commit_count2="$(git -C "$PROJECT2" log --oneline | wc -l)"
assert_true "neither commit was lost under the merge lock (got ${commit_count2}, want >=3: init+x+y)" \
  '[[ $commit_count2 -ge 3 ]]'

# Two independent tasks dispatched concurrently must land on two DISTINCT
# pool slots (flock prevents both from acquiring the same one) - proving
# the reuse mechanism does not accidentally serialize genuine parallelism.
wt_count2="$(git -C "$PROJECT2" worktree list | wc -l)"
assert_eq "two concurrent tasks claimed two distinct pool slots (main + run + pool-1 + pool-2)" \
  "$wt_count2" "4"
assert_eq "both slots were created fresh, never colliding on one" \
  "$(grep -c 'created fresh' "${PROJECT2}/out.log" 2>/dev/null || echo 0)" "2"

rm -rf "$PROJECT2"
rm -rf "$PROJECT_DIR"
end_suite
final_report
