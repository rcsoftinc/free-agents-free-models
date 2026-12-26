#!/usr/bin/env bash
# Proves a run never works in your working directory: in a git project it
# builds on its own branch, fa/<time>, in its own worktree, from your last
# commit - and lands at the end, into the branch it started from, by a
# fast-forward or a merge git says is clean. Anything else leaves the work on
# its branch, untouched, with the reason and the command that takes it.
#
# Before this a run outside push mode worked in the directory you were in:
# workers wrote beside your uncommitted changes, saw them, and committed onto
# your branch while you were on it. A coordinator could not keep working
# while a job ran.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
source "$HERE/harness.sh"
begin_suite "a run builds in its own copy, and lands"
fixture_registry 1 || exit 1        # one lane, b0:fp0, reached through opencode
sandbox_on

FAKE="$(mktemp -d)"; trap 'rm -rf "$FAKE" "$FIXTURE_DIR"' EXIT
# A fake agent that runs, in its workdir, what $FAKE_A / $FAKE_B / $FAKE_FIX
# say for a prompt with DO_A / DO_B / the project check's fix, and notes where
# it ran and what it found there.
cat > "$FAKE/opencode" <<'EOF'
#!/usr/bin/env bash
dir=""; prev=""
for a in "$@"; do [[ "$prev" == "--dir" ]] && dir="$a"; prev="$a"; done
[[ "${1:-}" == run && ! -t 0 ]] && { _in="$(cat)"; [[ -n "$_in" ]] && set -- "$@" "$_in"; }   # the prompt, piped
p="${@: -1}"; act=""
if [[ "$p" == *"The project's own check fails"* ]]; then act="${FAKE_FIX:-}"
else for k in A B; do v="FAKE_$k"; [[ "$p" == *"DO_$k"* ]] && act="${!v:-}"; done; fi
( cd "${dir:-.}" && pwd -P >> "$FAKE_DIR/where" && eval "$act" )
printf '{"ok":true,"agent":"opencode","summary":"done"}'
EOF
chmod +x "$FAKE/opencode"
export FAKE_DIR="$FAKE" PATH="$FAKE:$PATH"

g() { git -C "$P" -c user.name=t -c user.email=t@t "$@"; }
project() { # $1 = extra config lines ; $2 = nogit
  P="$(mktemp -d)"; P="$(cd "$P" && pwd -P)"; mkdir -p "$P/.orch"
  printf 'mode: strict\n%s\n' "${1:-}" > "$P/.orch/config.yaml"
  printf 'notes\n' > "$P/notes.txt"; printf 'v1\n' > "$P/x.txt"
  jq -n '{tasks:[{id:"a", prompt:"DO_A", deps:[], files:["x.txt"], category:"general"}]}' \
    > "$P/.orch/tasks.json"
  if [[ "${2:-}" != nogit ]]; then
    git -C "$P" init -q -b main; g add -A; g commit -qm init
    git -C "$P" config user.name t; git -C "$P" config user.email t@t
  fi
  rm -f "$FAKE/where"
}
orch() { # $1 = run | resume -> $rc, $out
  out="$( cd "$P" && TASK_RETRIES=0 timeout 120 "$REPO/bin/orch.sh" "${1:-run}" </dev/null 2>&1 )"
  rc=$?
}
journal() { cat "$P/.orch/journal.ndjson" 2>/dev/null; }
status() { ( cd "$P" && "$REPO/bin/fa" status 2>&1 ); }
branches() { g for-each-ref --format='%(refname:short)' refs/heads/fa/; }

# --- 1. the worker is not in your directory, and the work lands --------------------
project
printf 'mine\n' >> "$P/notes.txt"                    # yours, not committed
FAKE_A='printf "v2\n" > x.txt; cat notes.txt > "$FAKE_DIR/seen"; echo x > seen.txt' orch
assert_eq "the run ends 0" "$rc" "0"
assert_eq "the worker ran in the run's own worktree" "$(head -1 "$FAKE/where")" "$P/.orch/worktrees/run"
assert_contains "the run says where it builds" "$out" "building on a new branch, fa/"
assert_contains "  ...and that your uncommitted change stays yours" "$out" "1 uncommitted change(s): they stay yours"
assert_eq "the worker saw the last commit, not your change" "$(cat "$FAKE/seen" 2>/dev/null)" "notes"
assert_eq "the task's file landed in your directory" "$(cat "$P/x.txt")" "v2"
assert_eq "  ...committed on your branch, as the task" "$(g log -1 --format=%s main)" "fa: a"
assert_eq "  ...by a fast-forward: no merge commit" "$(g rev-list --count --merges main)" "0"
assert_eq "your uncommitted change is still there, uncommitted" "$(cat "$P/notes.txt")" $'notes\nmine'
assert_contains "  ...git still lists it as yours" "$(g status --porcelain)" " M notes.txt"
assert_true "what the task did not declare did not land" '[[ ! -e "$P/seen.txt" ]]'
assert_contains "the landing is journaled" "$(journal)" '"event":"landed"'
assert_contains "  ...how" "$(journal)" '"how":"fast-forward","commits":"1"'
assert_contains "fa status says it landed" "$(status)" "landed  1 commit(s) on main (fast-forward)"
assert_eq "the run's branch is gone: its commits are on yours" "$(branches)" ""
assert_eq "your directory is still on your branch" "$(g symbolic-ref --short HEAD)" "main"

