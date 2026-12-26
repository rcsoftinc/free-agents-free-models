#!/usr/bin/env bash
# Proves a run leaves a review: `fa review` says, per task, how it ended, who
# wrote it, whether its own check passed, its commit and the files it changed,
# and what fa dropped or put back; then where the work went - landed, or not
# and why - and the project check. `fa run` ends with its commit and files.
#
# Before this, reviewing a job meant reading the journal through `fa status`
# and finding each task's commit by hand; nothing pointed at what to read.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
source "$HERE/harness.sh"
begin_suite "a run leaves a review"
fixture_registry 1 || exit 1        # one lane, b0:fp0, reached through opencode
sandbox_on

FAKE="$(mktemp -d)"; trap 'rm -rf "$FAKE" "$FIXTURE_DIR"' EXIT
cat > "$FAKE/opencode" <<'EOF'
#!/usr/bin/env bash
dir=""; prev=""
for a in "$@"; do [[ "$prev" == "--dir" ]] && dir="$a"; prev="$a"; done
[[ "${1:-}" == run && ! -t 0 ]] && { _in="$(cat)"; [[ -n "$_in" ]] && set -- "$@" "$_in"; }   # the prompt, piped
p="${@: -1}"; act=""
for k in A B C; do v="FAKE_$k"; [[ "$p" == *"DO_$k"* ]] && act="${!v:-}"; done
( cd "${dir:-.}" && eval "$act" )
printf '{"ok":true,"agent":"opencode","summary":"done"}'
EOF
chmod +x "$FAKE/opencode"
export FAKE_DIR="$FAKE" PATH="$FAKE:$PATH"

g() { git -C "$P" "$@"; }
project() { # $1 = tasks json ; $2 = config ; $3 = nogit
  P="$(mktemp -d)"; P="$(cd "$P" && pwd -P)"; mkdir -p "$P/.orch"
  printf 'mode: strict\n%s\n' "${2:-}" > "$P/.orch/config.yaml"
  printf 'v1\n' > "$P/x.txt"; printf '%s\n' "$1" > "$P/.orch/tasks.json"
  if [[ "${3:-}" != nogit ]]; then
    git -C "$P" init -q -b main; g config user.name t; g config user.email t@t
    g add -A; g commit -qm init
  fi
}
orch() { out="$( cd "$P" && TASK_RETRIES=0 FA_VALIDATE_ROUNDS=1 timeout 120 "$REPO/bin/orch.sh" run </dev/null 2>&1 )"; rc=$?; }
review() { ( cd "$P" && "$REPO/bin/fa" review 2>&1 ); }
journal() { cat "$P/.orch/journal.ndjson" 2>/dev/null; }

# --- 0. nothing to review yet --------------------------------------------------------
project '{"tasks":[]}'
assert_contains "fa review before any run says so" "$(review)" "no run has ended in this project yet"

# --- 1. a run with a task done, one failed, one waiting -------------------------------
project '{"tasks":[
  {"id":"a","prompt":"DO_A","deps":[],"files":["x.txt","y.txt"],"category":"general","verify":"grep -q v2 x.txt"},
  {"id":"b","prompt":"DO_B","deps":[],"files":["z.txt"],"category":"general","verify":"false"},
  {"id":"c","prompt":"DO_C","deps":[],"files":["w.txt"],"category":"general","blocked":"needs the API key"}]}' \
  'verify: test -s x.txt'
