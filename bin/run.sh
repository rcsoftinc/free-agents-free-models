#!/usr/bin/env bash
set -euo pipefail

# run.sh - THE dispatch engine. One task in, one result out, never blocked by a
# single rate limit.
#
# It walks a ranked chain of (bucket, model, agent) candidates until one answers.
# Everything the project needs from a fallback engine lives here, so there is one
# implementation and one learning store rather than three.
#
#   usage: run.sh [options] "prompt"
#          run.sh [options] -            # prompt on stdin
#
#   -c, --category NAME   coding | reasoning | research | general | fast
#   -w, --workdir DIR     run the agent in DIR (default: cwd)
#   -b, --bucket ID       pin to one bucket (used by the scheduler to hold a lane)
#   -x, --exclude ID      skip a bucket (repeatable)
#       --allow-metered   force-include metered wallets (copilot, cursor, agy).
#                         They spend a small ALLOWANCE (agy's is weekly, the
#                         others monthly) - GitHub reports overage_permitted:false,
#                         so copilot stops rather than bills. Default
#                         (FA_METERED=auto) is to include them
#                         only when a token was detected and credits remain.
#                         When included they are tried LAST.
#       --no-metered      force-exclude metered wallets (FA_METERED=0)
#       --max-attempts N  default 6
#       --timeout SEC     per-attempt timeout (default 300)
#   --dry-run         print the candidate chain and exit
#       --validate        after build, run syntax check on changed files
#                          (Level 1 validation: node --check, python3 -m py_compile,
#                          shellcheck, etc. Fails fast on syntax errors.)
#       --validate-all    after build, run full validation (syntax + tests + lint)
#       --verify CMD      the task's own definition of done: a shell command run
#                         in the workdir once the agent reports success - a
#                         scoped test run, a build, a type check. Only exit 0
#                         counts. On failure the SAME agent, on the SAME lane,
#                         gets the task again with the command's output.
#                         (FA_VERIFY_TIMEOUT: seconds per run, default 600)
#       --validate-rounds N  checks before giving up, with a fix round between
#                            each - shared by --validate and --verify (default 3)
#       --readonly GLOB   files the worker must not change (repeatable; `*`
#                         matches across directories). Any change to them is
#                         put back after every agent call, BEFORE any check
#                         runs - so a worker cannot pass its verify by editing
#                         the tests. fa run adds the project's own list
#                         (`readonly:` in .orch/config.yaml).
#       --writable FILE   exempt FILE from --readonly (repeatable): a file this
#                         task is meant to write, e.g. a test it was asked for
#       --decisions FILE  the project's decision log, put into the prompt -
#                         every attempt and fix round - when FILE has anything
#                         in it (orch.sh and fa run pass .orch/decisions.md)
#       --ask             the worker may ask instead of guessing: a reply
#                         ending in a ---QUESTION--- line and a question is not
#                         taken as work - no check runs and the lane is not
#                         marked down - and run.sh exits 7 with the question
#                         in RUN-META. fa dispatch and fa run pass it.
#
# Exit: 0 ok | 1 the work did not pass --validate/--verify after its fix rounds
#       2 all candidates exhausted | 3 setup error | 4 network down
#       5 no lane available right now (every candidate wallet is in use) - the
#         caller should REQUEUE, not fail: nothing was tried and nothing is broken
#       6 refused: called from inside a worker (FA_DEPTH, see common.sh)
#       7 the worker asked a question instead of doing the task (--ask)
#
# stdout is the agent's output. A machine-readable footer goes to stderr:
#   ---RUN-META--- {"bucket":...,"model":...,"agent":...,"attempts":N,"ms":M,"lane_ms":L,"state":"ok"}
#   ms is the last agent call; lane_ms the whole span the lane was held for
#   that attempt, its checks and fix rounds included.

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG_TAG=run
# shellcheck source=lib/common.sh
. "${HERE}/lib/common.sh"
# shellcheck source=lib/classify.sh
. "${HERE}/lib/classify.sh"
# shellcheck source=lib/findings.sh
. "${HERE}/lib/findings.sh"

CATEGORY="general"
WORKDIR="$(pwd)"
PIN_BUCKET=""
EXCLUDES=()
MAX_ATTEMPTS="${MAX_ATTEMPTS:-6}"
# Evidence fades. Every count the ranking reads (.stats, .cat_stats,
# .agent_stats) is halved every FA_HALF_LIFE_DAYS from its date, both when a
# record is written and when it is read, so a model is judged on recent form:
# free models change under the same name, and a demotion from months ago
# should heal to a cold start, not last forever. A decay, never a reset; 0
# turns it off (lifetime totals).
HALF_LIFE_DAYS="${FA_HALF_LIFE_DAYS:-30}"
ATTEMPT_TIMEOUT="${ATTEMPT_TIMEOUT:-300}"
DRY_RUN=0
VALIDATE=0
VALIDATE_ALL=0
VALIDATE_ROUNDS="${FA_VALIDATE_ROUNDS:-3}"
VERIFY_CMD=""
VERIFY_TIMEOUT="${FA_VERIFY_TIMEOUT:-600}"
READONLY=()
WRITABLE=()
PROT_SNAP=""
PROTECTED_RESTORED=()
PROMPT=""
DECISIONS=""
ASK=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    -c|--category) CATEGORY="$2"; shift 2 ;;
    -w|--workdir)  WORKDIR="$2"; shift 2 ;;
    -b|--bucket)   PIN_BUCKET="$2"; shift 2 ;;
    -x|--exclude)  EXCLUDES+=("$2"); shift 2 ;;
    --max-attempts) MAX_ATTEMPTS="$2"; shift 2 ;;
    --timeout)     ATTEMPT_TIMEOUT="$2"; shift 2 ;;
    --dry-run)     DRY_RUN=1; shift ;;
    --validate)    VALIDATE=1; shift ;;
    --validate-all) VALIDATE=1; VALIDATE_ALL=1; shift ;;
    --validate-rounds) VALIDATE_ROUNDS="$2"; shift 2 ;;
    --verify)      VERIFY_CMD="$2"; shift 2 ;;
    --readonly)    READONLY+=("$2"); shift 2 ;;
    --writable)    WRITABLE+=("$2"); shift 2 ;;
    --decisions)   DECISIONS="$2"; shift 2 ;;
    --ask)         ASK=1; shift ;;
    --allow-metered) export FA_ALLOW_METERED=1; shift ;;
    --no-metered)    export FA_METERED=0; shift ;;
    # The whole header comment, not a fixed line range - a range here had
    # already stopped short of the exit codes.
    -h|--help)     awk 'NR>=4 && /^#/{sub(/^# ?/,""); print; next} NR>=4{exit}' "$0"; exit 0 ;;
    -)             PROMPT="$(cat)"; shift ;;
    -*)            die "unknown option: $1" ;;
    *)             PROMPT="$1"; shift ;;
  esac