# --- 2. the next run reuses the run's worktree, from the new last commit -------------
jq -n '{tasks:[{id:"b", prompt:"DO_B", deps:[], files:["y.txt"], category:"general"}]}' > "$P/.orch/tasks.json"
g add .orch/tasks.json 2>/dev/null; rm -f "$FAKE/where"
FAKE_B='cat x.txt > y.txt' orch
assert_eq "a second run lands too" "$rc" "0"
assert_eq "  ...in the same worktree" "$(head -1 "$FAKE/where")" "$P/.orch/worktrees/run"
assert_eq "  ...which started from the work the first run landed" "$(cat "$P/y.txt" 2>/dev/null)" "v2"
assert_eq "  ...and one run worktree is all there is (main + run)" "$(g worktree list | wc -l | tr -d ' ')" "2"

# --- 3. your branch moved while the run was on: a clean merge -------------------------
project
FAKE_A='printf "v2\n" > x.txt; printf "later\n" > "'"$P"'/other.txt"; git -C "'"$P"'" add other.txt; git -C "'"$P"'" -c user.name=t -c user.email=t@t commit -qm "yours, meanwhile"' orch
assert_eq "a branch that moved still lands, when the two merge cleanly" "$rc" "0"
assert_eq "  ...as a merge commit" "$(g log -1 --format=%s main)" "fa: land $(journal | jq -r 'select(.event=="landed") | .branch')"
assert_contains "  ...journaled as a merge" "$(journal)" '"how":"merge"'
assert_eq "  ...with your commit and the task's both in" "$(cat "$P/x.txt"; cat "$P/other.txt")" $'v2\nlater'
assert_eq "  ...under your identity, not fa's" "$(g log -1 --format=%an main)" "t"

# --- 4. ...and a conflict: nothing is touched, the work waits on its branch ------------
project
FAKE_A='printf "theirs\n" > x.txt; printf "yours\n" > "'"$P"'/x.txt"; git -C "'"$P"'" -c user.name=t -c user.email=t@t commit -qam "yours, meanwhile"' orch
b="$(journal | jq -r 'select(.event=="branch") | .branch' | tail -1)"
assert_eq "a run that cannot land ends 1" "$rc" "1"
assert_contains "  ...and says why" "$out" "NOT landed: the run's work is on ${b}, not on main - main moved while the run was on, and the two do not merge cleanly"
assert_contains "  ...and how to take it" "$out" "to take it: git merge ${b}"
assert_eq "your file is as you left it" "$(cat "$P/x.txt")" "yours"
assert_eq "  ...no merge was left half done" "$(g status --porcelain --untracked-files=no)" ""
assert_eq "the work is on its branch" "$(g show "${b}:x.txt")" "theirs"
assert_contains "fa status says it did not land, and why" "$(status)" "NOT LANDED  on ${b}: main moved"
assert_contains "the reason is journaled" "$(journal)" '"event":"land_skipped"'
orch resume
assert_contains "a resume continues that branch" "$out" "continuing ${b}"
jq -n '{tasks:[{id:"c", prompt:"DO_B", deps:[], files:["z.txt"], category:"general"}]}' > "$P/.orch/tasks.json"
FAKE_B='printf "z\n" > z.txt' orch
assert_contains "a new plan says the last one's work never landed, and where it is" "$out" \
  "the last plan's work never landed: it stays on ${b} - git merge ${b} to take it"
assert_eq "  ...and the branch is still there" "$(g show "${b}:x.txt")" "theirs"

