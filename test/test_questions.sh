#!/usr/bin/env bash
# Proves the two ways workers share what was decided, through the coordinator:
#
# - the decision log (.orch/decisions.md, or `decisions:` in config.yaml) is put
#   into every worker's prompt - each task, each fix round, fa run, the planner -
#   read from the project itself, so an uncommitted decision reaches the next task;
# - a worker that would have to guess asks instead (run.sh --ask): its reply is
#   not taken as work, nothing is held against its lane, what it changed is put
#   aside, and the task waits - with what depends on it - for `fa answer`. The
#   next attempt is given the question and the answer; --all also adds the answer
#   to the decision log, for every task.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
source "$HERE/harness.sh"
begin_suite "questions and the decision log"
fixture_registry 1 || exit 1        # one lane, b0:fp0, reached through opencode
sandbox_on

FAKE="$(mktemp -d)"; trap 'rm -rf "$FAKE" "$FIXTURE_DIR"' EXIT
mkdir -p "$FAKE/prompts"
# The fake worker leaves every prompt it was given in $FAKE_DIR/prompts, and
# acts on markers in it: ASK_A asks until it is told "A: use uuid"; DO_X runs
# $FAKE_X; SLOW holds its lane; NONEQ does the work and then writes an empty
# question section; ECHO repeats its whole prompt before doing the work.
cat > "$FAKE/opencode" <<'EOF'
#!/usr/bin/env bash
dir=""; prev=""
for a in "$@"; do [[ "$prev" == "--dir" ]] && dir="$a"; prev="$a"; done
[[ "${1:-}" == run && ! -t 0 ]] && { _in="$(cat)"; [[ -n "$_in" ]] && set -- "$@" "$_in"; }   # the prompt, piped
p="${@: -1}"
printf '%s' "$p" > "$(mktemp "$FAKE_DIR/prompts/p.XXXXXX")"
cd "${dir:-.}" || exit 1
[[ "$p" == *SLOW* ]] && sleep 4
if [[ "$p" == *ASK_A* ]]; then
  if [[ "$p" == *"A: use uuid"* ]]; then printf 'done\n' > a.txt; echo "did it with uuid ids"; exit 0; fi
  printf 'half\n' > a.txt
  printf 'I need a decision before I can do this.\n---QUESTION---\nShould ids be uuid or int?\nI would pick uuid.\n'
  exit 0
fi
[[ "$p" == *NONEQ* ]] && { printf 'n\n' > n.txt; printf 'done\n---QUESTION---\nNone.\n'; exit 0; }
[[ "$p" == *ECHO* ]] && { printf '%s\n' "$p"; printf 'e\n' > e.txt; exit 0; }
for k in B C D; do v="FAKE_$k"; [[ "$p" == *"DO_$k"* ]] && eval "${!v:-}"; done
printf '{"ok":true,"agent":"opencode","summary":"done"}'
EOF
chmod +x "$FAKE/opencode"
export FAKE_DIR="$FAKE" PATH="$FAKE:$PATH"

g() { git -C "$P" "$@"; }
project() { # $1 = tasks json ; $2 = config
  P="$(mktemp -d)"; P="$(cd "$P" && pwd -P)"; mkdir -p "$P/.orch"
  printf 'mode: strict\n%s\n' "${2:-}" > "$P/.orch/config.yaml"
  printf 'v1\n' > "$P/x.txt"; printf '%s\n' "$1" > "$P/.orch/tasks.json"
  git -C "$P" init -q -b main; g config user.name t; g config user.email t@t
  g add -A; g commit -qm init
  rm -f "$FAKE"/prompts/p.*
}
orch() { out="$( cd "$P" && TASK_RETRIES=0 FA_VALIDATE_ROUNDS=2 timeout 120 "$REPO/bin/orch.sh" "${1:-run}" </dev/null 2>&1 )"; rc=$?; }
fa() { ( cd "$P" && "$REPO/bin/fa" "$@" 2>&1 ); }
journal() { cat "$P/.orch/journal.ndjson" 2>/dev/null; }
# Text spanning lines, matched whole: assert_contains greps, and grep reads a
# needle with newlines in it as one pattern per line, any of which will do.
has() { if [[ "$2" == *"$3"* ]]; then pass "$1"; else fail "$1 | not found, whole: $3"; fi; }
prompts() { cat "$FAKE"/prompts/p.* 2>/dev/null; }

