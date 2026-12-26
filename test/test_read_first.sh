#!/usr/bin/env bash
# Proves "read" in tasks.json: a task names the files its worker reads first,
# instead of the coordinator quoting them into the prompt. A worker works in a
# copy of the project and can open any of them; what it cannot do is guess at
# one that is not there. So the list reaches exactly the task that asked for
# it, and a path that will not exist when the task starts - not in the project,
# not written by a task it depends on - stops the run before any agent starts,
# stops `fa dispatch --detach` in the foreground, and gets a plan rejected.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
source "$HERE/harness.sh"
begin_suite "read: the files a worker reads first"
# Two lanes, both agents that take --dir, so FA_STUB_WRITE lands where the
# runner verifies it.
fixture_registry 2 || exit 1
sandbox_on
clear_modes

b64() { printf '%s' "$1" | base64 -w0; }
PROMPTS="$(mktemp -d)"; export STUB_PROMPT_DIR="$PROMPTS"
trap 'rm -rf "$PROMPTS" "$FIXTURE_DIR"' EXIT

mkproj() { # $1=tasks.json -> project dir, with docs/spec.md and src/util.js in it
  local p; p="$(mktemp -d)"
  mkdir -p "$p/.orch" "$p/docs" "$p/src"
  printf 'the spec\n' > "$p/docs/spec.md"; printf 'export const x = 1\n' > "$p/src/util.js"
  printf '%s' "$1" > "$p/.orch/tasks.json"
  printf '%s' "$p"
}
run_orch() { # $1=project, rest=orch.sh run flags -> exit code; log in out.log
  local p="$1"; shift
  ( cd "$p" && TASK_RETRIES=0 timeout 120 "$REPO/bin/orch.sh" run .orch/tasks.json "$@" ) >"$p/out.log" 2>&1
  printf '%s' "$?"
}
prompt_of() { # $1=a word only that task's prompt has -> that prompt
  grep -l -- "$1" "$PROMPTS"/prompt.* 2>/dev/null | head -1 | xargs -r cat
}
calls() { find "$PROMPTS" -name 'prompt.*' | wc -l | tr -d ' '; }

# --- 1. the list reaches the task that asked, and nothing else ----------------
P="$(mkproj "{\"tasks\":[
 {\"id\":\"parser\",\"prompt\":\"TASK-PARSER write it\\nFA_STUB_WRITE:parser.js:$(b64 p)\",
  \"deps\":[],\"files\":[\"parser.js\"],\"read\":[\"docs/spec.md\",\"./src/\"]},
 {\"id\":\"other\",\"prompt\":\"TASK-OTHER write it\\nFA_STUB_WRITE:other.js:$(b64 o)\",
  \"deps\":[],\"files\":[\"other.js\"]}]}")"
rc="$(run_orch "$P")"
assert_eq "a run whose read paths are all there completes" "$rc" "0"
pp="$(prompt_of TASK-PARSER)"
assert_contains "the worker is told to read first" "$pp" "Read these first"
assert_contains "it is told it has them, unquoted" "$pp" "in your working directory"
assert_contains "the first path reaches it" "$pp" "- docs/spec.md"
assert_contains "the folder reaches it, as written" "$pp" "- ./src/"
assert_not_contains "the file itself is not pasted in" "$pp" "the spec"
assert_true "the list comes before the task" \
  '[[ "${pp%%TASK-PARSER*}" == *"Read these first"* ]]'
assert_not_contains "a task that names nothing is told nothing" \
  "$(prompt_of TASK-OTHER)" "Read these first"

# --- 2. a file a dependency writes, directly or through another ---------------
rm -f "$PROMPTS"/prompt.*
P="$(mkproj "{\"tasks\":[
 {\"id\":\"gen\",\"prompt\":\"TASK-GEN\\nFA_STUB_WRITE:gen/out.txt:$(b64 g)\",
  \"deps\":[],\"files\":[\"gen/out.txt\"]},
 {\"id\":\"mid\",\"prompt\":\"TASK-MID\\nFA_STUB_WRITE:mid.txt:$(b64 m)\",
  \"deps\":[\"gen\"],\"files\":[\"mid.txt\"],\"read\":[\"gen/out.txt\"]},
 {\"id\":\"top\",\"prompt\":\"TASK-TOP\\nFA_STUB_WRITE:top.txt:$(b64 t)\",
  \"deps\":[\"mid\"],\"files\":[\"top.txt\"],\"read\":[\"gen\",\"mid.txt\"]}]}")"
rc="$(run_orch "$P")"
assert_eq "a path a dependency writes is accepted before it exists" "$rc" "0"
assert_contains "and reaches the task that reads it" "$(prompt_of TASK-MID)" "- gen/out.txt"
assert_contains "a dependency of a dependency counts, and a folder it writes in" \
  "$(prompt_of TASK-TOP)" "- gen"

# --- 3. a path that will not be there stops the run before any agent ----------
refused() { # $1=label $2=tasks.json $3=what the log must name
  rm -f "$PROMPTS"/prompt.*
  local p rc; p="$(mkproj "$2")"
  rc="$(run_orch "$p")"
  assert_eq "$1: the run is refused" "$rc" "3"
  assert_eq "$1: no agent was started" "$(calls)" "0"
  assert_contains "$1: the log names it" "$(cat "$p/out.log")" "$3"
  assert_true "$1: nothing was journaled as started" \
    '! grep -q "\"event\":\"started\"" "$p/.orch/journal.ndjson" 2>/dev/null'
}
refused "a missing file" '{"tasks":[
 {"id":"a","prompt":"x","deps":[],"files":["a.txt"],"read":["docs/missing.md"]}]}' \
  "a: read path docs/missing.md is not in the project, and no task it depends on writes it"
refused "a file only a sibling writes" '{"tasks":[
 {"id":"a","prompt":"x","deps":[],"files":["gen.txt"]},
 {"id":"b","prompt":"y","deps":[],"files":["b.txt"],"read":["gen.txt"]}]}' \
  "b: read path gen.txt is not in the project"
refused "a file the task itself writes" '{"tasks":[
 {"id":"a","prompt":"x","deps":[],"files":["new.txt"],"read":["new.txt"]}]}' \
  "a: read path new.txt is not in the project"