# --- 5. an uncommitted change of yours in a file the run changed: git refuses ---------
project
printf 'my edit\n' > "$P/x.txt"
FAKE_A='printf "v2\n" > x.txt' orch
assert_contains "the run names the file at the start" "$out" "x.txt: a task writes or reads it"
assert_eq "it cannot land over your edit" "$rc" "1"
assert_contains "  ...git refused, to keep your change" "$out" "git refused, to keep a change of yours"
assert_eq "your edit is untouched" "$(cat "$P/x.txt")" "my edit"

# --- 6. you switched branch while the run was on --------------------------------------
project
g branch other
FAKE_A='printf "v2\n" > x.txt; git -C "'"$P"'" checkout -q other' orch
assert_eq "it does not land on a branch you were not on when it started" "$rc" "1"
assert_contains "  ...and says so" "$out" "your working directory is on other now, not on main"
assert_eq "  ...neither branch changed" "$(g show main:x.txt; g show other:x.txt)" $'v1\nv1'

# --- 7. the project check fails: it does not land -------------------------------------
project 'verify: grep -q v3 x.txt'
FAKE_A='printf "v2\n" > x.txt' FA_PROJECT_FIX=0 orch
assert_eq "a failing project check holds the work back" "$rc" "1"
assert_contains "  ...the check ran on the run's branch, which is what would land" "$out" "project check FAILED"
assert_contains "  ...and the landing says why" "$out" "the project check fails on it"
assert_eq "  ...your branch is as it was" "$(g show main:x.txt)" "v1"

# --- 8. a dependent task sees the work before it, on the run's branch ------------------
project
jq -n '{tasks:[{id:"a", prompt:"DO_A", deps:[], files:["x.txt"], category:"general"},
              {id:"b", prompt:"DO_B", deps:["a"], files:["y.txt"], category:"general"}]}' > "$P/.orch/tasks.json"
g add -A; g commit -qm plan
FAKE_A='printf "v2\n" > x.txt' FAKE_B='cat x.txt > y.txt' orch
assert_eq "a dependent pair lands" "$rc" "0"
assert_eq "  ...the second saw the first's work" "$(cat "$P/y.txt")" "v2"
assert_eq "  ...each its own commit, in order" "$(g log -2 --format=%s main | tr '\n' ' ')" "fa: b fa: a "

# --- 8b. an undeclared change is put back - unless another task owns that file ---------
# Tasks beside each other on the run's branch share it: what one wrote outside
# its files is undone, but not a file another task declares - that is the
# other task's work, perhaps in progress.
project
jq -n '{tasks:[{id:"a", prompt:"DO_A", deps:[], files:["x.txt"], category:"general"},
              {id:"b", prompt:"DO_B", deps:["a"], files:["y.txt"], category:"general",
               blocked:"waits on you"}]}' > "$P/.orch/tasks.json"
g add -A; g commit -qm plan
FAKE_A='printf "v2\n" > x.txt; printf "stray\n" > stray.txt; printf "b-work\n" > y.txt' orch
assert_true "a file no task declares is put back" '[[ ! -e "$P/.orch/worktrees/run/stray.txt" ]]'
assert_eq "  ...a file another task declares is left for it" "$(cat "$P/.orch/worktrees/run/y.txt" 2>/dev/null)" "b-work"
assert_true "  ...and neither landed" '[[ ! -e "$P/stray.txt" && ! -e "$P/y.txt" ]]'

# --- 9. a read path you have not committed: said before anything starts --------------
project
printf 'draft\n' > "$P/spec.md"
jq -n '{tasks:[{id:"a", prompt:"DO_A", deps:[], files:["x.txt"], read:["spec.md"], category:"general"}]}' > "$P/.orch/tasks.json"
FAKE_A='printf "v2\n" > x.txt' orch
assert_eq "a run whose read path is not committed stops (exit 3)" "$rc" "3"
assert_contains "  ...and says to commit it" "$out" "a: read path spec.md is in your working directory but not committed"
assert_true "  ...before any worker started" '[[ ! -s "$FAKE/where" ]]'
out="$( cd "$P" && "$REPO/bin/fa" dispatch --detach 2>&1 )"; rc=$?
assert_eq "fa dispatch --detach stops in the foreground too" "$rc" "3"
assert_contains "  ...with the same reason" "$out" "spec.md is in your working directory but not committed"