# --- 1. the decision log reaches every task, uncommitted ----------------------------
project '{"tasks":[{"id":"b","prompt":"DO_B","deps":[],"files":["b.txt"],"category":"general","verify":"test -s b.txt"}]}'
printf '# Decisions\n\n- Money is integer cents, never float.\n' > "$P/.orch/decisions.md"
# The first call writes nothing, so its check fails and a fix round follows.
FAKE_B='[[ -f $FAKE_DIR/once ]] && echo b > b.txt; touch $FAKE_DIR/once' orch; rm -f "$FAKE/once"
assert_contains "the task's prompt carries the decision log" "$(prompts)" "=== DECISIONS ==="
assert_contains "  ...whole" "$(prompts)" "Money is integer cents, never float."
assert_eq "  ...in the first call and in the fix round" "$(grep -l 'Money is integer cents' "$FAKE"/prompts/p.* | wc -l)" "2"
assert_contains "  ...with leave to ask when a task cannot keep a decision" "$(prompts)" "do not break it: ask"
has "  ...set apart from the task by a blank line" "$(prompts)" $'=== END OF DECISIONS ===\n\nDO_B'
has "  ...in the fix round too" "$(prompts)" $'=== END OF DECISIONS ===\n\nThe task:\nDO_B'
assert_contains "the run says the log goes into every task" "$out" "decision log: .orch/decisions.md (~"
assert_eq "  ...and the task was done with it" "$(journal | jq -r 'select(.event=="done") | .task')" "b"

# `decisions:` names another file.
project '{"tasks":[{"id":"b","prompt":"DO_B","deps":[],"files":["b.txt"],"category":"general"}]}' 'decisions: docs/decided.md'
mkdir -p "$P/docs"; printf -- '- Dates are ISO 8601, UTC.\n' > "$P/docs/decided.md"
FAKE_B='echo b > b.txt' orch
assert_contains "decisions: in config.yaml names the log" "$(prompts)" "Dates are ISO 8601, UTC."
project '{"tasks":[{"id":"b","prompt":"DO_B","deps":[],"files":["b.txt"],"category":"general"}]}'
FAKE_B='echo b > b.txt' orch
assert_not_contains "no decision log, no decisions block" "$(prompts)" "=== DECISIONS ==="

# fa run and the planner get it too - each step's prompts in a folder of its own.
project '{"tasks":[]}'
printf -- '- Money is integer cents.\n' > "$P/.orch/decisions.md"
mkdir -p "$FAKE/solo/prompts" "$FAKE/plan/prompts"
( export FAKE_DIR="$FAKE/solo"; fa run "DO_B" >/dev/null )
assert_contains "fa run's worker is given the decision log" "$(cat "$FAKE"/solo/prompts/p.*)" "Money is integer cents."
( cd "$P" && FAKE_DIR="$FAKE/plan" timeout 60 "$REPO/bin/plan.sh" -w "$P" -o "$P/plan.json" "a goal" >/dev/null 2>&1 )
assert_contains "the planner is given the decision log" "$(cat "$FAKE"/plan/prompts/p.*)" "Money is integer cents."
assert_not_contains "  ...but no leave to ask: a plan is not a task" "$(cat "$FAKE"/plan/prompts/p.*)" "IF YOU WOULD HAVE TO GUESS"

# --- 2. a worker asks instead of guessing --------------------------------------------
project '{"tasks":[
  {"id":"a","prompt":"ASK_A","deps":[],"files":["a.txt"],"category":"general","verify":"grep -q done a.txt"},
  {"id":"b","prompt":"DO_B","deps":["a"],"files":["b.txt"],"category":"general"},
  {"id":"c","prompt":"DO_C","deps":[],"files":["c.txt"],"category":"general"}]}'
FAKE_C='echo c > c.txt' orch
assert_contains "every task is given leave to ask" "$(prompts)" "IF YOU WOULD HAVE TO GUESS"
assert_contains "the run says the task asked" "$out" "ASKED a - it waits for an answer: Should ids be uuid or int?"
assert_contains "  ...and lists its whole question" "$out" "      I would pick uuid."
assert_contains "  ...and how to answer it" "$out" "1 question(s) waiting on you - answer each: fa answer <task>"
assert_contains "what depends on it waits too" "$out" "  b — blocked by a dependency above"
assert_eq "the other task is done" "$(journal | jq -r 'select(.event=="done") | .task')" "c"
assert_eq "a question is not a failure" "$(journal | jq -r 'select(.event=="failed" or .event=="attempt_failed" or .event=="verify_failed") | .task')" ""
assert_eq "  ...and nothing is held against the lane" \
  "$(jq -r '.buckets["b0:fp0"].health.consecutive_failures' "$FIXTURE_DIR/buckets.json")" "0"