done

# A worker never dispatches (common.sh). --dry-run only reads the chain, which
# `fa rank` relies on, so it stays allowed.
[[ $DRY_RUN -eq 1 ]] || refuse_if_worker "fa run"

# The coordinator's own wallet is not a worker's (common.sh) - unless pinned
# with -b, which is an explicit choice. Kept apart from EXCLUDES so the reason
# reported for it is its own.
RESERVED=()
[[ -n "$PIN_BUCKET" ]] || mapfile -t RESERVED < <(coordinator_buckets)

# Flags contain WHERE the agent starts, but nothing stops a model from writing
# to an absolute path of its own choosing - observed: kilo, given --dir, wrote to
# "/gamma.txt". Stating the contract in the prompt is the cheap half of the fix;
# the other half is the caller VERIFYING the work landed (see bin/orch.sh).
workdir_preamble() {
  printf 'Your working directory is %s\nCreate and edit files only inside it, using paths relative to it. Do not use absolute paths.\n\n' "$1"
}

# Inform the agent it's in an isolated worktree (used by orch.sh --isolate)
isolation_preamble() {
  printf 'You are working in an ISOLATED GIT WORKTREE.\nThis is a separate copy of the repository for your task ONLY.\nYour changes will be merged back when you complete successfully.\n'
  printf 'Do NOT attempt to push, pull, or interact with remote repositories.\n'
  printf 'Focus ONLY on the task you were given.\n\n'
}

# Every agent launched from here is a worker, and AGENTS.md - which it reads too -
# is written for the coordinator. Say so first; refuse_if_worker enforces it
# whether or not the model listens. Worded so a planning task (plan.sh comes
# through here too) is not told to stop planning - only to stop handing work on.
# It names no tools on purpose: a real worker that was given their names spent
# its first turns listing .orch/ and running ps before it answered.
worker_preamble() {
  printf 'You were launched by the coordinator to do this one task yourself, here, directly. Do not hand it to other agents.\n'
}

# The decision log, ahead of the task, in every prompt a worker gets - the
# first call and each fix round alike. Pasted, not pointed at: it is short,
# binding, and the worker's copy of the project may be older than it.
decisions_preamble() {
  [[ -n "$DECISIONS" && -s "$DECISIONS" ]] || return 0
  printf '=== DECISIONS ===\n'
  printf 'These hold for every task in this project; they were made by whoever coordinates it. Follow them.'
  if [[ $ASK -eq 1 ]]; then printf ' If the task below cannot be done without breaking one, do not break it: ask (see the end).\n\n'
  else printf ' If the task below conflicts with one, follow the decision and say so in your reply.\n\n'; fi
  cat "$DECISIONS"
  printf '\n=== END OF DECISIONS ==='
}


# The question channel (--ask). No line of it starts with the marker, so a
# reply that echoes the prompt is not read as a question.
ask_preamble() {
  [[ $ASK -eq 1 ]] || return 0
  printf '\n\n=== IF YOU WOULD HAVE TO GUESS ===\n'
  printf '%s\n' "If this task cannot be done without a decision that is not yours to make - it can be read two ways that give different results, it contradicts the code or a decision you were given, or it needs something you do not have - do not guess, and do not do part of it."
  printf '%s\n' "Change nothing, and end your reply with a line that says only ${QUESTION_MARK}, then your question on the lines after it: what has to be decided, the options you see, and the one you would choose."
  printf '%s\n' "Ask only instead of doing the task, never after doing it: a reply that asks is not taken as work, and what it changed is put aside. A choice any careful developer would make is not a question - make it, and say in your reply which one you made."
  printf '==================================\n'
}

# Exit report: remind the agent what to report before ending
exit_report_preamble() {
  printf '\n\n=== EXIT REPORT REQUIRED ===\n'
  printf 'Before ending your session, you MUST report:\n'
  printf '%s\n' '- Files changed: list every file you created or edited'
  printf '%s\n' '- Verification status: did tests/build/lint pass? what was the result?'
  printf '%s\n' '- Remaining work: what is left to do (if anything)'
  printf 'No silent exits.\n'
  printf '============================\n\n'
}