refused "an absolute path" '{"tasks":[
 {"id":"a","prompt":"x","deps":[],"files":["a.txt"],"read":["/etc/hostname"]}]}' \
  "a: read path /etc/hostname must be relative to the project and inside it"
refused "a path out of the project" '{"tasks":[
 {"id":"a","prompt":"x","deps":[],"files":["a.txt"],"read":["docs/../../x"]}]}' \
  "must be relative to the project and inside it"
refused "a home path" '{"tasks":[
 {"id":"a","prompt":"x","deps":[],"files":["a.txt"],"read":["~/.bashrc"]}]}' \
  "must be relative to the project and inside it"
refused "read as a string" '{"tasks":[
 {"id":"a","prompt":"x","deps":[],"files":["a.txt"],"read":"docs/spec.md"}]}' \
  'a: "read" must be a list of paths'
refused "an empty path" '{"tasks":[
 {"id":"a","prompt":"x","deps":[],"files":["a.txt"],"read":[""]}]}' \
  'a: "read" must be a list of paths'

# A dry run checks too - it is how a coordinator tries a plan for free.
P="$(mkproj '{"tasks":[{"id":"a","prompt":"x","deps":[],"files":["a.txt"],"read":["nope.md"]}]}')"
rc="$(run_orch "$P" --dry-run)"
assert_eq "a dry run refuses it as well" "$rc" "3"

# --- 4. fa dispatch --detach says so in the foreground, and starts no job -----
P="$(mkproj '{"tasks":[{"id":"a","prompt":"x","deps":[],"files":["a.txt"],"read":["nope.md"]}]}')"
out="$(cd "$P" && "$REPO/bin/fa" dispatch --detach </dev/null 2>&1)"; rc=$?
assert_eq "a detached dispatch is refused at once" "$rc" "3"
assert_contains "it names the path" "$out" "a: read path nope.md is not in the project"
assert_true "no background job was created" '[[ ! -d "$P/.orch/jobs/j1" ]]'

# --- 5. the planner is held to the same rule ----------------------------------
PROJ="$(mktemp -d)"; printf '# a project\n' > "$PROJ/README.md"; OUT="$PROJ/plan.json"
clear_modes; mode_for opencode planbadread; mode_for kilo planbadread
timeout 120 "$REPO/bin/plan.sh" -w "$PROJ" -o "$OUT" --max-tries 2 "build" >"$PROJ/plan.log" 2>&1
assert_eq "a plan naming a file nobody has is rejected" "$?" "2"
assert_true "and not written" '[[ ! -s "$OUT" ]]'
assert_contains "the rejection says why" "$(cat "$PROJ/plan.log")" "read path nowhere.md is not in the project"
clear_modes; mode_for opencode planread; mode_for kilo planread
timeout 120 "$REPO/bin/plan.sh" -w "$PROJ" -o "$OUT" --max-tries 2 "build" >/dev/null 2>&1
assert_eq "a plan whose reads are in the project or written by a dependency is kept" "$?" "0"
assert_eq "with its read lists" "$(jq -c '[.tasks[].read]' "$OUT" 2>/dev/null)" '[["README.md"],["one.txt"]]'
rm -f "$PROMPTS"/prompt.*
clear_modes; mode_for opencode planbad; mode_for kilo planbad
timeout 120 "$REPO/bin/plan.sh" -w "$PROJ" -o "$PROJ/x.json" --max-tries 1 "build" >/dev/null 2>&1
assert_contains "the planner is told what read is for" "$(cat "$PROMPTS"/prompt.* 2>/dev/null)" '"read" lists the files the worker must read before it starts'
assert_contains "and that a worker can open any file" "$(cat "$PROMPTS"/prompt.* 2>/dev/null)" "can open any file in it"
# A paraphrased spec loses what a check looks for (gentle-shell#1718); a translated
# one changes text a user will see.
assert_contains "and that exact text in the goal travels word for word" \
  "$(cat "$PROMPTS"/prompt.* 2>/dev/null)" "word for word, in the GOAL's language. Never reword,"
clear_modes
rm -rf "$PROJ"

end_suite
final_report