FAKE_A='printf "v2\n" > x.txt; printf "one\ntwo\n" > y.txt; echo junk > scratch.txt' FAKE_B='echo z > z.txt' orch
r="$(review)"
sha_a="$(journal | jq -r 'select(.event=="done" and .task=="a") | .sha')"
assert_eq "the journal keeps the task's commit" "$sha_a" "$(g log --format=%H --grep='^fa: a$' -1 main)"
assert_contains "the run says to read it" "$out" "what this run did, per task: fa review"
assert_contains "the review names the branch it built on" "$r" "built on fa/"
assert_contains "  ...how much it committed" "$r" "1 commit(s), 2 files changed, 3 insertions(+), 1 deletion(-)"
assert_contains "  ...the command for the whole diff" "$r" "the whole diff: git diff $(journal | jq -r 'select(.event=="branch") | .from[0:7]')..${sha_a:0:7}"
assert_contains "  ...and that it landed" "$r" "landed on main (fast-forward)"
assert_contains "  ...the project check" "$r" 'project check passed: `test -s x.txt`'
assert_contains "a done task: verified, by whom, in how many attempts" "$r" "done, its own check passed - opencode"
assert_contains "  ...its commit, and how to see it" "$r" "${sha_a:0:7}  git show ${sha_a:0:7}"
assert_contains "  ...each file it changed" "$r" "y.txt | 2 ++"
assert_contains "  ...and what it wrote outside its files, dropped" "$r" "not its files, dropped, not committed (patch: .orch/results/a.undeclared.patch): scratch.txt"
assert_contains "a failed task: why, and where its output is" "$r" 'b              FAILED after 1 attempt(s): its check `false` failed - .orch/results/b.err'
assert_contains "a blocked task: what it waits on" "$r" "c              waiting on you: needs the API key"
assert_contains "and the review says it is not the review" "$r" "Read the diff and the test output before you call it done."

# --- 2. a run that did not land says so, and how to take it ------------------------------
project '{"tasks":[{"id":"a","prompt":"DO_A","deps":[],"files":["x.txt"],"category":"general"}]}' \
  'verify: grep -q v3 x.txt'
FAKE_A='printf "v2\n" > x.txt' FA_PROJECT_FIX=0 orch
r="$(review)"
assert_contains "a failed project check is in the review" "$r" 'PROJECT CHECK FAILS: `grep -q v3 x.txt`'
assert_contains "  ...and that the work did not land" "$r" "NOT LANDED: the project check fails on it"
assert_contains "  ...with the merge that takes it" "$r" "to take it: git merge fa/"

# --- 3. in place, the review says where the work is ---------------------------------------
project '{"tasks":[{"id":"a","prompt":"DO_A","deps":[],"files":["x.txt"],"category":"general"}]}' "" nogit
FAKE_A='printf "v2\n" > x.txt' orch
r="$(review)"
assert_contains "in place, the review says the work is not committed" "$r" "in place: the work is in your working directory, not committed"
assert_contains "  ...and has no commit to show" "$r" "no commit (in place"

# --- 4. a task retried: its attempts are counted -------------------------------------
project '{"tasks":[{"id":"a","prompt":"DO_A","deps":[],"files":["x.txt"],"category":"general","verify":"test -f ok"}]}'
FAKE_A='printf "v2\n" > x.txt; [ -f "$FAKE_DIR/second" ] && : > ok; : > "$FAKE_DIR/second"' \
  out="$( cd "$P" && TASK_RETRIES=1 FA_VALIDATE_ROUNDS=1 timeout 120 "$REPO/bin/orch.sh" run </dev/null 2>&1 )"
assert_contains "a task done on its second try says 2 attempts" "$(review)" "2 attempt(s)"
rm -f "$FAKE/second"

# --- 5. fa run ends with its commit and its files -------------------------------------------
project '{"tasks":[]}'
out="$( cd "$P" && timeout 120 "$REPO/bin/fa" run -b b0:fp0 "DO_A" </dev/null 2>&1 )"
FAKE_A='printf "v2\n" > x.txt' out="$( cd "$P" && FAKE_A='printf "v2\n" > x.txt' timeout 120 "$REPO/bin/fa" run -b b0:fp0 "DO_A" </dev/null 2>&1 )"
sha="$(g rev-parse --short=7 main)"
assert_contains "fa run's last lines name its commit, its size and where it went" "$out" "review: ${sha} 1 file changed, 1 insertion(+), 1 deletion(-), landed on main - git show ${sha}"
assert_contains "  ...and its files" "$out" "x.txt | 2 +-"

# --- 6. --news points a dispatch's reviewer at fa review ------------------------------------
J="$P/.orch/jobs/j1"; mkdir -p "$J"
echo 'fa dispatch --detach' > "$J/cmd"; echo $(( $(date +%s) - 30 )) > "$J/started_at"
date +%s > "$J/finished_at"; echo 0 > "$J/rc"
assert_contains "a dispatch that ended is reviewed with fa review" "$( cd "$P" && "$REPO/bin/fa" jobs --news 2>&1 )" "review it: fa review"

end_suite
final_report