assert_eq "the journal keeps the question" "$(journal | jq -r 'select(.event=="asked") | .question' | head -1)" "Should ids be uuid or int?"
assert_eq "  ...and who asked" "$(journal | jq -r 'select(.event=="asked") | .model')" "m0-a"
assert_true "what it changed is not left on the run's branch" '[[ ! -e "$P/.orch/worktrees/run/a.txt" ]]'
assert_contains "  ...but kept apart, as a patch" "$(cat "$P/.orch/results/a.asked.patch" 2>/dev/null)" "+half"
assert_true "  ...and none of it landed" '[[ ! -e "$P/a.txt" && -e "$P/c.txt" ]]'
st="$(fa status)"
assert_contains "fa status shows the question" "$st" "ASKED    a  — answer it: fa answer a \"<answer>\""
assert_contains "  ...whole" "$st" "             I would pick uuid."
r="$(fa review)"
assert_contains "fa review shows it waiting on an answer" "$r" "waiting on you: it asked instead of doing it - fa answer a"
assert_contains "  ...with what it changed, kept apart" "$r" "kept apart: git apply .orch/results/a.asked.patch"

# Answering.
assert_contains "an answer needs a task and the answer" "$(fa answer a)" "usage: fa answer <task>"
assert_contains "an unknown task is refused" "$(fa answer nope "x")" 'no task "nope"'
assert_contains "a task with no question is refused" "$(fa answer c "x")" "c has no question waiting"
assert_contains "fa answer records it" "$(fa answer a use uuid)" "answered a - a run still going runs it again with the answer; otherwise: fa resume"
assert_eq "  ...in the journal, with its question" "$(journal | jq -r 'select(.event=="answered") | "\(.question | split("\n")[0]) -> \(.answer)"')" "Should ids be uuid or int? -> use uuid"
assert_contains "fa status shows what was answered" "$(fa status)" "answered a: Should ids be uuid or int? -> use uuid"
assert_not_contains "  ...and no longer a question waiting" "$(fa status)" "ASKED"
assert_contains "the same question is not answered twice" "$(fa answer a "int")" "a has no question waiting"
assert_contains "a worker may not answer" "$(cd "$P" && FA_DEPTH=1 "$REPO/bin/fa" answer a x 2>&1)" "REFUSED"

rm -f "$FAKE"/prompts/p.*
FAKE_B='echo b > b.txt' orch resume
has "the next attempt is given the question and the answer" "$(prompts)" $'Q: Should ids be uuid or int?\nI would pick uuid.\nA: use uuid'
assert_contains "  ...told not to ask it again" "$(prompts)" "do not ask them again"
assert_eq "it is done, and what waited on it ran" "$(journal | jq -r 'select(.event=="done") | .task' | sort | tr '\n' ' ')" "a b c "
assert_eq "  ...and it landed" "$(cat "$P/a.txt" 2>/dev/null)" "done"
r="$(fa review)"
assert_contains "fa review shows the question its work rests on" "$r" "asked: Should ids be uuid or int?"
assert_contains "  ...and the answer" "$r" "answered: use uuid"

# --- 3. --all: one answer, for every task ---------------------------------------------
project '{"tasks":[{"id":"a","prompt":"ASK_A","deps":[],"files":["a.txt"],"category":"general"}]}'
orch
out="$(fa answer a --all use uuid)"
assert_contains "--all adds the answer to the decision log" "$out" "added to the decision log, for every task from now on: .orch/decisions.md"
assert_contains "  ...which it creates, saying what it is for" "$(cat "$P/.orch/decisions.md")" "fa puts this file into every"
assert_contains "  ...the answer, with the question it settles" "$(cat "$P/.orch/decisions.md")" "- use uuid  (a asked: Should ids be uuid or int?)"
rm -f "$FAKE"/prompts/p.*
orch resume
has "the next prompt has it among the decisions" "$(prompts)" $'=== DECISIONS ===\nThese hold'
assert_contains "  ...the answer itself" "$(sed -n '/=== DECISIONS ===/,/=== END OF DECISIONS ===/p' <<<"$(prompts)")" "- use uuid  (a asked"

# --- 4. answered while the run is still going: it runs again in that run --------------
project '{"tasks":[
  {"id":"a","prompt":"ASK_A","deps":[],"files":["a.txt"],"category":"general"},
  {"id":"s","prompt":"SLOW DO_D","deps":[],"files":["s.txt"],"category":"general"}]}'
