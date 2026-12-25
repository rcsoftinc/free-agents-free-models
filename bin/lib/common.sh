# common.sh - shared paths, logging and registry access.
# Source, do not execute.

# State is MACHINE-WIDE by default: one registry serves every project on this box.
#
# It lived inside the clone for a while, which made a project self-contained but
# had a real hazard: leases are files in this directory, so two projects running
# at once could not see each other's locks and could dispatch onto the SAME
# wallet simultaneously - exactly the collision this design exists to prevent.
# A machine-wide directory makes leasing work across projects, and stops every
# new project re-probing credentials it already knew about.
#
# The trade: deleting a project's .free-agents/ no longer removes everything.
# Set FREE_AGENTS_STATE=<clone>/state to go back to per-project isolation.
#
# NOTE: no secrets are stored here. Credentials stay in each agent's own config;
# this keeps only sha256 FINGERPRINTS, which is what lets it tell two wallets
# apart without ever holding a key.
STATE_DIR="${FREE_AGENTS_STATE:-${XDG_STATE_HOME:-$HOME/.local/state}/free-agents}"
REGISTRY="${STATE_DIR}/buckets.json"
REGISTRY_LOCK="${STATE_DIR}/.registry.lock"

log()  { printf '[%s] %s\n' "${LOG_TAG:-free-agents}" "$*" >&2; }
die()  { printf '[%s] ERROR: %s\n' "${LOG_TAG:-free-agents}" "$*" >&2; exit 3; }
have() { command -v "$1" >/dev/null 2>&1; }

# timeout, with no controlling terminal. timeout runs its command in a background
# process group, so a command touching the terminal gets the group stopped - and
# uutils timeout (Ubuntu 26.04) is stopped with it, so its limit never fires. A
# real agy probe froze setup.sh that way for 25 minutes. With no terminal, opening
# /dev/tty just fails. -w because a session leader makes setsid fork, and without
# it the caller would lose both the output and the exit code.
#
# Every agent and every check runs through here, so this is also where they lose
# sudo. no_new_privs is inherited by all they start and cannot be cleared, so a
# NOPASSWD rule meant for the coordinator does nothing for a worker with its
# approvals off. Checks get it too: they run code a worker just edited. Not a
# security boundary (docs/SETUP.md says what gets around it), and absent where
# setpriv is, such as macOS, because there is nothing to fall back on.
#
# Inside a background job (FA_LIVE_LOG, set by job_run), a command labelled with
# _FA_LIVE_TAG also has its output copied to the job's log as it arrives, which is
# what the job's herdr pane follows. The label is a plain variable, not exported, so
# only the agents and checks that set it are copied; a caller that throws stderr
# away, like the model listing in buckets.sh, keeps doing so. Some CLIs print nothing
# until they finish (hermes -z, pi --print), so live_progress reports for those.
timeout_no_tty() { # $1=seconds; then the command
  local run=(timeout)
  if have setpriv && setpriv --no-new-privs true 2>/dev/null; then
    run=(setpriv --no-new-privs timeout)
  fi
  if have setsid && setsid -w true 2>/dev/null; then
    run=(setsid -w "${run[@]}")
  fi
  if [[ -n "${FA_LIVE_LOG:-}" && -n "${_FA_LIVE_TAG:-}" ]]; then
    local rc=0 progress
    # Its output must not join the captured output, or fa would classify it.
    live_progress "$BASHPID" >/dev/null 2>&1 &
    progress=$!
    "${run[@]}" "$@" > >(live_copy) 2>&1 || rc=$?
    kill "$progress" 2>/dev/null
    wait "$progress" 2>/dev/null
    return "$rc"
  fi
  "${run[@]}" "$@"
}

# One line for the job's log. A dispatch shares that log between its tasks, so a line
# names its task. Nothing that could hide other lines in the pane gets through, and
# lines that were only colour codes are dropped.
live_line() { # $1=text
  local s="$1" colour=$'\033''\[[0-9;]*[A-Za-z]'
  while [[ "$s" =~ $colour ]]; do s="${s//"${BASH_REMATCH[0]}"/}"; done
  s="${s//$'\033'/}"; s="${s//$'\r'/}"
  [[ -n "${s//[[:space:]]/}" ]] || return 0
  { printf '  %s%s | %s\n' "${FA_TASK_ID:+[$FA_TASK_ID] }" "$_FA_LIVE_TAG" "$s" >>"$FA_LIVE_LOG"; } 2>/dev/null
}

