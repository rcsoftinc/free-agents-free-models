#!/usr/bin/env bash
set -euo pipefail

# buckets.sh - Credential-bucket registry for free-model orchestration.
#
# A BUCKET is one wallet: (provider, stable-credential-identity). It is the unit
# of rate limiting, and therefore the unit of scheduling. Several agents may be
# able to reach the same bucket; that is still ONE lane, and running two agents
# against it concurrently buys nothing while doubling rate-limit pressure.
#
# Bucket id is derived from the CREDENTIAL, never from the agent, so if the same
# key is later added to a second agent the two collapse into one bucket
# automatically and the scheduler stops treating them as independent.
#
# Identity is deliberately STABLE, not the raw secret:
#   api key   -> sha256(key)[:12]
#   oauth     -> sha256(subject-claim)[:12]   (tokens rotate hourly; subjects do not)
#   none      -> "anon"
#
# Produces: ${STATE_DIR}/buckets.json   (default ~/.local/state/free-agents)
#
# Subcommands:
#   identify           credential identities only, no network
#   discover           identities + model inventory (+ --probe to prove liveness)
#   probe              prove reachability for existing registry entries
#   show               human-readable summary
#
# Exit: 0 ok | 2 no live bucket | 3 environment/setup error

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG_TAG=buckets
# One taxonomy, one set of paths - shared with bin/run.sh so a classification
# can never drift between the prober and the dispatcher.
# shellcheck source=lib/common.sh
. "${HERE}/lib/common.sh"
# shellcheck source=lib/classify.sh
. "${HERE}/lib/classify.sh"
# shellcheck source=lib/findings.sh
# For redact: what a model answered is kept beside its probe result, and a
# provider can echo a key back.
. "${HERE}/lib/findings.sh"
# shellcheck source=lib/quota.sh
. "${HERE}/lib/quota.sh"

PROBE_TIMEOUT="${PROBE_TIMEOUT:-90}"
PROBE_PROMPT='reply with exactly: OK'

# Models that are reachable but pathological (hang instead of erroring, so they
# burn a full attempt timeout on every try). Kept out of the registry entirely.
# Observed to HANG rather than error, burning a full attempt timeout every time
# they are tried. A hang is the worst failure mode here because it costs the most
# and teaches the least, so these are kept out of the registry entirely.
# A model must be able to do the job before quality is even a question. These
# rules are about SUITABILITY, not skill, and they are answered entirely by
# metadata the provider already hands us - no leaderboard could supply them.
CONTEXT_FLOOR="${CONTEXT_FLOOR:-200000}"

# The `models --verbose` listings publish no modality, so a metadata-only check
# lets audio and image models through: google/lyria-* generates MUSIC and sat in
# the schedulable free set with a 1M context, which no context floor would catch.
# Matched on the family name, which is the only signal those listings give.
NONTEXT_FAMILIES="${NONTEXT_FAMILIES:-lyria|whisper|dall-?e|imagen|stable-?diffusion|flux|sora|veo|tts|音|voyage-(multimodal|code|[0-9])}"

# Seed of last resort for cold ordering. Optional, absent by default, and NEVER
# fetched at runtime: it is a place to park human or leaderboard opinion where it
# cannot break a run and is overridden the moment real results exist.
MODEL_SEED="${MODEL_SEED:-${_FA_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}/data/model-seed.json}"

# Hand-maintained ToS/evidence notes per provider (wallet), same spirit as
# MODEL_SEED above: optional, never fetched at runtime, matched case-
# insensitively against a bucket's provider/local_providers at discover time.
PROVIDER_NOTES="${PROVIDER_NOTES:-${_FA_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}/data/provider-notes.json}"

BLOCKLIST_DEFAULT="opencode/big-pickle opencode/mimo-v2.5-free opencode/hy3-free opencode/muse-spark-1.2-contributor-free"
BLOCKLIST="${BUCKETS_BLOCKLIST:-$BLOCKLIST_DEFAULT}"

TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TEMP_DIR}"' EXIT

have jq   || die "jq is required"
have curl || die "curl is required"

# ---------------------------------------------------------------- identities --
# Each line (\x1f-separated):
#   agent | local_provider | wallet_ns | identity_fp | source | extra_json
#
# local_provider is what the CLI calls it in `models --verbose` - the JOIN key.
# wallet_ns is what the credential actually talks to (an API host when known) -
# the BUCKET-ID namespace. They differ whenever a CLI names a provider after its
# protocol rather than its vendor: kilo calls OpenRouter "openai". Keeping them
# apart is what lets the same key in two agents collapse to one bucket even when
# each agent labels it differently.
#
# The harnesses are enumerated by the adapter list (bin/lib/adapters.sh); each
# adapter knows where its own credentials live and how to fingerprint them. The
# hardcoded `identities_<agent>` functions that used to live here are now the
# `<agent>_identify` functions in bin/lib/adapters/.

collect_identities() {
  local a
  for a in "${FA_AGENTS[@]}"; do
    ${a}_identify 2>/dev/null || true
  done
}

# ------------------------------------------------------------------- models --

blocked() {
  local m="$1" b
  for b in $BLOCKLIST; do [[ "$m" == "$b" ]] && return 0; done
  return 1
}