# A rough token estimate from character count. Deliberately crude: every runtime
# tokenises differently and most will not tell us in advance, so an approximation
# that is always available beats an exact figure that is usually missing.
# ~4 chars/token is the standard rule of thumb for English + code.
est_tokens() { local n=${#1}; printf '%s' "$(( (n + 3) / 4 ))"; }

# Oversized prompts are the usual upstream cause of context_overflow and of
# free-model calls that are mysteriously slow or wrong. One observed call in this
# project's own history sent ~31,875 input tokens without anyone noticing.
BLOAT_WARN_TOKENS="${BLOAT_WARN_TOKENS:-8000}"

# Read once, with the blank line after it kept: $(...) strips trailing
# newlines, which ran the log's last line into the task.
DECISIONS_TEXT="$(decisions_preamble)"
[[ -n "$DECISIONS_TEXT" ]] && DECISIONS_TEXT+=$'\n\n'

have jq    || die "jq is required"
have flock || die "flock is required"
[[ $DRY_RUN -eq 1 || -n "$PROMPT" ]] || die "no prompt given"
[[ -d "$WORKDIR" ]] || die "workdir does not exist: $WORKDIR"

# The adapters apply each harness's own containment flag when they see a workdir.
export FA_WORKDIR="$WORKDIR"

LEASE_DIR="${STATE_DIR}/leases"
mkdir -p "$LEASE_DIR"

# ---------------------------------------------------------------- candidates --
# Ordering rules, in priority order:
#   1. skip buckets in cooldown (the breaker) and explicit excludes
#   2. prefer the least-recently-used bucket, so load spreads across wallets
#      instead of draining the best one first
#   3. within a bucket, prefer models with the best observed record - as it
#      stands today: counts fade with a half-life (HALF_LIFE_DAYS), so old
#      evidence weighs less than fresh, and a model demoted long ago is back
#      to a cold start rather than last forever
#
# Only free models are ever offered. A model whose own cooldown has not expired
# is skipped, which is how a hang demotes one endpoint without touching its wallet.
candidates() {
  local now; now="$(now_epoch)"
  local ex_json; ex_json="$(printf '%s\n' "${EXCLUDES[@]:-}" "${RESERVED[@]:-}" | jq -R . | jq -sc 'map(select(length>0))')"
  local metered_include; metered_include="$(metered_include_pred)"

  # Build agent capabilities JSON for dispatch filtering
  local acaps="{"
  local first=1
  for agent in "${FA_AGENTS[@]}"; do
    [ $first -eq 0 ] && acaps+=","
    acaps+="\"${agent}\":\"$(adapter_caps "$agent")\""
    first=0
  done
  acaps+="}"

  # Required capabilities for this task category
  local req_cap="$(category_caps "$CATEGORY")"

  registry_read '
    def beta_post(ok; fail; k; p0): (ok + k*p0) / (ok + fail + k);
    # A stats object as it stands now: ok/fail halved for every half-life
    # since its date. Undated (from before dates were kept) is taken at face
    # value until it is next written. Never inflates: a date in the future
    # counts as now.
    def faded(s): ((s // {}) | . + {ok: (.ok // 0), fail: (.fail // 0)}
                   | if (.at // null) == null or ($hl|tonumber) <= 0 then .
                     else pow(0.5; ([(($now|tonumber) - .at), 0] | max) / (($hl|tonumber) * 86400)) as $d
                        | .ok *= $d | .fail *= $d end);
    (.agent_stats // {}) as $astats
    | [ .buckets[]
      | select(($pin == "") or (.id == $pin))
      | select((.health.cooldown_until // 0) <= ($now|tonumber))
      | select( '"$(wallet_answered_pred)"' )
      | select((.id | IN($ex[])) | not)
      # A metered wallet spends a small allowance rather than an
      # unlimited free pool. In auto mode it appears only when a token was
      # detected and credits are not spent; it still sorts LAST (below) and is
      # marked, so it never crowds out genuinely free capacity.
      | select( '"$metered_include"' )
      | . as $b
      | .models[]
      | select(.free)
      # A model that cannot do the job at all - wrong modality, too little
      # context, a classifier rather than a generalist - is excluded before it
      # can waste a request. Records lacking the field (an older registry) are
      # kept, so an upgrade never silently empties a lane.
      | select(.suitable != false)
      | select((.cooldown_until // 0) <= ($now|tonumber))
      | . as $m
      # Every route this bucket can reach a model through, not just its
      # preferred_agent - a harness picked once at discover time (whichever
      # adapter happened to enumerate first) and never re-ranked since. The
      # capability select() right below is now the only gate on which agents
      # get offered; agent_stats (below) then ranks between them the same
      # way cat_stats already ranks between models.
      | $m.routes[] as $r
      # Filter by required capabilities for this category.
      # req_cap may be comma-separated ("web,research") — match if ANY required cap is present.
      | select($r.agent as $a | $acaps | has($a) and (.[$a] | split(",") | map(select(. as $c | $req_cap | split(",") | index($c))) | length > 0))
      | { bucket: $b.id,
          agent:  $r.agent,
          model:  $r.model_arg,
          provider: ($r.provider // ""),
          # Metered lanes sort AFTER every unmetered one, so an allowance is only
          # spent once the genuinely free capacity is busy or cold.
          metered: (if ($b.metered // false) then 1 else 0 end),
          bucket_last_used: ($b.health.last_used // 0),
          # Ranking is LEARNED from observed outcomes, per category. A model that
          # is good at coding is not automatically good at reasoning, and free
          # models vary wildly between the two. Evidence from THIS category counts
          # double; overall evidence still counts, so a model with no category
          # history is not stranded at the bottom forever.
          # Observed results dominate. The prior only decides the order of models
          # nothing is yet known about - which today is nearly all of them, since
          # a fresh registry has stats for none. Weights are set so ONE observed
          # success (+4) outranks the best possible prior: evidence beats opinion
          # the moment evidence exists.
          score: ( faded($m.cat_stats[$cat]) as $mc | faded($m.stats) as $mo
                   | 4 * ( $mc.ok - 2 * $mc.fail )
                   + 2 * ( $mo.ok - 2 * $mo.fail )
                   + (if $m.probe.state == "ok" then 5 else 0 end)
                   # The prior applies whenever THIS CATEGORY has no evidence
                   # yet - not only when the model has never been tried at
                   # all. Gating it on the models OVERALL stats too used to
                   # mean a model that succeeded once at, say, coding lost
                   # every bit of size/name/seed guidance for reasoning the
                   # moment that first success landed, even though reasoning
                   # was still completely untested. Clamping it below the
                   # value of one success is not enough on its own: the prior
                   # SPREAD between two models (+3 vs -3) can still offset an
                   # evidence gap. Gating it on "no evidence in THIS category"
                   # makes the rule exact - opinion orders what this category
                   # does not yet know, evidence orders everything else, and
                   # the two never compete. "No evidence" is less than one
                   # attempt of evidence AS IT STANDS: a record that has faded
                   # below that is a cold start again, prior included.
                   + ( (if ($mc.ok + $mc.fail) >= 1 then 0 else 1 end)
                     * ( [ [ (if   ($m.context // 0) >= 400000 then 2
                            elif ($m.context // 0) >= 200000 then 1
                            else 0 end)
                         + (if ($m.max_output // 0) >= 32000 then 1 else 0 end)
                         + (if ($m.upstream | test("ultra|405b|550b|large|max")) then 2
                            elif ($m.upstream | test("nano|mini|small|tiny|[0-9]b\\b")) then -2
                            else 0 end)
                         + (if ($m.router // false) then -1 else 0 end)
                           # Per-category seed opinion (data/model-seed.json,
                           # "tiers") wins when it names this category;
                           # otherwise the flat "tier"; otherwise neutral (1,
                           # contributes 0). The // operator only skips
                           # null/false, so an explicit tier 0 ("avoid") is
                           # never silently overridden by a fallback default.
                           + ((($m.seed_tiers // {})[$cat] // $m.seed_tier // 1) - 1),
                           3 ] | min, -3 ] | max ) )
                   # AGENT/HARNESS axis, additive and independent of the model
                   # score above: which of routes[] tends to actually get
                   # results, learned the same shape as model stats but keyed
                   # by agent instead of model. A Beta-mean, not raw counts,
                   # so a harness with 2 tries is not read as confidently as
                   # one with 200 - and hard-bounded to [-weight,+weight]
                   # (default [-3,3], one less than a single observed model-
                   # level category success) so this axis can rank BETWEEN
                   # equally-good models on different harnesses but can never
                   # by itself flip a real model-quality gap. At full cold
                   # start (no agent evidence anywhere) this is an EXACT
                   # algebraic no-op: beta_post reduces to the neutral prior
                   # p0=0.5 on both levels, giving cat_post=0.5 and
                   # 2*0.5-1=0, so every single-agent wallet (the overwhelming
                   # majority today) scores identically to before this axis
                   # existed.
                   + ( faded($astats[$r.agent].stats) as $as
                     | faded($astats[$r.agent].cat_stats[$cat]) as $ac
                     | $as.ok as $aok | $as.fail as $afail
                     | $ac.ok as $acok | $ac.fail as $acfail
                     | beta_post($aok; $afail; ($k0|tonumber); 0.5) as $overall_post
                     | beta_post($acok; $acfail; ($k1|tonumber); $overall_post) as $cat_post
                     | ($weight|tonumber) * (2*$cat_post - 1) ) ) }
    ]
    | sort_by(.metered, .bucket_last_used, -.score)
    | .[] | [.bucket, .agent, .model, .provider] | @tsv
  ' --arg pin "$PIN_BUCKET" --arg now "$now" --argjson ex "$ex_json" \
    --arg cat "$CATEGORY" --argjson acaps "$acaps" --arg req_cap "$req_cap" \
    --arg k0 "${FA_AGENT_PRIOR_K0:-2}" --arg k1 "${FA_AGENT_PRIOR_K1:-4}" \
    --arg weight "${FA_AGENT_WEIGHT:-3}" --arg hl "$HALF_LIFE_DAYS"
}

# Why something did NOT make candidates()'s chain, grouped and counted by
# reason. Surfaced only where a human or the coordinator is actually looking
# (the empty-chain guard, and --dry-run) - never on an ordinary successful
# run, which stays exactly as quiet as before. Every field read here
# (unsuitable_reason, health.state, cooldown_until) is already computed by
# discover()/record(); this adds no new signal, only visibility into signal
# that already existed. Deliberately does not replicate candidates()'s
# ranking SCORE - ranking only orders what already qualifies, it never
# excludes, so it has nothing to explain here.
explain_exclusions() {
  local now; now="$(now_epoch)"
  local ex_json; ex_json="$(printf '%s\n' "${EXCLUDES[@]:-}" | jq -R . | jq -sc 'map(select(length>0))')"
  local res_json; res_json="$(printf '%s\n' "${RESERVED[@]:-}" | jq -R . | jq -sc 'map(select(length>0))')"
  local metered_include; metered_include="$(metered_include_pred)"

  local acaps="{" first=1
  for agent in "${FA_AGENTS[@]}"; do
    [ $first -eq 0 ] && acaps+=","
    acaps+="\"${agent}\":\"$(adapter_caps "$agent")\""
    first=0
  done
  acaps+="}"
  local req_cap; req_cap="$(category_caps "$CATEGORY")"

  registry_read '
    [ .buckets[] as $b
      | ( if ($pin != "" and $b.id != $pin) then "pinned out by -b"
          elif ($b.id | IN($res[])) then "held back for the coordinator (\($coord)) - its own wallet"
          elif ($b.id | IN($ex[])) then "excluded via -x"
          elif ($b.health.state == "no_credits") then "bucket out of credits"
          elif ($b.health.state == "auth_error") then "bucket auth failing"
          elif ($b.health.state == "unresponsive") then "bucket did not answer its probe"
          elif ($b.health.state == "opt_in_required") then "bucket refused by a setting at its provider (fa lanes -v says which)"
          elif (($b.health.cooldown_until // 0) > ($now|tonumber)) then "bucket cooling down"
          elif (('"$metered_include"') | not) then "metered wallet excluded"
          elif ([$b.models[] | select(.free)] | length == 0) then "bucket has no free models"
          else null end ) as $why
      | if $why != null then
          [ { reason: $why, bucket: $b.id } ]
        else
          [ $b.models[] | select(.free) | . as $m
            | ( if ($m.suitable == false)
                then "model unsuitable: \($m.unsuitable_reason // "n/a")"
                elif (($m.cooldown_until // 0) > ($now|tonumber)) then "model cooling down"
                else null end ) as $mwhy
            | if $mwhy != null then
                { reason: $mwhy, bucket: $b.id }
              else
                ( $m.routes[] as $r
                  | ( $acaps | has($r.agent)
                      and (.[$r.agent] | split(",")
                           | map(select(. as $c | $req_cap | split(",") | index($c))) | length > 0)
                    ) as $cap_ok
                  | select($cap_ok | not)
                  | { reason: "\($r.agent) lacks capability for \($cat)", bucket: $b.id } )
              end
          ]
        end
      | .[]
    ]
    | group_by(.reason) | map({reason: .[0].reason, n: length})
    | sort_by(-.n) | .[] | "\(.n)\t\(.reason)"
  ' --arg pin "$PIN_BUCKET" --arg now "$now" --argjson ex "$ex_json" \
    --argjson res "$res_json" --arg coord "$(coordinator_agent)" \
    --arg cat "$CATEGORY" --argjson acaps "$acaps" --arg req_cap "$req_cap"
}

# ------------------------------------------------------------------- leasing --
# ONE LANE PER BUCKET. Several agents may be able to reach a wallet, but they all
# spend the same quota, so a second concurrent task there buys no throughput and
# only races the first into a 429. The lease is held on the BUCKET, never on the
# agent or the model.
lease_acquire() { # $1=bucket -> 0 if we hold it
  local f="${LEASE_DIR}/$(printf '%s' "$1" | tr '/:' '__').lock"
  exec {LEASE_FD}>"$f" || return 1
  flock -n "$LEASE_FD" || { exec {LEASE_FD}>&-; LEASE_FD=""; return 1; }
  return 0
}
lease_release() {
  [[ -n "${LEASE_FD:-}" ]] || return 0
  flock -u "$LEASE_FD" 2>/dev/null || true
  # NOTE: no redirection may be attached to this `exec`. With no command, exec
  # applies its redirections to THE SHELL - `exec {FD}>&- 2>/dev/null` silences
  # the script's own stderr for the rest of the run, swallowing every log line,
  # the RUN-META footer, and even set -x output.
  exec {LEASE_FD}>&-
  LEASE_FD=""
}
trap 'lease_release; [[ -z "$PROT_SNAP" ]] || rm -rf "$PROT_SNAP"' EXIT

# ------------------------------------------------------------------ invoking --
# A route is (agent, model, PROVIDER). hermes resolves a bare -m against its
# active provider only, so omitting --provider turns every model from another
# gateway into a 404 that looks exactly like a dead model.
# The invocation shape for each harness lives in the adapter list
# (bin/lib/adapters.sh) - the container flag, the timeout, the `--auto`/`--yolo`
# requirements are all per-adapter and all in one file per harness.
invoke() { # $1=agent $2=model $3=provider $4=prompt
  adapter_invoke "$@"
}

# -------------------------------------------------------------------- record --
# The single write path into the learning store. Nothing else writes outcomes,
# and nothing at all is written for local_network or context_overflow - per
# classify.sh's attribution table both are "neither/nobody": local_network is
# our own network dying, context_overflow is the CALLER's prompt being too
# big, and neither says anything about whether this model or wallet is good.
# NOTE on what counts as evidence: a bucket-level failure (rate limit, billing)
# says nothing about whether this model is good at this category, so it must not
# be scored against the model. Only ok / timeout / dead / provider_error do.
# Besides ok/fail, every scored attempt adds its lane time (lane_ms: the span
# the lease was held, checks and fix rounds included) as .ms to the same
# .stats, .cat_stats and .agent_stats entries. `fa profile` divides it by ok:
# on free lanes the scarce resource is lane time, so minutes per pass - the
# failed attempts' time included - is what separates two models with the same
# pass rate. Shown, not ranked on.
record() { # $1=bucket $2=model $3=agent $4=state $5=ms $6=lane_ms $7=output(optional)
  local bucket="$1" model="$2" agent="$3" state="$4" ms="$5" lane_ms="$6" out="${7:-}" cd_secs until_ts=0 hint
  [[ "$state" == "local_network" || "$state" == "context_overflow" ]] && return 0
  # Pass the failure count so a first, possibly transient failure gets a short
  # window and only a repeatedly-failing wallet earns the long one.
  local nfail
  nfail="$(registry_read --arg b "$bucket" '(.buckets[$b].health.consecutive_failures // 0) + 1' 2>/dev/null || echo 1)"
  cd_secs="$(cooldown_for "$state" "$nfail")"
  # A window the provider stated itself beats our guess in both directions:
  # retrying sooner burns an attempt, retrying later idles a usable lane.
  hint="$(retry_after_secs "$out")"
  if [[ -n "$hint" && "$hint" -gt 0 ]]; then
    log "  provider asked for $((hint/60))m - using that instead of ${cd_secs}s"
    cd_secs="$hint"
  fi
  [[ "$cd_secs" -gt 0 ]] && until_ts=$(( $(now_epoch) + cd_secs ))

  local bucket_fault=false reason=""
  is_bucket_fault "$state" && bucket_fault=true
  # What the wallet answered, in its own words, kept with its state so `fa
  # lanes -v` and doctor can say why it is out, not only that it is.
  [[ "$bucket_fault" == true ]] && reason="$(error_excerpt "$out" | redact)"

  registry_txn '
    # What was there fades first (halved per half-life since its date, lane
    # time with it, so min/ok stays a recent average), then this attempt is
    # added and the record dated today. Counts kept to four decimals.
    def fade: (if (.at // null) == null or ($hl|tonumber) <= 0 then .
               else pow(0.5; ([(($now|tonumber) - .at), 0] | max) / (($hl|tonumber) * 86400)) as $d
                  | .ok = ((.ok // 0) * $d) | .fail = ((.fail // 0) * $d) | .ms = ((.ms // 0) * $d) end);
    def tidy: (. * 10000 | round) / 10000;
    def tally: fade
               | (if $s == "ok" then .ok += 1 else .fail += 1 end)
               | .ok |= tidy | .fail |= tidy
               | .ms = (((.ms // 0) + ($lane|tonumber)) | round)
               | .at = ($now|tonumber);
    (.buckets[$b].health // {}) as $was
  | .buckets[$b].health.last_used = ($now|tonumber)
  | .buckets[$b].models |= map(
      if ([.routes[].model_arg] | index($m)) != null then
        # A bucket-level fault (rate limit/billing/auth) is a fact about the
        # WALLET, not this model - it must not clobber this models last probe
        # result any more than it may touch .stats/.cat_stats below.
        # Nor does "unverified": the model answered, and its work then failed
        # the check the task set - a ranking fact, not a liveness one.
        .probe = (if $fault or $s == "unverified" then .probe else {state:$s, at:$at, ms:($ms|tonumber)} end)
      | .stats = (if $fault then (.stats // {ok:0, fail:0})
                  else (.stats // {ok:0, fail:0}) | tally end)
      | .cat_stats = (if $fault then (.cat_stats // {})
                      else ((.cat_stats // {})
                            | .[$cat] = ((.[$cat] // {ok:0, fail:0}) | tally)) end)
      # A model cooldown parks one endpoint; it never touches the wallet.
      | .cooldown_until = (if ($fault|not) and $s != "ok" and ($until|tonumber) > 0
                           then ($until|tonumber) else (.cooldown_until // 0) end)
      else . end)
  | .buckets[$b].health |= (
      if $s == "ok" then
        {state:"ok", consecutive_failures:0, cooldown_until:0,
         last_used:($now|tonumber)}
      elif $fault then
        ((.consecutive_failures // 0) + 1) as $n
        | {state:$s, consecutive_failures:$n,
           # The breaker: one bad answer can be noise, a second from the same
           # wallet is the wallet. Tripping early is what turns "walk 20 models
           # to learn the account is limited" into two attempts.
           cooldown_until: (if $n >= ($trip|tonumber) then ($until|tonumber)
                            else (.cooldown_until // 0) end),
           last_used:($now|tonumber)}
          # What it said, for lanes -v and doctor to repeat: the line a
          # person acts on. A success replaces the object and drops it.
          + (if $reason != "" then {reason:$reason} else {} end)
      else . + {last_used:($now|tonumber)} end)
  | .buckets[$b].health |= with_since($was)
  # Learned per-agent/harness reliability, same shape and same fault-gating
  # as .stats/.cat_stats above (a bucket-level fault says nothing about
  # whether THIS harness is any good, any more than it says so about the
  # model) but keyed by agent and stored once at the registry root, not
  # per-bucket - see the agent_term inside candidates() for how it is read.
  | .agent_stats = (.agent_stats // {})
  | .agent_stats[$a] = ( (.agent_stats[$a] // {stats:{ok:0, fail:0}, cat_stats:{}})
      | if $fault then .
        else ( .stats |= tally
             | .cat_stats[$cat] = ((.cat_stats[$cat] // {ok:0, fail:0}) | tally)
             )
        end )
  ' --arg b "$bucket" --arg m "$model" --arg a "$agent" --arg s "$state" --arg ms "$ms" --arg lane "$lane_ms" \
    --arg hl "$HALF_LIFE_DAYS" \
    --arg at "$(iso_now)" --arg now "$(now_epoch)" --arg until "$until_ts" \
    --arg trip "${BREAKER_TRIP:-2}" --argjson fault "$bucket_fault" \
    --arg cat "$CATEGORY" --arg reason "$reason"
}

# ------------------------------------------------------------------ validate --
# Phase 1: syntax check only. No auto-fix loop, no tests, no lint.
# Fails fast — if syntax is broken, the task is marked failed immediately.
# Rationale: catch the most common agent error (unparseable code) before it
# reaches production.
# Defined here, ABOVE the main loop that calls it: a bash function must be
# defined (the statement executed) before anything calls it, and this used to
# sit after the main loop, so calling it would fail with "command not found"
# the moment the `local`-outside-function crash below it was fixed.
validate_build() {
  local out_file="$1"
  local workdir="${WORKDIR:-$(pwd)}"
  local errors_file
  errors_file="$(mktemp)"
  local errors=()

  # Find all JS/TS/Python/sh files in the workdir and check syntax
  while IFS= read -r -d '' file; do
    case "$file" in
      *.js|*.mjs|*.cjs)
        if ! node --check "$file" 2>/dev/null; then
          errors+=("$file: node --check failed")
        fi
        ;;
      *.py)
        if ! python3 -m py_compile "$file" 2>/dev/null; then
          errors+=("$file: python3 -m py_compile failed")
        fi
        ;;
      *.sh)
        if command -v shellcheck >/dev/null 2>&1; then
          if ! shellcheck "$file" 2>/dev/null; then
            errors+=("$file: shellcheck failed")
          fi
        fi
        ;;
    esac
  done < <(find "$workdir" -type f \( -name "*.js" -o -name "*.mjs" -o -name "*.cjs" -o -name "*.py" -o -name "*.sh" \) -print0 2>/dev/null)

  if [[ ${#errors[@]} -gt 0 ]]; then
    printf '%s\n' "${errors[@]}" > "$errors_file"
    log "validation FAILED:"
    for e in "${errors[@]}"; do
      log "  - $e"
    done
    # Emit validation failure marker to stderr so callers can parse it
    printf '%s %s\n' '---VALIDATION-FAILED---' \
      "$(jq -cn --argjson count "${#errors[@]}" --arg errors "$(printf '%s\n' "${errors[@]}")" \
        '{count:$count, errors:$errors}')" >&2
    # Return the errors file path via stdout for the caller
    printf '%s\n' "$errors_file"
    return 1
  fi

  rm -f "$errors_file"
  log "validation passed"
  return 0
}

# ------------------------------------------------------------------- verify --
# The task's own definition of done (--verify; a task's "verify" in tasks.json):
# a shell command run in the task's workdir once the agent reports success.
# Exit 0 is the only thing that counts - an agent saying "done" is not evidence,
# and with free models it is often not true.
run_verify() { # -> 0 passed; otherwise prints how it failed: exit code + tail
  local o rc=0 _FA_LIVE_TAG=check
  o="$( cd "$WORKDIR" && timeout_no_tty "$VERIFY_TIMEOUT" bash -c "$VERIFY_CMD" </dev/null 2>&1 )" || rc=$?
  [[ $rc -eq 0 ]] && return 0
  [[ $rc -eq 124 ]] && o+=$'\n'"(timed out after ${VERIFY_TIMEOUT}s)"
  printf 'exit %s\n%s\n' "$rc" "$(printf '%s\n' "$o" | tail -n "${FA_VERIFY_TAIL:-60}")"
  return 1
}

# ---------------------------------------------------------------- readonly --
# The files a worker must not change (--readonly): its tests, its CI config.
# Without this a worker could make its own verify pass by editing the check -
# and in its own worktree nothing noticed. Edits are put back, not argued with:
# the files are snapshotted before the first agent call and restored after
# every call, BEFORE any gate looks at the work, so verify always runs against
# the real tests. Restored from the snapshot, never from git: a director's own
# uncommitted change to a test must survive a worker's run.
protected_list() { # -> paths under WORKDIR matching READONLY, minus WRITABLE
  local f g w
  { if git -C "$WORKDIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
      git -C "$WORKDIR" ls-files --cached --others --exclude-standard
    else
      ( cd "$WORKDIR" && find . -type f -not -path './.git/*' -not -path './node_modules/*' ) \
        | sed 's|^\./||'
    fi; } | sort -u | while IFS= read -r f; do
      case "$f" in .orch/*|.free-agents/*) continue ;; esac
      for w in "${WRITABLE[@]}"; do
        if [[ "$f" == "$w" ]]; then continue 2; fi
      done
      # `if`, never `[[ ]] && ...`: a non-matching LAST file left the loop's
      # status at 1, and under set -e + pipefail that killed run.sh outright -
      # every run in a project with a readonly: list, until the full suite ran.
      for g in "${READONLY[@]}"; do
        # shellcheck disable=SC2053  # $g is a pattern on purpose
        if [[ "$f" == $g ]]; then printf '%s\n' "$f"; break; fi
      done
    done
    return 0
}

# Taken before the first agent call - and again after every verify run: the
# verify command is the director's own, and test runners write into test
# folders (a first Playwright baseline, a new Jest snapshot). Without the
# refresh the next restore would delete those as if a worker had made them.
protect_snapshot() {
  [[ ${#READONLY[@]} -gt 0 ]] || return 0
  [[ -z "$PROT_SNAP" ]] || rm -rf "$PROT_SNAP"
  PROT_SNAP="$(mktemp -d)"
  protected_list > "$PROT_SNAP/.list"
  local f
  while IFS= read -r f; do
    [[ -e "$WORKDIR/$f" ]] || continue
    mkdir -p "$PROT_SNAP/files/$(dirname "$f")"
    cp -p "$WORKDIR/$f" "$PROT_SNAP/files/$f"
  done < "$PROT_SNAP/.list"
}

protect_restore() { # $1=agent $2=model -> 0 if it had to put anything back
  [[ -n "$PROT_SNAP" ]] || return 1
  local f put=()
  while IFS= read -r f; do      # changed or deleted
    [[ -e "$PROT_SNAP/files/$f" ]] || continue
    if [[ ! -e "$WORKDIR/$f" ]] || ! cmp -s "$PROT_SNAP/files/$f" "$WORKDIR/$f"; then
      mkdir -p "$WORKDIR/$(dirname "$f")"
      cp -p "$PROT_SNAP/files/$f" "$WORKDIR/$f"; put+=("$f")
    fi
  done < "$PROT_SNAP/.list"
  while IFS= read -r f; do      # created where nothing may be created
    grep -qxF -- "$f" "$PROT_SNAP/.list" && continue
    rm -f "$WORKDIR/$f"; put+=("$f (new, removed)")
  done < <(protected_list)
  [[ ${#put[@]} -gt 0 ]] || return 1
  PROTECTED_RESTORED+=("${put[@]}")
  log "put back read-only files the worker changed: ${put[*]}"
  printf '%s %s\n' '---PROTECTED-RESTORED---' \
    "$(printf '%s\n' "${put[@]}" | jq -R . | jq -sc .)" >&2
  record_finding protected_edit \
    "a worker changed files its task may not touch - put back before any check ran" \
    "model=${2:-?} files=${put[*]}" "agent=${1:-?}" "model=${2:-?}" "task=${FA_TASK_ID:-}"
  return 0
}

# A fix round is a brand-new, cold agent session: it remembers nothing of the
# attempt it is fixing. So it gets everything again - the preambles, the whole
# original task - plus what failed and why. (It used to get only "VALIDATION
# FAILED. Fix these errors", with no task to fix, and a literal "\n".)
fix_prompt() { # $1=what failed $2=its output
  local p
  p="$(worker_preamble)"$'\n\n'"$(workdir_preamble "$WORKDIR")"$'\n\n'
  [[ "${FA_ISOLATE:-0}" == "1" ]] && p="$(isolation_preamble)"$'\n\n'"$p"
  p+="An earlier attempt at the task below did not pass ${1}:"$'\n\n'"${2}"$'\n\n'
  if [[ ${#PROTECTED_RESTORED[@]} -gt 0 ]]; then
    p+="Its changes to these files were undone - they are read-only for this task,"
    p+=" part of the check, not part of the work: $(printf '%s\n' "${PROTECTED_RESTORED[@]}" | sort -u | tr '\n' ' ')"$'\n\n'
  fi
  p+="Fix the work so that it passes. Do not weaken, skip or delete the checks or"
  p+=" tests to get there, unless the task itself says to change them."$'\n\n'
  p+="${DECISIONS_TEXT}The task:"$'\n'"${PROMPT}$(exit_report_preamble)"
  printf '%s' "$p"
}

# The gates a successful run must pass before it counts: --validate (syntax)
# and --verify (the task's own command), sharing one budget of checks with a
# fix round between each. Run while the caller still holds the lane's lease: a
# fix round is the same task on the same wallet, and releasing first - as this
# once did - let another task onto that wallet in the middle of a fix.
# Reads and updates the caller's $out, so the final output is what gets printed.
GATE_FAILED=""      # what failed last, when the gates gave up
GATE_ROUNDS=0       # fix rounds spent
run_gates() { # $1=agent $2=model $3=provider -> 0 passed, 1 gave up
  local agent="$1" model="$2" provider="$3" check=0 what fail ef
  GATE_ROUNDS=0
  while :; do
    check=$((check + 1)); what=""; fail=""
    if [[ $VALIDATE -eq 1 ]] && ! ef="$(validate_build "$out")"; then
      what="syntax validation"; fail="$(cat "$ef" 2>/dev/null)"; rm -f "$ef"
    elif [[ -n "$VERIFY_CMD" ]]; then
      if fail="$(run_verify)"; then log "verified: ${VERIFY_CMD}"
      else what="its verify command, \`${VERIFY_CMD}\`"; fi
      protect_snapshot
    fi
    [[ -z "$what" ]] && return 0
    if [[ $check -ge $VALIDATE_ROUNDS ]]; then
      GATE_FAILED="$what"
      if [[ "$what" == "syntax validation" ]]; then
        log "validation FAILED after ${VALIDATE_ROUNDS} round(s) - exhausted"
      else
        log "verify FAILED after ${VALIDATE_ROUNDS} round(s): ${VERIFY_CMD}"
        printf '%s %s\n' '---VERIFY-FAILED---' \
          "$(jq -cn --arg cmd "$VERIFY_CMD" --arg out "$fail" --argjson rounds "$GATE_ROUNDS" \
               '{cmd:$cmd, rounds:$rounds, tail:($out | split("\n") | .[-15:] | join("\n"))}')" >&2
      fi
      return 1
    fi
    GATE_ROUNDS=$((GATE_ROUNDS + 1))
    log "${what} failed - fix round ${GATE_ROUNDS}/$((VALIDATE_ROUNDS - 1)), same agent, same lane"
    out="$(invoke "$agent" "$model" "$provider" "$(fix_prompt "$what" "$fail")")" || true
    protect_restore "$agent" "$model" || true
  done
}

# ---------------------------------------------------------------------- main --
mapfile -t CHAIN < <(candidates)
# Everything else is cooling down, excluded or unsuitable right now: sharing the
# coordinator's lane beats failing a task its own wallet could have carried.
if [[ ${#RESERVED[@]} -gt 0 ]] && ! [[ ${#CHAIN[@]} -gt 0 && -n "${CHAIN[0]}" ]]; then
  log "only the coordinator's own lane ($(coordinator_agent)) can take this right now - sharing it"
  RESERVED=()
  mapfile -t CHAIN < <(candidates)
fi
[[ ${#CHAIN[@]} -gt 0 ]] && [[ -n "${CHAIN[0]}" ]] || {
  log "no candidates: every bucket is in cooldown, excluded, or has no free models"
  log "why:"
  while IFS=$'\t' read -r excl_n excl_reason; do
    [[ -z "$excl_n" ]] && continue
    log "  ${excl_n}x  ${excl_reason}"
  done < <(explain_exclusions 2>/dev/null)
  exit 2
}

if [[ $DRY_RUN -eq 1 ]]; then
  # DRY_RUN_LIMIT=0 shows the whole chain; the default keeps output readable
  # without hiding buckets, which once made `lanes` look inconsistent with it.
  lim="${DRY_RUN_LIMIT:-20}"
  if [[ "$lim" -eq 0 ]]; then printf '%s\n' "${CHAIN[@]}"
  else printf '%s\n' "${CHAIN[@]}" | head -n "$lim"; fi \
    | awk -F'\t' '{printf "%-28s %-9s %-46s %s\n", $1,$2,$3,$4}'
  echo "(${#CHAIN[@]} candidates)" >&2
  excl="$(explain_exclusions 2>/dev/null)"
  if [[ -n "$excl" ]]; then
    echo "excluded:" >&2
    while IFS=$'\t' read -r excl_n excl_reason; do
      printf '  %sx  %s\n' "$excl_n" "$excl_reason" >&2
    done <<<"$excl"
  fi
  exit 0
fi

protect_snapshot
attempt=0
# Buckets written off for the rest of this run: either another task holds the
# lane, or the wallet itself answered with a bucket-level fault. Both are facts
# about the WALLET, so every remaining candidate on it is dead weight - walking
# its other 20 models would just re-learn the same thing 20 times.
declare -A SKIP=()

for row in "${CHAIN[@]}"; do
  [[ $attempt -ge $MAX_ATTEMPTS ]] && break
  IFS=$'\t' read -r bucket agent model provider <<<"$row"
  [[ -z "$bucket" ]] && continue
  [[ -n "${SKIP[$bucket]:-}" ]] && continue

  # Someone else is already using this wallet - move to another lane rather than
  # queueing, which is the whole point of having several.
  lease_acquire "$bucket" || { log "lane busy: $bucket"; SKIP[$bucket]=busy; continue; }
  # Tell the orchestrator this task now holds a lane (orch.sh: unleased_running).
  if [[ -n "${FA_LEASED_SIGNAL:-}" ]]; then : > "$FA_LEASED_SIGNAL" 2>/dev/null || true; fi

  attempt=$((attempt+1))
  # Joined with explicit blank lines: $(...) strips each section's trailing
  # newlines, which ran them together ("...absolute paths.Reply with...").
  full_prompt="$(worker_preamble)"$'\n\n'"$(workdir_preamble "$WORKDIR")"$'\n\n'"${DECISIONS_TEXT}${PROMPT}$(ask_preamble)$(exit_report_preamble)"
  # If invoked with FA_ISOLATE=1, prepend isolation context
  if [[ "${FA_ISOLATE:-0}" == "1" ]]; then
    full_prompt="$(isolation_preamble)"$'\n\n'"$full_prompt"
  fi
  est="$(est_tokens "$full_prompt")"
  if [[ $attempt -eq 1 && "$est" -gt "$BLOAT_WARN_TOKENS" ]]; then
    log "prompt is large: ~${est} tokens (warn above ${BLOAT_WARN_TOKENS})."
    log "  a spec this size usually means a file listing leaked into it; workers"
    log "  are meant to receive a self-contained instruction, not context."
  fi
  t0=$(now_ms); rc=0
  out="$(invoke "$agent" "$model" "$provider" "$full_prompt")" || rc=$?
  t1=$(now_ms); ms=$((t1-t0))
  # Whatever came back, nothing read-only stays changed - not even for the
  # next candidate, which starts from this same workdir.
  protect_restore "$agent" "$model" || true
  IFS=$'\t' read -r state matched <<<"$(classify_ex "$rc" "$out")"
  # Nothing in the taxonomy recognised this. It is still handled as dead - the
  # safe default - but the text is kept, because a silent default is how every
  # classification bug in this project stayed hidden.
  if [[ "$matched" == "no" && "$state" != "ok" ]]; then
    record_finding unclassified \
      "provider output that no taxonomy rule matched" "$out" \
      "model=$model" "provider=$provider" "assigned=$state" "rc=$rc"
  fi

  # Our own network dying is not evidence about anyone's model. Confirm before
  # believing it, and never write it down.
  if [[ "$state" == "local_network" ]] || { [[ "$state" != "ok" ]] && ! network_up; }; then
    lease_release
    log "network appears down - not recording, and not blaming $model"
    network_up || { log "still offline; giving up without touching the store"; exit 4; }
    continue
  fi

  # It asked instead of doing the task. Not work, so no check runs on it; not
  # a failure, so nothing is recorded against the model or its wallet.
  if [[ "$state" == "ok" && $ASK -eq 1 ]]; then
    question="$(printf '%s' "$out" | question_of)"
    if [[ -n "$question" ]]; then
      lease_release
      log "the worker asked a question instead of doing the task (${agent}:${model}):"
      while IFS= read -r l; do log "  ${l}"; done <<<"$question"
      log "a reply that asks is not taken as work: no check ran on it"
      [[ "${FA_LIVE_SKIP_RESULT:-}" == 1 ]] || printf '%s\n' "$out"
      printf '%s %s\n' '---RUN-META---' \
        "$(jq -cn --arg b "$bucket" --arg m "$model" --arg a "$agent" --arg p "$provider" \
                --argjson n "$attempt" --argjson ms "$ms" --argjson est "${est:-0}" --arg q "$question" \
                '{bucket:$b, model:$m, agent:$a, provider:$p, attempts:$n, ms:$ms,
                  est_prompt_tokens:$est, state:"asked", question:$q}')" >&2
      exit 7
    fi
  fi

  if [[ "$state" == "ok" ]]; then
    # The gates (run_gates) run on the lease this attempt still holds, and what
    # gets recorded is the GATED outcome: a model whose work fails its task's
    # own check did not succeed at that task, whatever its agent reported - and
    # that is exactly the signal the per-category ranking exists for.
    final=ok
    if [[ $VALIDATE -eq 1 || -n "$VERIFY_CMD" ]]; then
      run_gates "$agent" "$model" "$provider" || final=unverified
    fi
    # What this attempt cost its lane: the lease was held through the checks
    # and their fix rounds, not only the first call - time no other task could
    # have the lane for, and the time `fa profile` counts per pass.
    lane_ms=$(( $(now_ms) - t0 ))
    record "$bucket" "$model" "$agent" "$final" "$ms" "$lane_ms" "$out"
    lease_release
    [[ "${FA_LIVE_SKIP_RESULT:-}" == 1 ]] || printf '%s\n' "$out"
    printf '%s %s\n' '---RUN-META---' \
      "$(jq -cn --arg b "$bucket" --arg m "$model" --arg a "$agent" \
              --arg p "$provider" --argjson n "$attempt" --argjson ms "$ms" --argjson lms "$lane_ms" \
              --argjson est "${est:-0}" --arg st "$final" --arg vc "$VERIFY_CMD" \
              --argjson fr "${GATE_ROUNDS:-0}" \
              --argjson pr "$(printf '%s\n' "${PROTECTED_RESTORED[@]}" | sort -u | jq -R . | jq -sc 'map(select(length > 0))')" \
              '{bucket:$b, model:$m, agent:$a, provider:$p, attempts:$n, ms:$ms, lane_ms:$lms,
                est_prompt_tokens:$est, state:$st, fix_rounds:$fr,
                verify:(if $vc == "" then null elif $st == "ok" then "passed" else "failed" end),
                protected_restored:$pr}')" >&2
    [[ "$final" == ok ]] && exit 0
    exit 1
  fi

  lane_ms=$(( $(now_ms) - t0 ))
  record "$bucket" "$model" "$agent" "$state" "$ms" "$lane_ms" "$out"
  lease_release

  log "$(printf 'attempt %d: %-26s %-8s %-40s -> %s' "$attempt" "$bucket" "$agent" "$model" "$state")"
  if is_bucket_fault "$state"; then
    SKIP[$bucket]="$state"
    log "  ${bucket} is at fault (${state}) - skipping its remaining models"
  fi
done

# Nothing was actually attempted and every skip was contention: this task is not
# failing, it is waiting for a lane. Distinguishing the two is what lets the
# scheduler requeue instead of burning the task's retry budget on a busy moment.
if [[ $attempt -eq 0 ]]; then
  all_busy=1
  for b in "${!SKIP[@]}"; do [[ "${SKIP[$b]}" == "busy" ]] || all_busy=0; done
  if [[ ${#SKIP[@]} -gt 0 && $all_busy -eq 1 ]]; then
    log "no lane available (all candidate wallets in use)"
    printf '%s %s\n' '---RUN-META---' \
      "$(jq -cn '{attempts:0, state:"no_lane"}')" >&2
    exit 5
  fi
fi

# Every healthy lane was tried and every one failed on this same task. A wallet
# fault would have moved us to the next lane and succeeded there; failing on all
# of them points at the task, not the credentials - usually a spec too big or too
# vague for a free model. That judgement is invisible in the journal, which
# records each attempt separately and never says "and none of them worked".
if [[ $attempt -gt 1 ]]; then
  record_finding all_lanes_failed \
    "every available lane failed on the same task" \
    "$(printf '%s' "$PROMPT" | head -c 300)" \
    "attempts=${attempt}" "prompt_tokens=${est:-?}" "category=${CATEGORY}" \
    "task=${FA_TASK_ID:-}"
fi

log "exhausted after ${attempt} attempt(s)"
printf '%s %s\n' '---RUN-META---' \
  "$(jq -cn --argjson n "$attempt" '{attempts:$n, state:"exhausted"}')" >&2
exit 2