( cd "$P" && FAKE_D='echo s > s.txt' TASK_RETRIES=0 timeout 120 "$REPO/bin/orch.sh" run </dev/null > "$FAKE/live.log" 2>&1 ) &
live=$!
for _ in $(seq 1 100); do journal | grep -q '"event":"asked"' && break; sleep 0.2; done
fa answer a use uuid >/dev/null
wait "$live"
assert_eq "an answer while the run goes on is taken up by that run" \
  "$(journal | jq -r 'select(.event=="done") | .task' | sort | tr '\n' ' ')" "a s "
assert_eq "  ...one run: it never stopped" "$(grep -c 'complete:' "$FAKE/live.log")" "1"

# --- 5. what is not a question ----------------------------------------------------------
project '{"tasks":[
  {"id":"n","prompt":"NONEQ","deps":[],"files":["n.txt"],"category":"general"},
  {"id":"e","prompt":"ECHO","deps":[],"files":["e.txt"],"category":"general"}]}'
orch
assert_eq "an empty question section after the work, and a reply that repeats its prompt, are work" \
  "$(journal | jq -r 'select(.event=="done") | .task' | sort | tr '\n' ' ')" "e n "
assert_eq "  ...neither asked" "$(journal | jq -r 'select(.event=="asked") | .task')" ""

# ask: no - workers make the call.
project '{"tasks":[{"id":"a","prompt":"ASK_A","deps":[],"files":["a.txt"],"category":"general","verify":"grep -q done a.txt"}]}' 'ask: no'
orch
assert_not_contains "ask: no gives no leave to ask" "$(prompts)" "IF YOU WOULD HAVE TO GUESS"
assert_eq "  ...so the reply is taken as work, and checked" "$(journal | jq -r 'select(.event=="verify_failed") | .task' | head -1)" "a"

# --- 6. run.sh itself -------------------------------------------------------------------
W="$(mktemp -d)"
reg_before="$(md5sum < "$FIXTURE_DIR/buckets.json")"
o="$( "$REPO/bin/run.sh" -b b0:fp0 -w "$W" --ask "ASK_A" 2>"$W/err" )"; r=$?
assert_eq "run.sh --ask exits 7 on a question" "$r" "7"
assert_eq "  ...and records nothing about the model or its wallet" "$(md5sum < "$FIXTURE_DIR/buckets.json")" "$reg_before"
assert_contains "  ...and says so" "$(cat "$W/err")" "the worker asked a question instead of doing the task (opencode:m0-a):"
assert_eq "  ...with the question in RUN-META" "$(sed -n 's/^---RUN-META--- //p' "$W/err" | jq -r '.state + " " + (.question | split("\n")[0])')" "asked Should ids be uuid or int?"
"$REPO/bin/run.sh" -b b0:fp0 -w "$W" "ASK_A" >/dev/null 2>&1; r=$?
assert_eq "without --ask the same reply is an ordinary one" "$r" "0"
printf -- '- Keep it.\n' > "$W/d.md"; rm -f "$FAKE"/prompts/p.*
"$REPO/bin/run.sh" -b b0:fp0 -w "$W" --decisions "$W/d.md" "DO_B" >/dev/null 2>&1
assert_contains "without --ask, a decision is followed and the conflict said" "$(prompts)" "follow the decision and say so in your reply"

# --- 7. fa run: a question lands nothing ----------------------------------------------
project '{"tasks":[]}'
out="$(fa run "ASK_A")"; r=$?
assert_eq "fa run exits 7 when the worker asked" "$( cd "$P" && "$REPO/bin/fa" run "ASK_A" >/dev/null 2>&1; echo $? )" "7"
assert_contains "  ...shows the question" "$out" "Should ids be uuid or int?"
assert_contains "  ...lands nothing, and says what to do" "$out" "nothing lands: the worker asked instead of doing it (above). Put the answer in the prompt and run it again."
assert_contains "  ...keeping what it changed apart" "$out" "what it changed is not work, kept apart: git apply .orch/results/run-"
assert_eq "  ...your branch did not move" "$(g rev-list --count main)" "1"

# --- 8. --news: a background dispatch ended with a question ------------------------
project '{"tasks":[{"id":"a","prompt":"ASK_A","deps":[],"files":["a.txt"],"category":"general"}]}'
( cd "$P" && "$REPO/bin/fa" dispatch --detach </dev/null >/dev/null 2>&1 )
for _ in $(seq 1 150); do [[ -f "$P/.orch/jobs/j1/rc" ]] && break; sleep 0.2; done
assert_contains "--news says a dispatch ended with a question waiting" "$(fa jobs --news)" \
  '1 question(s) waiting on you: fa status shows them, fa answer <task> "<answer>" answers one, then fa resume'

end_suite