# --- 10. without git, or when asked: in place, as before -----------------------------
project "" nogit
FAKE_A='printf "v2\n" > x.txt' orch
assert_eq "a project without git still runs" "$rc" "0"
assert_contains "  ...in place, and says why" "$out" "in place: the workers change your working directory itself - the project is not a git repository"
assert_eq "  ...in your directory" "$(head -1 "$FAKE/where")" "$P"
assert_eq "  ...where the work is" "$(cat "$P/x.txt")" "v2"
project
FAKE_A='printf "v2\n" > x.txt' FA_IN_PLACE=1 orch
assert_contains "FA_IN_PLACE=1 works in your directory" "$out" "in place: the workers change your working directory itself - FA_IN_PLACE=1"
assert_eq "  ...and commits nothing" "$(g rev-list --count main)" "1"
assert_eq "  ...the change is there, yours to commit" "$(g status --porcelain --untracked-files=no)" " M x.txt"

# --- 11. a detached HEAD: built, and left on its branch ------------------------------
project
g checkout -q --detach
FAKE_A='printf "v2\n" > x.txt' orch
assert_contains "from a detached HEAD the work stays on its branch" "$out" "there is no branch to land on"
assert_eq "  ...where it is" "$(g show "$(branches | head -1):x.txt")" "v2"

# --- 12. fa run: one prompt, in a copy of its own, landed as one commit -------------
farun() { # prompt -> $rc, $out
  out="$( cd "$P" && FA_VALIDATE_ROUNDS=1 timeout 120 "$REPO/bin/fa" run -b b0:fp0 "$@" </dev/null 2>&1 )"; rc=$?
}
project
printf 'mine\n' >> "$P/notes.txt"
rm -f "$FAKE/where"
FAKE_A='printf "v2\n" > x.txt; printf "new\n" > made.txt; cat notes.txt > "$FAKE_DIR/seen"' farun "DO_A: bump x"
assert_eq "fa run ends 0" "$rc" "0"
assert_eq "  ...its worker ran in a solo slot, not your directory" "$(head -1 "$FAKE/where")" "$P/.orch/worktrees/solo-1"
assert_eq "  ...from your last commit" "$(cat "$FAKE/seen")" "notes"
assert_eq "everything it changed landed" "$(cat "$P/x.txt"; cat "$P/made.txt")" $'v2\nnew'
assert_eq "  ...as one commit named for the prompt" "$(g log -1 --format=%s main)" "fa: DO_A: bump x"
assert_contains "  ...with the worker that wrote it" "$(g log -1 --format=%B main)" "Assisted-by: opencode"
assert_eq "your uncommitted change is still yours" "$(cat "$P/notes.txt")" $'notes\nmine'
assert_eq "no branch is left behind" "$(branches)" ""
assert_true "nothing went into the plan's journal" '[[ ! -s "$P/.orch/journal.ndjson" ]]'
rm -f "$FAKE/where"
FAKE_A='printf "v3\n" > x.txt' farun --verify false "DO_A again"
assert_true "a run whose verify fails ends non-zero" '[[ $rc -ne 0 ]]'
assert_contains "  ...lands nothing, and keeps what it did as a patch" "$out" "the run failed, so nothing of it lands"
assert_eq "  ...your file is as it was" "$(cat "$P/x.txt")" "v2"
assert_contains "  ...the patch has the change" "$(cat "$P"/.orch/results/run-*.patch 2>/dev/null)" "+v3"
FAKE_A=':' farun "DO_A nothing"
assert_contains "a run that changes nothing says so" "$out" "the worker changed nothing"
# A slot in use is never shared: with solo-1 held (by another run), the next
# run takes solo-2.
mkdir -p "$P/.orch/worktrees"
( flock -x 9; sleep 4 ) 9>"$P/.orch/worktrees/.pool-solo-1.lock" &
hold=$!; sleep 0.5; rm -f "$FAKE/where"
FAKE_A='printf "q\n" > q.txt' farun "DO_A q"
wait "$hold"
assert_eq "a run takes the next free slot when one is in use" "$(head -1 "$FAKE/where")" "$P/.orch/worktrees/solo-2"
assert_eq "  ...and lands from there" "$(cat "$P/q.txt" 2>/dev/null)" "q"
project "" nogit
FAKE_A='printf "v2\n" > x.txt' farun "DO_A"
assert_eq "fa run without git still works in your directory" "$(cat "$P/x.txt")" "v2"
project
FAKE_A='printf "v2\n" > x.txt' FA_IN_PLACE=1 farun "DO_A"
assert_eq "  ...and with FA_IN_PLACE=1" "$(g status --porcelain --untracked-files=no)" " M x.txt"

end_suite
final_report