# opencode/kilo: `<cli> models --verbose` emits "id" then a JSON object.
models_from_verbose() { # $1=cli  -> provider<TAB>model_arg<TAB>upstream<TAB>free
  local cli="$1" raw
  raw="${TEMP_DIR}/${cli}.verbose"
  timeout_no_tty 120 "$cli" models --verbose >"$raw" 2>/dev/null || return 0
  awk '/^[^ {}]/ {if (id!="") {print id "\x1f" buf; buf=""} id=$0; next} {buf=buf $0}
       END {if (id!="") print id "\x1f" buf}' "$raw" \
  | while IFS=$'\x1f' read -r id json; do
      [[ -z "$id" ]] && continue
      blocked "$id" && continue
      local provider upstream free ctx maxout
      provider="$(printf '%s' "$json" | jq -r '.providerID // empty' 2>/dev/null)"
      upstream="$(printf '%s' "$json" | jq -r '.id // empty' 2>/dev/null)"
      free="$(printf '%s' "$json" | jq -r '
                if (.cost.input // 1) == 0 and (.cost.output // 1) == 0
                then "true" else "false" end' 2>/dev/null)"
      # Already in the JSON we parse; previously discarded. A model too small to
      # hold a real task, or that cannot emit a whole file, fails every time it
      # is drawn - and each draw costs a request on the resource that is scarce.
      ctx="$(printf '%s' "$json" | jq -r '.limit.context // 0' 2>/dev/null)"
      maxout="$(printf '%s' "$json" | jq -r '.limit.output // 0' 2>/dev/null)"
      [[ -z "$provider" || -z "$upstream" ]] && continue
      printf '%s\t%s\t%s\t%s\t%s\t%s\t\n' \
        "$provider" "$id" "$upstream" "${free:-false}" "${ctx:-0}" "${maxout:-0}"
    done
}

# ------------------------------------------------------------------- probing --

# Invoke one model through one harness. The adapter list owns the invocation
# shape (bin/lib/adapters.sh) - buckets.sh and run.sh share one dispatcher, so a
# harness added later needs no edit here.
# stdin is closed: these CLIs read stdin, and would otherwise drain the caller's
# loop input (a read-loop over probes would run exactly once).
# NOTE: exit codes are unreliable (hermes returns 0 on HTTP 404 and on billing
# refusal), so callers MUST classify on content, not on rc alone.
probe_one() { # $1=agent $2=model_arg $3=provider -> "state<TAB>ms<TAB>what it said"
  local agent="$1" model="$2" provider="${3:-}" out rc=0 t0 t1 state reason=""
  t0=$(now_ms)
  out="$(adapter_invoke "$agent" "$model" "$provider" "$PROBE_PROMPT")" || rc=$?
  t1=$(now_ms)
  state="$(classify "$rc" "$out")"
  # The provider's own line, for the person who has to act on it: kept beside
  # the state, printed by probe, repeated by `fa lanes -v` and doctor for a
  # wallet that is out. Nothing for an answer that was fine.
  [[ "$state" == "ok" ]] || reason="$(error_excerpt "$out" | redact)"
  printf '%s\t%s\t%s\n' "$state" "$((t1 - t0))" "$reason"
}

# ------------------------------------------------------------------ commands --

# Why identification came back empty. The two causes need different fixes, and
# the one that happened for real - cron running the daily refresh with a PATH
# that holds no agent CLI - is invisible unless it is named, PATH included.
no_identities_reason() {
  local found; found="$(adapters_installed | tr '\n' ' ')"
  if [[ -z "$found" ]]; then
    local bins="" a
    for a in "${FA_AGENTS[@]}"; do bins+="${bins:+ }$(adapter_binaries "$a")"; done
    printf 'no agent CLI found on PATH (looked for: %s; PATH=%s)' "$bins" "$PATH"
  else
    printf 'found %sbut no credential any of them can use' "$found"
  fi
}

cmd_identify() {
  local rows; rows="$(collect_identities)"
  [[ -z "$rows" ]] && die "$(no_identities_reason)"
  # Apply the SAME canonical-wallet rule discover uses, so what is printed here
  # is the bucket id that will actually exist. These drifted apart once already;
  # a listing that disagrees with the registry is worse than no listing.
  local canon; canon="$(printf '%s\n' "$rows" \
    | awk -F'\x1f' '$4 != "anon" { if (length($3) > length(best[$4])) best[$4]=$3 }
                     END { for (k in best) print k "\x1f" best[k] }')"
  printf '%s\n' "$rows" | while IFS=$'\x1f' read -r agent lp wallet ident source extra; do
    local w="$wallet"
    if [[ "$ident" != "anon" ]]; then
      local c; c="$(printf '%s\n' "$canon" | awk -F'\x1f' -v k="$ident" '$1==k{print $2}')"
      [[ -n "$c" ]] && w="$c"
    fi
    printf '%-9s %-12s bucket=%-30s source=%s\n' \
      "$agent" "$lp" "${w}:${ident}" "$source"
  done
}

cmd_discover() {
  # One identify pass, reused: it names both the credentials and the agents this
  # discovery actually looked at, which is what staleness is measured against.
  #
  # `|| true` belongs OUTSIDE the substitution. cmd_identify dies - exit, not
  # return - when it finds nothing, which ends the subshell before an inner
  # `|| true` can run; the failed assignment then killed discover under set -e,
  # with the only error message already sent to /dev/null. That is how the daily
  # cron refresh failed silently for weeks. Falling through reaches the check
  # below, which says why.
  local _ident; _ident="$(cmd_identify 2>/dev/null)" || true

  local do_probe=0
  [[ "${1:-}" == "--probe" ]] && do_probe=1

  mkdir -p "$STATE_DIR"
  local idfile="${TEMP_DIR}/ids.tsv" modfile="${TEMP_DIR}/models.tsv"
  collect_identities > "$idfile"
  [[ -s "$idfile" ]] || die "$(no_identities_reason)"

  : > "$modfile"
  # Every harness in the adapter list enumerates its own models (opencode and
  # kilo via `models --verbose`, hermes per gateway, copilot/cursor as a single
  # vendor-routed pseudo-model each). A harness added to the list needs no edit
  # here - `<agent>_models` already emits agent-prefixed rows.
  local a
  for a in "${FA_AGENTS[@]}"; do
    ${a}_models 2>/dev/null >> "$modfile" || true
  done
  log "identities: $(wc -l < "$idfile"), model rows: $(wc -l < "$modfile")"

  # Join models to buckets by (agent, provider). A model with no matching
  # credential is a PHANTOM ROUTE - advertised by the CLI but unreachable -
  # and is recorded as such rather than silently entering the schedulable set.
  # Under the registry lock from the read of the old registry ($prev) to the
  # write: a build recording an outcome in between (run.sh's registry_txn,
  # which takes the same lock) was lost when the daily refresh raced it. The
  # slow part - asking every harness for its models - happened above, outside.
  ( flock -w 20 9 || { echo "registry lock timeout" >&2; exit 3; }
  jq -Rn \
    --slurpfile prev "$( [[ -f "$REGISTRY" ]] && echo "$REGISTRY" || echo /dev/null )" \
    --rawfile ids "$idfile" --rawfile models "$modfile" '
    def tsv($s): $s | split("\n") | map(select(length>0) | split("\u001f"));
    # Learned counts are dated so they can fade (run.sh, FA_HALF_LIFE_DAYS).
    # A record from before dates were kept is dated by the discover that
    # carries it, once; from then on it fades like any other.
    def dated: if ((.ok // 0) + (.fail // 0)) > 0 and (.at // null) == null
               then . + {at: (now | floor)} else . end;

    (tsv($ids)  | map({agent:.[0], provider:.[1], wallet:.[2], ident:.[3],
                       source:.[4], extra:(.[5] // "{}" | fromjson)})) as $ids
  | ($models | split("\n") | map(select(length>0) | split("\t"))
      | map({agent:.[0], provider:.[1], model_arg:.[2],
             upstream:.[3], free:(.[4]=="true"),
             context:((.[5] // "0")|tonumber? // 0),
             max_output:((.[6] // "0")|tonumber? // 0),
             modality:(.[7] // "")})) as $models
  | ($ids | map({key:(.agent+"|"+.provider), value:.}) | from_entries) as $byap

  # CANONICAL WALLET NAME PER FINGERPRINT.
  # The same credential can be described differently by different agents:
  # the opencode auth.json calls it "openrouter" (no base URL to derive a host
  # from), while kilo reports the host "openrouter.ai". Identical fingerprints
  # would then land in different namespaces and NOT collapse - defeating the one
  # guarantee this design exists to provide, that a shared key is one lane.
  # So every fingerprint gets a single canonical name: the most specific one
  # seen (longest, which is the host form when a host is known).
  # "anon" is excluded - it means "no credential", and two unauthenticated
  # gateways are NOT the same wallet.
  # The context and modality of a model belong to the MODEL, not to whichever
  # wallet lists it. One source may publish them and another not: the kilo
  # verbose listing gives no context for its openai provider, while the same
  # model on the kilocode gateway reports 65K. Without pooling, the identical
  # model is filtered on one lane and schedulable on another.
  | ($models | group_by(.upstream)
      | map({ key: .[0].upstream,
              value: { context:    (map(.context)    | max),
                       max_output: (map(.max_output) | max),
                       modality:   (map(.modality) | map(select(. != "")) | first // "") } })
      | from_entries) as $meta

  | ($ids | group_by(.ident)
      | map({ key: .[0].ident,
              value: (if .[0].ident == "anon" then null
                      else (map(.wallet) | unique | sort_by(length) | last) end) })
      | from_entries) as $canon
  | ($prev[0].buckets // {}) as $old
  # A harness reliability signal is a property of the CLI, not of which wallet
  # holds the credential, so agent_stats lives at the registry ROOT,
  # sibling to buckets - one shared table, not one per bucket. Forward-
  # carried whole, same reasoning as the per-model stats/cat_stats above:
  # without this, every discover()/refresh() would silently zero it too.
  | ($prev[0].agent_stats // {}) as $old_agent_stats

  | ($models | map(select($byap[.agent+"|"+.provider] == null))) as $phantom
  | ($models | map(select($byap[.agent+"|"+.provider] != null))) as $real

  | ($real | group_by($byap[.agent+"|"+.provider]
                      | (($canon[.ident] // .wallet) + ":" + .ident))
      | map(
          ($byap[.[0].agent+"|"+.[0].provider]) as $id
        | ($canon[$id.ident] // $id.wallet) as $provider_name
        | ($provider_name + ":" + $id.ident) as $bid
        | ([.[].provider] | unique) as $local_provs
        # Hand-maintained ToS/evidence note (data/provider-notes.json), matched
        # case-insensitively: canonical provider name first, then any local
        # alias - first hit wins. Null when nothing matches, which costs
        # nothing, same as a model with no seed opinion.
        | ( $notes[$provider_name | ascii_downcase]
            // ( [ $local_provs[] | $notes[. | ascii_downcase] ]
                 | map(select(. != null)) | first )
            // null ) as $note
        | { key: $bid,
            value: {
              id: $bid,
              provider: $provider_name,
              local_providers: $local_provs,
              credential_fp: $id.ident,
              credential_sources: ([.[] | $byap[.agent+"|"+.provider].source] | unique),
              reachable_via: ([.[].agent] | unique),
              preferred_agent: ([.[].agent] | unique | .[0]),
              limits: ($id.extra.limits // {}),
              metered: ($id.extra.metered // false),
              meter: ($id.extra | del(.limits, .metered) | if length > 0 then . else null end),
              tos: ($note.tos // null),
              tos_evidence: ($note.evidence // null),
              tos_note: ($note.note // null),
              health: ($old[$bid].health //
                       {state:"unknown", consecutive_failures:0, cooldown_until:null}),
              models: ([ .[] | . as $m
                | (($old[$bid].models // [] | map(select(.upstream == $m.upstream)) | .[0]) // {}) as $prevm
                | {
                  upstream: $m.upstream,
                  free: $m.free,
                  context: (if $m.context > 0 then $m.context else ($meta[$m.upstream].context // 0) end),
                  max_output: (if $m.max_output > 0 then $m.max_output else ($meta[$m.upstream].max_output // 0) end),
                  modality: (if $m.modality != "" then $m.modality else ($meta[$m.upstream].modality // "") end),
                  # A vendor router works, but the model behind it changes per
                  # request - so it can never be ranked, only tolerated.
                  router: ($m.upstream | test("(^|/)auto(-beta)?$|^kilo-auto/|^openrouter/auto")),
                  seed_tier: ($seed[$m.upstream].tier // null),
                  # Optional per-category override (data/model-seed.json,
                  # "tiers": {"coding":3,...}) - wins over the flat seed_tier
                  # for whichever categories it names; categories it does not
                  # name fall back to seed_tier, same as a model with no
                  # per-category opinion at all.
                  seed_tiers: ($seed[$m.upstream].tiers // null),
                  # First rule that fires wins. Unknown context is KEPT.
                  suitable: (
                    ($meta[$m.upstream] // {}) as $x
                    | (if $m.modality != "" then $m.modality else ($x.modality // "") end) as $mod
                    | (if $m.context > 0 then $m.context else ($x.context // 0) end) as $ctx
                    | if ($mod != "" and ($mod | test("text") | not)) then false
                    elif ($m.upstream | test($nontext)) then false
                    elif ($m.upstream | test("content-safety|guard|moderation|embedding|^embed|rerank")) then false
                    elif ($ctx > 0 and $ctx < ($floor|tonumber)) then false
                    else true end),
                  unsuitable_reason: (
                    ($meta[$m.upstream] // {}) as $x
                    | (if $m.modality != "" then $m.modality else ($x.modality // "") end) as $mod
                    | (if $m.context > 0 then $m.context else ($x.context // 0) end) as $ctx
                    | if ($mod != "" and ($mod | test("text") | not)) then "non_text_output"
                    elif ($m.upstream | test($nontext)) then "non_text_output"
                    elif ($m.upstream | test("content-safety|guard|moderation|embedding|^embed|rerank")) then "not_a_generalist"
                    elif ($ctx > 0 and $ctx < ($floor|tonumber)) then "context_too_small"
                    else null end),
                  routes: [{agent:$m.agent, model_arg:$m.model_arg,
                            provider:$m.provider}],
                  # Every field below is LEARNED - carried forward from the
                  # previous registry by upstream id, exactly like .probe
                  # already was. Without this, every `fa discover`/`fa
                  # refresh` (the daily cron) silently zeroed all observed
                  # ranking evidence and any active model-level cooldown.
                  stats: (($prevm.stats // {ok:0, fail:0}) | dated),
                  cat_stats: (($prevm.cat_stats // {}) | map_values(dated)),
                  cooldown_until: ($prevm.cooldown_until // 0),
                  probe: ($prevm.probe // {state:"unprobed", at:null, ms:null})
                } ] | group_by(.upstream)
                    | map(.[0] + {routes: (map(.routes[0]) | unique)}) )
            } } ) | from_entries) as $buckets

  | { schema: 2,
      generated_at: (now | todate),
      context_floor: ($floor|tonumber),
      # Every credential this pass LOOKED at, including the ones that reached no
      # model and so produced no bucket. Without this a genuinely new key is
      # indistinguishable from a known-empty one, and staleness checks either
      # cry wolf forever or never fire at all.
      identified: $identified,
      # Every agent this pass INSPECTED - installed-but-unauthenticated included,
      # since "looked, found no key" is a finding, not an omission. An agent
      # missing from here has never been looked at, and only that warrants a
      # refresh; one present but on no route was looked at and reached nothing,
      # which refreshing will not change.
      examined_agents: $examined,
      buckets: $buckets,
      # Wallets an earlier pass found and this one did not: a sign-in that
      # expired, an agent that moved where it keeps it, a key removed. A wallet
      # that drops out of discovery is otherwise simply absent - nothing says a
      # lane was lost. Kept with the date it went missing until it comes back,
      # or for FA_GONE_DAYS (14) if it never does - a key removed on purpose
      # stops being reported then.
      gone: ( ($prev[0].gone // {}) as $was_gone
              | $was_gone
                + ( $old | with_entries(select(.key as $k | $buckets | has($k) | not))
                    | with_entries(.key as $k | .value |= {provider, agents: (.reachable_via // []),
                                  since: (now | todate),
                                  credential: (if ($identified | index($k)) != null
                                               then "found" else "missing" end)}) )
              | with_entries(select(.key as $k | $buckets | has($k) | not))
              | with_entries(select(((.value.since // "") | length) == 0
                  or (now - (.value.since | fromdateiso8601)) < (($gone_days|tonumber) * 86400))) ),
      agent_stats: ($old_agent_stats | map_values(
                      .stats |= ((. // {ok:0, fail:0}) | dated)
                    | .cat_stats |= ((. // {}) | map_values(dated)))),
      phantom_routes: ($phantom | map({agent, provider, model_arg})),
      counts: {
        buckets: ($buckets | length),
        free_models: ([$buckets[].models[] | select(.free)] | length),
        usable_models: ([$buckets[].models[] | select(.free and .suitable)] | length),
        phantom: ($phantom | length)
      } }
  ' --arg floor "$CONTEXT_FLOOR" --arg nontext "$NONTEXT_FAMILIES" --arg gone_days "${FA_GONE_DAYS:-14}" \
    --argjson identified "$(printf '%s\n' "$_ident" \
        | grep -oE 'bucket=[^ ]+' | sed 's/bucket=//' | sort -u | jq -R . | jq -sc . )" \
    --argjson examined "$( { printf '%s\n' "$_ident" | awk 'NF{print $1}'
        adapters_installed; } | sort -u | jq -R . | jq -sc . )" \
    --argjson seed "$( [[ -f "$MODEL_SEED" ]] \
        && jq -c 'with_entries(select(.key | startswith("_") | not))' "$MODEL_SEED" 2>/dev/null \
        || echo '{}' )" \
    --argjson notes "$( [[ -f "$PROVIDER_NOTES" ]] \
        && jq -c 'with_entries(select(.key | startswith("_") | not))
                  | with_entries(.key |= ascii_downcase)' "$PROVIDER_NOTES" 2>/dev/null \
        || echo '{}' )" \
    > "${REGISTRY}.tmp" || exit 3
  mv "${REGISTRY}.tmp" "$REGISTRY"
  ) 9>"$REGISTRY_LOCK" || die "failed to build registry"
  log "wrote ${REGISTRY}"

  [[ $do_probe -eq 1 ]] && cmd_probe
  return 0
}

# Prove liveness.
#   default        walk each bucket's free models until one answers (max
#                  $LIVENESS_TRIES). One bad model must not leave a good wallet
#                  looking dead, so a hang moves to the next candidate.
#   --all          probe every free model (slow; full refresh)
#   --bucket ID    restrict to one bucket
LIVENESS_TRIES="${LIVENESS_TRIES:-3}"

record_probe() { # $1=bucket $2=model_arg $3=state $4=ms $5=what it said (optional)
  local bid="$1" model="$2" state="$3" ms="$4" reason="${5:-}"
  # A local_network result is our fault, not the model's - never record it.
  [[ "$state" == "local_network" ]] && { log "  network fault - not recorded"; return; }
  # Read-modify-write under the registry lock (registry_txn), like run.sh's
  # record(): a probe and a build may touch the registry at the same moment.
  registry_txn '
    (.buckets[$b].health // {}) as $was
    | .buckets[$b].models |= map(
      if ([.routes[].model_arg] | index($u)) != null
      then .probe = ({state:$s, at:(now|todate), ms:$ms}
                     + (if $r != "" then {reason:$r} else {} end)) else . end)
    | .buckets[$b].health |=
        (if $s == "ok" then {state:"ok", consecutive_failures:0, cooldown_until:null}
         # Only bucket-attributable signals may condemn the whole wallet.
         # Keep this list in sync with is_bucket_fault() in lib/classify.sh -
         # jq cannot call it, so it is restated here. Anything not listed
         # (timeout, dead, provider_error) demotes the MODEL only. The wallet
         # keeps what the model said, for lanes -v and doctor to repeat; an
         # answer (above) drops it.
         elif ($s == "rate_limited" or $s == "no_credits" or $s == "auth_error"
               or $s == "opt_in_required")
         then ({state:$s, consecutive_failures:((.consecutive_failures//0)+1),
                cooldown_until:null}
               + (if $r != "" then {reason:$r} else {} end))
         # timeout/dead demote the MODEL; the bucket keeps its prior state.
         else . end)
    | .buckets[$b].health |= with_since($was)
  ' --arg b "$bid" --arg u "$model" --arg s "$state" --argjson ms "${ms:-0}" --arg r "$reason"
}

# Every model tried timed out or was dead, so nothing shows this wallet works.
# One such model blames only itself (record_probe); all of them is a fact about
# the wallet, which must not keep counting as a lane or get tasks. The next probe
# that answers restores it: `fa probe --bucket ID`, `fa refresh`, or the daily run.
# What the last of them said goes with it, for lanes -v and doctor to repeat; an
# older line is dropped when there is none, so nothing stale is repeated.
mark_unresponsive() { # $1=bucket $2=what the last model said (optional)
  log "$1: no model answered - not a lane until a probe does"
  registry_txn '(.buckets[$b].health // {}) as $was
                | .buckets[$b].health.state = "unresponsive"
                | if $r != "" then .buckets[$b].health.reason = $r
                  else del(.buckets[$b].health.reason) end
                | .buckets[$b].health |= with_since($was)' --arg b "$1" --arg r "${2:-}"
}

# Free models of a bucket, reachable through its preferred agent, best-known first.
candidates() { # $1=bucket_id
  jq -r --arg b "$1" '.buckets[$b] as $bk
    | $bk.models[] | select(.free)
    | . as $m
    | ($m.routes[] | select(.agent == $bk.preferred_agent)) as $r
    | [ (if $m.probe.state == "ok" then 0
         elif $m.probe.state == "unprobed" then 1
         elif $m.probe.state == "timeout" then 3
         else 2 end), $r.model_arg, ($r.provider // "") ] | @tsv' "$REGISTRY" \
    | sort -n | cut -f2,3
}

cmd_probe() {
  local all=0 only=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --all)    all=1; shift ;;
      --bucket) only="${2:-}"; shift 2 ;;
      *) die "probe: unknown option $1" ;;
    esac
  done
  [[ -f "$REGISTRY" ]] || die "no registry; run: $0 discover"

  local bids bid agent state ms reason last_said live=0 tried silent model
  bids="$(jq -r --arg o "$only" '.buckets | keys[] | select($o == "" or . == $o)' "$REGISTRY")"
  [[ -n "$bids" ]] || die "no such bucket: $only"

  for bid in $bids; do
    agent="$(jq -r --arg b "$bid" '.buckets[$b].preferred_agent' "$REGISTRY")"
    tried=0; silent=0; last_said=""
    while IFS=$'\t' read -r model provider; do
      [[ -z "$model" ]] && continue
      if [[ $all -eq 0 && $tried -ge $LIVENESS_TRIES ]]; then break; fi
      tried=$((tried+1))
      IFS=$'\t' read -r state ms reason < <(probe_one "$agent" "$model" "$provider")
      log "$(printf '%-26s %-8s %-46s %-14s %sms' "$bid" "$agent" "$model" "$state" "$ms")"
      # What it answered, in its own words: the line a person acts on.
      [[ -z "$reason" ]] || { log "    says: ${reason}"; last_said="$reason"; }
      record_probe "$bid" "$model" "$state" "$ms" "$reason"
      [[ "$state" == "timeout" || "$state" == "dead" ]] && silent=$((silent+1))
      if [[ "$state" == "ok" ]]; then
        live=1
        [[ $all -eq 0 ]] && break   # wallet proven; stop spending quota on it
      fi
      # A limited/refused wallet fails identically on every model - stop early.
      # Not opt_in_required: that refusal spends nothing, and a free model the
      # setting does not cover, if the wallet has one, proves the wallet (its
      # answer puts health back to ok, record_probe).
      if [[ $all -eq 0 && ( "$state" == "no_credits" || "$state" == "auth_error" \
                         || "$state" == "rate_limited" ) ]]; then
        log "  bucket-level failure - skipping remaining models"
        break
      fi
    done < <(candidates "$bid")
    if [[ $tried -gt 0 && $silent -eq $tried ]]; then mark_unresponsive "$bid" "$last_said"; fi
  done

  [[ $live -eq 1 ]] || { log "no bucket answered"; return 2; }
  return 0
}

# Cheap, offline answer to "how many independent lanes do I have right now?"
# The coordinator consults this BEFORE deciding to fan out, so it must never
# touch the network - it reads recorded health only.
# A bucket that is a lane right now, as a jq expression on `$b` with `$now`
# bound: the one definition `lanes`, `lanes -v` and `lanes --report` share.
# Single-quoted jq with the metered predicate injected as text and the
# timestamp passed properly via --arg + ($now|tonumber), the same pattern
# run.sh and orch.sh already use. A prior version JSON-encoded $now with
# `jq -R @json` and spliced the result directly, which produces a JSON
# STRING ("1789877241"), not a number - jq orders every number before
# every string, so `.cooldown_until <= "<string>"` was true unconditionally,
# regardless of how far in the future the cooldown actually was.
live_pred() {
  printf '%s' '( ( $b | '"$(metered_include_pred)"' ) and ( $b | '"$(wallet_answered_pred)"' )
        and (($b.health.cooldown_until // 0) <= ($now|tonumber))
        and $b.health.state != "no_credits" and $b.health.state != "auth_error"
        and ([$b.models[] | select(.free)
                 | select((.cooldown_until // 0) <= ($now|tonumber))] | length > 0) )'
}

# Wallets that need a person, one per line as "<id><TAB><what to say>": out
# until someone acts (a refused sign-in, a spent allowance, no answer, a
# provider setting) or gone (discovery no longer finds the credential). A rate
# limit is not here: it cools down and comes back on its own. What it says is
# the line to act on, with the date it went out, so a lane that died a month
# ago does not read like one that blinked this morning. doctor, the refresh and
# `fa jobs --news` print these; this is their one wording.
lanes_trouble() {
  [[ -f "$REGISTRY" ]] || return 0
  registry_read '
    def day: if . == null or . == "" then "" else .[0:10] end;
    def since($s): if ($s | day) == "" then "" else " since \($s | day)" end;
    def said($r): if ($r // "") == "" then ""
                  else " It says: \($r)" + (if ($r | test("[.!?]$")) then "" else "." end) end;
    (.buckets[] | . as $b | $b.health as $h | ($b.preferred_agent // "its agent") as $a
      | ($h.state // "") as $st
      | select($st | IN("auth_error", "no_credits", "unresponsive", "opt_in_required"))
      | "\($b.id)\t\($b.id) (\($a)) is out\(since($h.since)): " +
        (if $st == "auth_error" then
           "its sign-in is refused.\(said($h.reason)) Sign \($a) in again, then: fa probe --bucket \($b.id)"
         elif $st == "no_credits" then
           "its allowance is spent.\(said($h.reason)) It comes back once it renews: fa probe --bucket \($b.id)"
         elif $st == "opt_in_required" then
           "a setting at the provider refuses its free models.\(said($h.reason)) Turn it on, then: fa probe --bucket \($b.id)"
         else
           "no model answered its last probe.\(said($h.reason)) Recheck: fa probe --bucket \($b.id)"
         end)),
    ((.gone // {}) | to_entries[] | .key as $id | .value as $g
      | (($g.agents // []) | join(", ")) as $a
      | (if $a == "" then "its agent" else $a end) as $who
      | (if ($g.since // "") == "" then "" else
           " If you removed it on purpose, this note stops on \((($g.since | fromdateiso8601) + (($days|tonumber) * 86400)) | todate | day)." end) as $ends
      | "\($id)\t\($id) (\(if $a == "" then "?" else $a end)) is gone\(since($g.since)): " +
        (if $g.credential == "found" then
           "its credential is still there, but it reaches no free model any more. Check what the provider offers, then: fa refresh.\($ends)"
         else
           "discovery no longer finds its credential. If \($who) was signed out, or keeps its sign-in somewhere new, sign it in again, then: fa refresh.\($ends)"
         end))
  ' --arg days "${FA_GONE_DAYS:-14}"
}

# Every wallet's state, one TSV line each, for tools: id, agent, live (1/0),
# metered (1/0), state, since, reason - and a line per gone wallet with state
# "gone". doctor counts free and metered lanes from it, and `fa jobs --news`
# compares it with what it last told the coordinator.
lanes_report() {
  [[ -f "$REGISTRY" ]] || return 0
  local now; now="$(now_epoch)"
  registry_read '
    (.buckets[] | . as $b
      | [$b.id, ($b.preferred_agent // ""), (if '"$(live_pred)"' then "1" else "0" end),
         (if ($b.metered // false) then "1" else "0" end), ($b.health.state // ""),
         ($b.health.since // ""), (($b.health.reason // "") | gsub("[\t\n]"; " "))]
      | @tsv),
    ((.gone // {}) | to_entries[]
      | [.key, ((.value.agents // []) | join(",")), "0", "0", "gone", (.value.since // ""), ""]
      | @tsv)' --arg now "$now"
}

# How many lanes are healthy - reads recorded health only and never touches
# the network.
cmd_lanes() {
  [[ -f "$REGISTRY" ]] || { echo 0; return 0; }
  # --workers: only the lanes a worker may take - the coordinator's own wallet
  # held back (common.sh). Without it, the machine's inventory: doctor and setup
  # must never call a working machine laneless because a coordinator is talking.
  local verbose=0 workers=0 a
  for a in "$@"; do
    case "$a" in
      -v) verbose=1 ;;
      --workers) workers=1 ;;
      --report)  lanes_report; return 0 ;;
      --trouble) lanes_trouble; return 0 ;;
    esac
  done
  local now live res
  now="$(now_epoch)"
  res="$(coordinator_buckets_json)"
  live="$(live_pred)"
  local n held=""
  [[ $workers -eq 1 ]] && held='select(.id | IN($res[]) | not) |'
  n="$(registry_read "[ .buckets[] | ${held} . as \$b | select(${live}) ] | length" --arg now "$now" --argjson res "$res")"
  if [[ $verbose -eq 1 ]]; then
    printf 'healthy lanes: %s\n' "$n"
    [[ "$res" != "[]" ]] && printf '  workers leave the coordinator alone: it runs on %s, so its wallet is held back\n' "$(coordinator_agent)"
    registry_read '.buckets[]
      | . as $b
      | ([$b.models[] | select(.free)
          | select((.cooldown_until // 0) <= ($now|tonumber))] | length) as $usable
      | '"${live}"' as $live
      | ([$b.models[] | select(.free and .suitable == false)] | group_by(.unsuitable_reason)
         | map("\(length) \(.[0].unsuitable_reason)") | join(" · ")) as $cut
      | ([$b.models[] | select(.free and .suitable != false)] | length) as $ok
      | "  \(if $live then "LANE    " elif ($b.metered // false) then "metered " else "unusable" end) \($b.id)  \($b.preferred_agent)  \($ok) usable\(if $cut != "" then " (\($cut) filtered)" else "" end)  health=\($b.health.state)\(if ($b.health.since // "") != "" and $b.health.state != "ok" then " since \($b.health.since[0:10])" else "" end)\(if $b.health.state == "unresponsive" then "  (no model answered - recheck: fa probe --bucket \($b.id))" elif $b.health.state == "opt_in_required" then "  (a setting at the provider refuses its free models - turn it on, then: fa probe --bucket \($b.id))" else "" end)\(if ($b.tos == "caution" or $b.tos == "avoid") then "  [TOS:\($b.tos)]" else "" end)\(if ($b.id | IN($res[])) then "  [held for the coordinator]" else "" end)\(if ($b.health.reason // "") != "" then "\n      says: \($b.health.reason)" else "" end)"' \
      --arg now "$now" --argjson res "$res"
    registry_read '(.gone // {}) | to_entries[]
      | "  gone     \(.key)  \((.value.agents // []) | join(","))  since \((.value.since // "?")[0:10]) - discovery no longer finds its credential"'
  else
    printf '%s\n' "$n"
  fi
}

cmd_show() {
  [[ -f "$REGISTRY" ]] || die "no registry; run: $0 discover"
  jq -r '
    "registry: \(.generated_at)   buckets=\(.counts.buckets)  free_models=\(.counts.free_models)  phantom=\(.counts.phantom)",
    "",
    (.buckets | to_entries[] | .value as $b |
      "\($b.id)",
      "   health=\($b.health.state)   agents=\($b.reachable_via | join(","))   preferred=\($b.preferred_agent)",
      "   free models: \([$b.models[] | select(.free)] | length)   probed ok: \([$b.models[] | select(.probe.state=="ok")] | length)",
      (if ($b.limits | length) > 0 then "   limits: \($b.limits | to_entries | map("\(.key)=\(.value)") | join(" "))" else empty end),
      (if ($b.metered // false) then
        "   METERED - a depleting allowance, not an unlimited pool. In auto mode it counts as a lane only when a token was detected and credits remain; always tried last. FA_METERED=0 disables, =1 forces it."
        + (if $b.meter.credits_remaining != null then
             "\n   credits: \($b.meter.credits_remaining)/\($b.meter.entitlement // $b.meter.credits_entitlement) - renews \($b.meter.renews // "?") - overage \(if $b.meter.overage_permitted then "PERMITTED" else "blocked (it stops, it cannot bill you)" end)"
           else "" end)
       else empty end),
      (if ($b.reachable_via | length) > 1 then
        "   ** SHARED WALLET: \($b.reachable_via | join(" + ")) hit the same credential - ONE lane, never run them in parallel **"
       else empty end),
      (if ($b.tos == "caution" or $b.tos == "avoid") then
        "   ** TOS \($b.tos | ascii_upcase)\(if $b.tos_evidence then " (\($b.tos_evidence))" else "" end): \($b.tos_note // "check this providers terms before proxy-style use") **"
       else empty end),
      (if $b.health.quota then
        "   quota (\($b.health.quota.source), checked \($b.health.quota.checked_at)): usage=\($b.health.quota.usage) limit=\($b.health.quota.limit // "none") remaining=\($b.health.quota.limit_remaining // "n/a")"
        + " -- this is the dollar-credit ledger, NOT a free-tier token count; a free-tier call may never touch it"
       else empty end),
      ""),
    (if (.phantom_routes | length) > 0 then
      "phantom routes (advertised but no credential - NOT schedulable):",
      (.phantom_routes | group_by(.agent+"/"+.provider)
        | .[] | "   \(.[0].agent)/\(.[0].provider): \(length) models")
     else empty end)
  ' "$REGISTRY"
}

# Read-only view into .agent_stats: which HARNESS tends to actually get
# results, learned the same shape candidates()'s agent_term reads, and the
# one thing a person (or the coordinating LLM) could not otherwise see
# without reading and mentally executing the ranking formula in run.sh.
# Never spends a request; this only ever reads what record() already wrote.
cmd_profile() {
  [[ -f "$REGISTRY" ]] || die "no registry; run: $0 discover"
  local all_agents; all_agents="$(printf '%s\n' "${FA_AGENTS[@]}" | jq -R . | jq -sc .)"
  jq -r --argjson all "$all_agents" --arg now "$(now_epoch)" --arg hl "${FA_HALF_LIFE_DAYS:-30}" '
    def pct($ok; $fail): (($ok + $fail) as $n | if $n > 0 then "\(($ok*100/$n)|round)%" else "n/a" end);
    # As the ranking sees it: counts and lane time halved for every half-life
    # since the record was written (run.sh, FA_HALF_LIFE_DAYS); an undated
    # record at face value.
    def faded: (. // {}) | . + {ok: (.ok // 0), fail: (.fail // 0), ms: (.ms // 0)}
      | if (.at // null) == null or ($hl|tonumber) <= 0 then .
        else pow(0.5; ([(($now|tonumber) - .at), 0] | max) / (($hl|tonumber) * 86400)) as $d
           | .ok *= $d | .fail *= $d | .ms *= $d end;
    def n: (. * 10 | round) / 10;
    # Lane minutes per pass: the lane time of every scored attempt, the failed
    # ones included, over the attempts that passed - in integer tenths, so the
    # text does not depend on how a jq prints floats. n/a until a pass has
    # been recorded with timing (a registry from before it was kept has none).
    def per_ok: .ok as $ok | .ms as $ms
      | if $ok > 0 and $ms > 0
        then (($ms * 10 / 60000 / $ok) | round) as $t | "\($t / 10 | floor).\($t % 10) min/ok"
        else "n/a min/ok" end;
    def row: faded | "\(.ok | n) ok / \(.fail | n) fail  (\(pct(.ok; .fail)))  \(per_ok)";
    (.agent_stats // {}) as $a
    | ($all - ($a | keys)) as $unseen
    | "agent profile (learned harness reliability - independent of which wallet)",
      "min/ok: minutes a lane was held per attempt that passed its checks, the time of the attempts that did not included",
      (if ($hl|tonumber) > 0
       then "counts fade: halved every \($hl) days since the record was written (FA_HALF_LIFE_DAYS) - recent form, not lifetime totals"
       else "counts do not fade (FA_HALF_LIFE_DAYS=0): lifetime totals" end),
      "",
      ( $a | to_entries[] | .key as $agent | .value as $v |
        "\($agent)",
        "   overall: \($v.stats // {} | row)",
        ( ($v.cat_stats // {}) | to_entries
          | if length == 0 then "   (no per-category data yet)"
            else (.[] | "   \(.key):  \(.value | row)") end
        ),
        ""
      ),
      (if ($unseen | length) > 0 then "no data yet for: \($unseen | join(", "))", "" else empty end),
      "model profile (per wallet and model; only models that have been dispatched)",
      "",
      ( [ .buckets | to_entries[] | .key as $bid | .value.models[]
          | select(((.stats.ok // 0) + (.stats.fail // 0)) > 0)
          | "\($bid)  \(.upstream)",
            "   overall: \(.stats | row)",
            ((.cat_stats // {}) | to_entries[] | "   \(.key):  \(.value | row)"),
            "" ] as $rows
        | if ($rows | length) == 0 then "   (no model has been dispatched yet)" else $rows[] end )
  ' "$REGISTRY"
}

# Live quota check against OpenRouter's own published ledger - see lib/quota.sh
# for what this does and does NOT tell you. Opt-in only: never called by
# discover/probe/lanes/show's normal path, all of which stay offline or
# bounded to a liveness probe. Writes .health.quota, which `show` then
# displays on every later (offline) run until this is called again.
cmd_quota() {
  [[ -f "$REGISTRY" ]] || die "no registry; run: $0 discover"
  local key; key="$(openrouter_key_from_kilo)" || {
    log "no OpenRouter key found in kilo's config - nothing to check"
    return 0
  }
  local fp_val bid
  fp_val="$(fp "$key")"
  bid="$(jq -r --arg fp "$fp_val" '[.buckets[] | select(.credential_fp == $fp) | .id][0] // empty' "$REGISTRY")"
  if [[ -z "$bid" ]]; then
    log "this OpenRouter key is not yet in the registry - run: $0 discover"
    return 2
  fi
  local usage limit remaining free_tier rpm interval
  IFS=$'\t' read -r usage limit remaining free_tier rpm interval \
    < <(openrouter_quota_check "$key") || {
    log "$bid: quota check failed (network, or OpenRouter's endpoint changed shape)"
    return 1
  }
  log "$(printf '%-26s usage=%s limit=%s remaining=%s free_tier=%s rate=%s/%s' \
    "$bid" "$usage" "$limit" "$remaining" "$free_tier" "$rpm" "$interval")"
  registry_txn '
    .buckets[$b].health.quota = {
      checked_at: $at, source: "openrouter:auth/key",
      usage: ($usage | tonumber? // $usage),
      limit: (if $limit == "null" then null else ($limit | tonumber? // $limit) end),
      limit_remaining: (if $remaining == "null" then null else ($remaining | tonumber? // $remaining) end),
      is_free_tier: ($free == "true"),
      rate_limit: { requests: (if $rpm == "null" then null else ($rpm | tonumber? // $rpm) end),
                    interval: (if $interval == "null" then null else $interval end) }
    }' --arg b "$bid" --arg at "$(iso_now)" \
     --arg usage "$usage" --arg limit "$limit" --arg remaining "$remaining" \
     --arg free "$free_tier" --arg rpm "$rpm" --arg interval "$interval"
}

usage() {
  cat >&2 <<EOF
usage: $(basename "$0") <command>

  identify            show credential identities (no network)
  discover [--probe]  build the registry from real credentials + model lists
  probe [--all]       prove reachability (default: one free model per bucket);
                      prints what a model that did not answer said
  show                human-readable summary
  profile             learned record per harness and per model, with lane minutes per pass (fa profile)
  quota                live check against OpenRouter's own published ledger
                       (opt-in, one network call; see bin/lib/quota.sh)

state: ${REGISTRY}
EOF
  exit 3
}

case "${1:-}" in
  identify) shift; cmd_identify "$@" ;;
  lanes)    shift; cmd_lanes "$@" ;;
  # Both launch agent CLIs and rewrite the machine-wide registry - neither is a
  # worker's business (common.sh). identify/lanes/show only read.
  discover) shift; refuse_if_worker "fa discover"; cmd_discover "$@" ;;
  probe)    shift; refuse_if_worker "fa probe"; cmd_probe "$@" ;;
  show)     shift; cmd_show "$@" ;;
  profile)  shift; cmd_profile "$@" ;;
  quota)    shift; cmd_quota "$@" ;;
  *) usage ;;
esac