# stdin -> stdout as it came, and each line to the job's log as it arrives.
live_copy() {
  local line
  while IFS= read -r line || [[ -n "$line" ]]; do
    printf '%s\n' "$line"
    live_line "$line"
  done
}

# Every FA_LIVE_STEP seconds, the files changed since last time, or after four quiet
# steps, that the work is still going. Agent-independent, so it works for a CLI that
# prints nothing until it ends. Stops if the shell it reports for is gone.
live_progress() { # $1=pid of that shell
  local owner="$1" step="${FA_LIVE_STEP:-15}" wd="${FA_WORKDIR:-$PWD}" start=$SECONDS
  local quiet=0 nap="" marker f spent names n
  marker="$(mktemp)" || return 0
  trap '[[ -z "$nap" ]] || kill "$nap" 2>/dev/null; rm -f "$marker"; exit 0' TERM
  while kill -0 "$owner" 2>/dev/null; do
    sleep "$step" & nap=$!
    wait "$nap"
    spent=$(( SECONDS - start )); spent="$(( spent / 60 ))m$(( spent % 60 ))s"
    names=""; n=0
    while IFS= read -r f; do
      n=$(( n + 1 ))
      [[ $n -gt 5 ]] || names+=" ${f#"$wd"/}"
    done < <(find "$wd" -mindepth 1 -type d \( -name '.*' -o -name node_modules \) -prune \
               -o -type f -newer "$marker" -print 2>/dev/null | head -n 200)
    touch "$marker"
    if [[ $n -gt 0 ]]; then
      quiet=0
      [[ $n -le 5 ]] || names+=" and $(( n - 5 )) more"
      live_line "(fa: ${spent} in, changed:${names})"
    else
      quiet=$(( quiet + 1 ))
      if [[ $quiet -ge 4 ]]; then
        quiet=0
        live_line "(fa: ${spent} in, still working)"
      fi
    fi
  done
  rm -f "$marker"
}

# jq: is the current bucket `.` allowed to count and be scheduled, given its last
# liveness probe? One definition, because `fa lanes` and dispatch must agree.
# Both states are held until a probe answers, not by a timer: no model answered
# (unresponsive), or a setting at the provider refuses every free model until a
# person turns it on (opt_in_required, classify.sh).
wallet_answered_pred() { printf '(.health.state != "unresponsive" and .health.state != "opt_in_required")'; }

# Workers never dispatch. Every agent fa launches is a WORKER: adapter_invoke
# hands it FA_DEPTH=1, which its shell commands inherit whichever of the seven
# CLIs it is. Anything that would launch agents in turn refuses inside one.
# AGENTS.md is read by every agent, workers included, so without this a worker
# that decided to hand its task on would start another layer of workers, each
# free to do the same. A prompt can ask a free model not to; only this enforces
# it. Exit 6, so no caller can mistake it for run.sh's requeue (5) or failure (2).
refuse_if_worker() { # $1=what was attempted
  local d="${FA_DEPTH:-0}"
  [[ "$d" =~ ^[0-9]+$ && "$d" -ge 1 ]] || return 0
  printf '[fa] REFUSED: %s inside a worker (FA_DEPTH=%s).\n' "$1" "$d" >&2
  printf '[fa] fa launched you to do one task: do it here, directly. Nothing you start may launch agents.\n' >&2
  exit 6
}

# The system dependencies every entry point needs, and the SINGLE canonical list
# of harnesses the tool can drive. Both are sourced here so setup.sh, fa,
# buckets.sh and run.sh ask the same question and can never drift apart.
_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/deps.sh
. "${_LIB_DIR}/deps.sh"
# shellcheck source=lib/adapters.sh
. "${_LIB_DIR}/adapters.sh"
# shellcheck source=lib/herdr.sh
. "${_LIB_DIR}/herdr.sh"
unset _LIB_DIR

# ---------------------------------------------------- the coordinator's lane --
# The coordinator is the agent the director talks to, and while it talks it
# spends requests on its own wallet. A worker on that same wallet races it into
# one rate limit: the director's conversation starts failing exactly while a
# build runs - the normal case since --detach, when the coordinator keeps
# talking instead of waiting.
#
# coordinator_agent -> the adapter this fa process runs under (opencode, kilo,
# ...), or nothing: a plain terminal, cron, or an agent fa has no adapter for
# (claude, ...), which is on none of fa's lanes. Found by walking up the process
# tree to the first agent CLI: by process name, by the script an interpreter
# runs (copilot and pi are node scripts), or - for a name of 4+ characters - by
# a directory in its path (cursor-agent's real process is node .../cursor-agent/
# .../index.js). FA_COORDINATOR overrides it: a background job gets it at detach
# time, since once reparented its ancestry is gone, and "none" switches the
# reservation off. Linux /proc only; elsewhere nothing is detected or reserved.
coordinator_agent() {
  if [[ -n "${FA_COORDINATOR:-}" ]]; then
    [[ "$FA_COORDINATOR" == none ]] || printf '%s' "$FA_COORDINATOR"
    return 0
  fi
  local names=() owners=() ag b v i p="$PPID" comm a0 a1 stat
  for ag in "${FA_AGENTS[@]}"; do
    v="FA_${ag}_BINARY"; IFS=',' read -ra v <<<"${!v:-}"
    for b in "${v[@]}"; do names+=("$b"); owners+=("$ag"); done
  done
  for ((i = 0; i < 40 && p > 1; i++)); do
    [[ -r "/proc/$p/comm" ]] || return 0
    comm="$(< "/proc/$p/comm")"; a0=""; a1=""
    { IFS= read -r -d '' a0; IFS= read -r -d '' a1; } < "/proc/$p/cmdline" 2>/dev/null || true
    for ((b = 0; b < ${#names[@]}; b++)); do
      _proc_is "${names[$b]}" "$comm" "$a0" "$a1" && { printf '%s' "${owners[$b]}"; return 0; }
    done
    for b in "${FA_KNOWN_UNSUPPORTED[@]}"; do
      _proc_is "$b" "$comm" "$a0" "$a1" && return 0
    done
    stat="$(< "/proc/$p/stat")" || return 0
    stat="${stat##*) }"           # past "pid (comm) " - comm may contain spaces
    read -r _ p _ <<<"$stat"       # what is left starts: state ppid ...
  done
}

_proc_is() { # $1=binary $2=comm $3=argv0 $4=argv1 -> 0 if that process is it
  local b="$1"
  [[ "$2" == "$b" || "${3##*/}" == "$b" || "${4##*/}" == "$b" ]] && return 0
  [[ ${#b} -ge 4 && ( "$3" == */"$b"/* || "$4" == */"$b"/* ) ]]
}

# -> bucket ids held back from workers: every bucket the coordinator's agent can
# reach. Which one its TUI uses right now is that TUI's own setting, out of reach
# from here, so all of them - costing a lane when one agent reaches two wallets.
# Never every lane, though: when no other bucket has a free model, nothing is
# held back and the work shares the coordinator's - waiting for a lane that can
# never free up would help nobody.
coordinator_buckets() {
  local ag; ag="$(coordinator_agent)"
  [[ -n "$ag" && -f "$REGISTRY" ]] || return 0
  jq -r --arg a "$ag" '
    [ .buckets[] | select([.models[] | select(.free)] | length > 0) ] as $b
    | [ $b[] | select((.reachable_via // []) | index($a)) | .id ] as $mine
    | if ([ $b[] | select(.id | IN($mine[]) | not) ] | length) > 0
      then $mine[] else empty end' "$REGISTRY" 2>/dev/null || true
}

# The same, as a JSON array for jq programs (--argjson).
coordinator_buckets_json() { coordinator_buckets | jq -R . | jq -sc 'map(select(length > 0))'; }

# The project's read-only files: `readonly:` in .orch/config.yaml, globs over
# paths relative to the project, separated by spaces (`*` matches across
# directories, so tests/* covers everything below tests/). What no worker may
# change unless its task declares the file. One reader for fa run and orch.
project_readonly_globs() { # $1=project dir -> one glob per line
  local config="${1:-.}/.orch/config.yaml"
  [[ -f "$config" ]] || return 0
  grep -E '^readonly:' "$config" 2>/dev/null | head -1 | sed 's/^readonly:[[:space:]]*//' \
    | tr -s '[:space:]' '\n' | sed '/^#/,$d' | sed '/^$/d'
}

# The decision log: what holds for every task in a project, written by whoever
# coordinates it (by hand, or with `fa answer --all`) and put into every
# worker's prompt by run.sh --decisions. `decisions:` in .orch/config.yaml
# names it, relative to the project; .orch/decisions.md otherwise. Read from
# the project itself - not the copy a run builds in - so a decision made while
# a run is going reaches its next task.
decisions_path() { # $1=project dir -> the decision log's path (it may not exist)
  local config="${1:-.}/.orch/config.yaml" p=""
  [[ -f "$config" ]] && p="$(grep -E '^decisions:' "$config" 2>/dev/null | head -1     | sed 's/^decisions:[[:space:]]*//; s/[[:space:]]*#.*$//; s/[[:space:]]*$//' | tr -d "\"'")"
  p="${p:-.orch/decisions.md}"
  [[ "$p" == /* ]] || p="${1:-.}/${p}"
  printf '%s' "$p"
}

# A worker that would have to guess asks instead (run.sh --ask): it ends its
# reply with a line holding only ---QUESTION--- and its question after it. The
# question is what follows the LAST such line, up to a handoff block; markdown
# around the marker is tolerated, a reply that says it has no question is not
# a question, and a long one is cut at 2000 characters.
QUESTION_MARK='---QUESTION---'
question_of() { # stdin=a worker's reply -> its question, or nothing
  local q
  q="$(awk '
    /^[[:space:]>#*`_]*---QUESTION---/ {
      q = ""; on = 1
      sub(/^[[:space:]>#*`_]*---QUESTION---[[:space:]*`_:]*/, "")
      if ($0 != "") q = $0 "\n"
      next }
    on && /^[[:space:]>#*`_]*---(HANDOFF|RUN-META)---/ { on = 0; next }
    on { q = q $0 "\n" }
    END { printf "%s", q }' | sed '/^[[:space:]]*```/d; /^[[:space:]]*$/d' | head -c 2000)"
  # "None", "No questions.", "n/a": a worker that copied the format after
  # doing the work, not one asking.
  if grep -qiE '^[[:space:]*_]*(none|n/?a|nothing|no( open)? questions?)[[:space:]*_.!]*$' <<<"$q" \
     && [[ "$(grep -c . <<<"$q")" -le 1 ]]; then
    return 0
  fi
  printf '%s' "$q"
}

# What a task is told to read first ("read" in tasks.json): paths inside the
# project, which a worker opens itself instead of having them quoted into its
# prompt. Each one must be there when the task starts - in the directory the
# workers start from, or declared in "files" by a task it depends on, directly
# or through another (a folder counts when such a task writes inside it). A
# path that is neither is a spec error: caught here it costs nothing, caught by
# a worker it costs a lane and a guess. plan.sh rejects a plan with one, and
# orch.sh refuses to start a run with one. Prints one problem per line, nothing
# when every path is fine.
# Why a run in $1 cannot have its own copy of the project (orch.sh run_setup),
# or nothing when it can: a worktree needs git, a commit to branch from, and
# the project at the top of its repository - a worktree is a copy of the whole
# repository, and every path fa keeps is relative to the project.
in_place_reason() { # $1=project
  if [[ "${FA_IN_PLACE:-0}" == 1 ]]; then echo "FA_IN_PLACE=1"; return 0; fi
  git -C "$1" rev-parse --is-inside-work-tree >/dev/null 2>&1 \
    || { echo "the project is not a git repository"; return 0; }
  git -C "$1" rev-parse -q --verify HEAD >/dev/null 2>&1 \
    || { echo "the repository has no commit yet to branch from"; return 0; }
  [[ -z "$(git -C "$1" rev-parse --show-prefix 2>/dev/null)" ]] \
    || { echo "the project is a folder inside a larger repository"; return 0; }
  return 0
}

read_problems() { # $1=tasks.json $2=what the workers start from: a dir, or git:<repo> for its last commit $3=your working copy, when that is not it
  local file="$1" dir="$2" mine="${3:-}" id p written
  jq -r '.tasks[] | select(has("read"))
         | select((.read | type) != "array"
                  or any(.read[]; (type != "string") or (length == 0)))
         | "\(.id): \"read\" must be a list of paths"' "$file" 2>/dev/null
  while IFS=$'\t' read -r id p written; do
    [[ -z "$id" ]] && continue
    case "/${p}/" in
      //*|*/../*|/~*)
        printf '%s: read path %s must be relative to the project and inside it\n' "$id" "$p"
        continue ;;
    esac
    [[ "$written" == 1 ]] && continue
    if [[ "$dir" == git:* ]]; then
      git -C "${dir#git:}" cat-file -e "HEAD:${p}" 2>/dev/null && continue
    elif [[ -e "${dir}/${p}" ]]; then
      continue
    fi
    # A worker starts from the last commit: a file you have not committed is
    # yours alone, and the most likely reason a path is "not there".
    if [[ -n "$mine" && -e "${mine}/${p}" ]]; then
      printf '%s: read path %s is in your working directory but not committed - the workers start from the last commit, so commit it first\n' "$id" "$p"
      continue
    fi
    printf '%s: read path %s is not in the project, and no task it depends on writes it\n' "$id" "$p"
  done < <(jq -r '
    def norm: sub("^(\\./)+"; "") | sub("/+$"; "");
    (.tasks | map({key: .id, value: {deps: (.deps // []), files: ((.files // []) | map(norm))}})
            | from_entries) as $g
    | def ancestors($id):
        {seen: [], frontier: ($g[$id].deps // [])}
        | until(.frontier | length == 0;
            (.frontier - .seen) as $new
            | .seen += $new
            | .frontier = ([$new[] | ($g[.].deps // [])[]] | unique) - .seen)
        | .seen;
    .tasks[] | select((.read | type) == "array") | .id as $id
    | ([ancestors($id)[] | ($g[.].files // [])[]]) as $written
    | .read[] | select(type == "string" and length > 0) | norm as $p
    | [$id, $p,
       (if any($written[]; . == $p or startswith($p + "/")) then "1" else "0" end)]
    | @tsv' "$file" 2>/dev/null)
  return 0
}

now_epoch() { date +%s; }
iso_now()   { date -u +%Y-%m-%dT%H:%M:%SZ; }

# Wall clock in milliseconds, for timing an attempt. Not `date +%s%3N`: that is
# GNU-only. uutils coreutils (date on Ubuntu 26.04) ignores the 3 and prints all
# nine nanosecond digits, and BSD date has no %N at all - so every recorded
# duration came out a million times too large, or as noise. bash 5's
# EPOCHREALTIME is the same clock without a fork; its decimal mark follows the
# locale, hence the digit strip.
now_ms() {
  local us="${EPOCHREALTIME//[!0-9]/}"
  if [[ -n "$us" ]]; then printf '%s' "$(( us / 1000 ))"
  else printf '%s' "$(( $(date +%s) * 1000 ))"; fi
}

# Read-modify-write the registry atomically. Concurrent tasks share this file,
# so every mutation goes through here - a lost update would silently resurrect a
# bucket that another worker just put into cooldown.
# jq every registry write can use. with_since($was): a wallet's health keeps
# `since`, the moment its state last changed - stamped now when the state
# differs from $was (the health before this write), carried over when it does
# not - so "out since 26 November" can be said, not just "out".
REGISTRY_JQ_DEFS='def with_since($was):
  if (.state // "") != ($was.state // "") then . + {since: (now | todate)}
  elif ($was.since // null) != null then . + {since: $was.since}
  else . end;
'

registry_txn() { # $1=jq program; remaining args passed to jq
  local prog="$1"; shift
  mkdir -p "$STATE_DIR"
  ( flock -w 20 9 || { echo "registry lock timeout" >&2; exit 3; }
    [[ -f "$REGISTRY" ]] || die "no registry; run: bin/buckets.sh discover"
    jq "$@" "${REGISTRY_JQ_DEFS}${prog}" "$REGISTRY" > "${REGISTRY}.txn" \
      && mv "${REGISTRY}.txn" "$REGISTRY"
  ) 9>"$REGISTRY_LOCK"
}

# Is the registry worth trusting? Age is the WRONG question - health and rankings
# self-correct at runtime and never go stale, while a credential you added is
# invisible until rediscovery no matter how recent the file is.
#
# So compare FINGERPRINTS, not timestamps. mtime is unusable here: the nous OAuth
# token rotates hourly and kilo writes session rows on every invocation, so both
# config files look "changed" constantly. Fingerprints are immune - the nous one
# is the JWT subject claim, stable across rotation.
#
# Echoes: missing | stale:credentials | stale:new-agent | aged:<days> | current
REGISTRY_MAX_AGE_DAYS="${REGISTRY_MAX_AGE_DAYS:-14}"

registry_status() {
  [[ -f "$REGISTRY" ]] || { printf 'missing'; return; }

  # Compare against every credential the last pass EXAMINED, not against the
  # buckets it produced: a key that reached no free model yields no bucket, and
  # would otherwise look new forever. Older registries predate `identified` and
  # fall back to bucket keys.
  local live reg
  live="$("$(dirname "${BASH_SOURCE[0]}")/../buckets.sh" identify 2>/dev/null \
          | grep -oE 'bucket=[^ ]+' | sed 's/bucket=//' | sort -u)"
  reg="$(jq -r '(.identified // (.buckets|keys))[]' "$REGISTRY" 2>/dev/null | sort -u)"
  if [[ -n "$live" ]] && [[ -n "$(comm -23 <(printf '%s\n' "$live") <(printf '%s\n' "$reg"))" ]]; then
    printf 'stale:credentials'; return
  fi

  # An agent installed since the last discovery contributes no lane until refresh.
  # Only an agent that was never EXAMINED is a reason to refresh. One that was
  # examined and reached nothing (no key for it) is a known fact, not stale news.
  # Iterates the adapter list - a new harness must never be invisible here.
  local a seen
  seen="$(jq -r '(.examined_agents // [.buckets[].models[].routes[].agent])|unique[]' \
          "$REGISTRY" 2>/dev/null)"
  for a in "${FA_AGENTS[@]}"; do
    adapter_installed "$a" || continue
    printf '%s\n' "$seen" | grep -qx "$a" || { printf 'stale:new-agent'; return; }
  done

  local built age
  built="$(jq -r '.generated_at // empty' "$REGISTRY" 2>/dev/null)"
  if [[ -n "$built" ]]; then
    age=$(( ( $(date +%s) - $(date -d "$built" +%s 2>/dev/null || echo 0) ) / 86400 ))
    [[ "$age" -gt "$REGISTRY_MAX_AGE_DAYS" ]] && { printf 'aged:%s' "$age"; return; }
  fi
  printf 'current'
}

registry_age_days() {
  local built; built="$(jq -r '.generated_at // empty' "$REGISTRY" 2>/dev/null)"
  [[ -z "$built" ]] && { printf '?'; return; }
  printf '%s' $(( ( $(date +%s) - $(date -d "$built" +%s 2>/dev/null || echo 0) ) / 86400 ))
}

registry_read() { # $1=jq program; remaining args passed to jq
  local prog="$1"; shift
  [[ -f "$REGISTRY" ]] || die "no registry; run: bin/buckets.sh discover"
  jq -r "$@" "$prog" "$REGISTRY"
}

# Read-modify-write an arbitrary JSON file atomically - NOT the registry, an
# AGENT'S OWN credential file (opencode's auth.json, pi's auth.json, kilo's
# kilo.jsonc). Used by the optional <agent>_provision_key adapter functions so
# `setup.sh` can add a key non-interactively instead of requiring each agent's
# own interactive login flow.
#
# Refuses rather than clobbers when the target exists and is not plain JSON -
# kilo.jsonc in particular may carry comments a jq merge would silently drop.
# A failed merge leaves the real file untouched: the seed for a missing file is
# a throwaway temp, never the target itself, so nothing is written until the
# atomic `mv` at the end.
json_merge_file() { # $1=file $2=jq filter; remaining args -> jq (e.g. --arg k v)
  local file="$1" filter="$2"; shift 2
  mkdir -p "$(dirname "$file")"
  local seed
  if [[ -f "$file" ]]; then
    jq -e . "$file" >/dev/null 2>&1 || {
      log "refusing to touch $file - not plain JSON (comments?); add the key by hand"
      return 1
    }
    seed="$file"
  else
    seed="$(mktemp)"; printf '{}' > "$seed"
  fi
  local rc=0
  jq "$@" "$filter" "$seed" > "${file}.tmp" && mv "${file}.tmp" "$file" && chmod 600 "$file" || rc=$?
  if [[ "$seed" != "$file" ]]; then rm -f "$seed"; fi
  return $rc
}
