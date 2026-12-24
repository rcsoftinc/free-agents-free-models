#!/usr/bin/env bash
# Proves bin/buckets.sh discover attributes models to the CREDENTIAL that pays for
# them. This is the primitive everything else rests on: get it wrong and the
# scheduler either invents capacity that does not exist or treats one wallet as
# two and races it into its own rate limit.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
source "$HERE/harness.sh"
begin_suite "discover: credentials -> buckets"
sandbox_on

FAKE="$(mktemp -d)"; trap 'rm -rf "$FAKE"' EXIT
export FREE_AGENTS_STATE="$FAKE/state"; mkdir -p "$FREE_AGENTS_STATE"
REG="$FREE_AGENTS_STATE/buckets.json"

# Point discovery at fabricated configs instead of the developer's real ones.
export OPENCODE_AUTH="$FAKE/opencode-auth.json"
export KILO_CONFIG="$FAKE/kilo.jsonc"
export KILO_DB="$FAKE/nonexistent.db"
export HERMES_AUTH="$FAKE/hermes-auth.json"
export HERMES_ENV="$FAKE/hermes.env"

SHARED_KEY="sk-or-v1-SHAREDKEY0000000000000000"
OWN_KEY="sk-oc-OWNKEY111111111111111111"

write_configs() { # $1 = key kilo should use
  cat > "$OPENCODE_AUTH" <<EOF
{"opencode":{"type":"api","key":"$OWN_KEY"},
 "openrouter":{"type":"api","key":"$SHARED_KEY"}}
EOF
  cat > "$KILO_CONFIG" <<EOF
{"provider":{"openai":{"options":{"apiKey":"$1","baseURL":"https://openrouter.ai/api/v1"},
 "models":{},"whitelist":[],"blacklist":[]}}}
EOF
  echo '{"credential_pool":{}}' > "$HERMES_AUTH"
  : > "$HERMES_ENV"
}

# Only the rows produced by OUR fabricated configs. The machine's real agents
# (copilot, cursor, kilo's own gateway) also report identities and are not
# overridable by env, so counting every row would measure the developer's
# machine rather than the behaviour under test.
ids() {
  "$REPO/bin/buckets.sh" identify 2>/dev/null \
    | grep -E 'source=(opencode:auth\.json|kilo:kilo\.jsonc)'
}
nbuckets() { ids | grep -oE 'bucket=[^ ]+' | sort -u | wc -l; }

# --- 1. distinct credentials become distinct buckets ------------------------
write_configs "sk-or-v1-DIFFERENTKEY99999999999"
out="$(ids)"
assert_contains "opencode's own account is a bucket" "$out" "opencode:"
assert_contains "opencode's openrouter key is a bucket" "$out" "openrouter:"
assert_contains "kilo's provider is attributed to its API host" "$out" "openrouter.ai:"
assert_eq "three different credentials -> three buckets" "$(nbuckets)" "3"

# --- 2. THE SHARED-WALLET CASE ---------------------------------------------
# Give kilo the SAME key opencode already uses. Two agents, one wallet: it must
# collapse to a single bucket, or the scheduler will run both against one quota
# believing it has two lanes.
write_configs "$SHARED_KEY"
out="$(ids)"
shared_fp="$(printf '%s\n' "$out" | grep -oE 'bucket=[a-z.]+:[a-f0-9]+' \
             | sed 's/.*://' | sort | uniq -d | head -1)"
assert_true "the shared key produces a repeated fingerprint" '[[ -n "$shared_fp" ]]'
# Three credential SLOTS, but only two distinct wallets once the key is shared.
assert_eq "sharing a key collapses three slots into two lanes" "$(nbuckets)" "2"

# --- 3. identity is derived from the credential, not the agent --------------
fp_oc="$(printf '%s\n' "$out" | awk '/^opencode +openrouter/  {print $3}' | sed 's/.*://')"
fp_kilo="$(printf '%s\n' "$out" | awk '/^kilo +openai/ {print $3}' | sed 's/.*://')"
assert_eq "same key via two agents yields the same fingerprint" "$fp_oc" "$fp_kilo"

# --- 4. no secret is ever stored -------------------------------------------
write_configs "sk-or-v1-DIFFERENTKEY99999999999"
timeout 120 "$REPO/bin/buckets.sh" discover >/dev/null 2>&1
if [[ -s "$REG" ]]; then
  assert_not_contains "the registry stores no API key" "$(cat "$REG")" "$SHARED_KEY"
  assert_not_contains "not even the opencode account key" "$(cat "$REG")" "$OWN_KEY"
  assert_true "buckets were written" '[[ $(jq -r ".buckets | length" "$REG") -ge 1 ]]'
else
  fail "discover wrote no registry"
fi

# --- 5. suitability: metadata decides what can be scheduled ----------------
# A model that cannot do the job fails every time it is drawn, and each draw
# costs a request on the resource that is actually scarce. These rules are about
# capability, not quality - no leaderboard supplies them.
write_configs "sk-or-v1-DIFFERENTKEY99999999999"
timeout 150 "$REPO/bin/buckets.sh" discover >/dev/null 2>&1
if [[ -s "$REG" ]]; then
  ctx_of()  { jq -r --arg m "$1" '[.buckets[].models[]|select(.upstream==$m)|.context][0] // 0' "$REG"; }
  # NOTE: `false // "absent"` returns "absent" - jq treats false as empty, which
  # would swallow exactly the value under test. Ask for the length explicitly.
  suit_of() { jq -r --arg m "$1" '[.buckets[].models[]|select(.upstream==$m)|.suitable]
                                  | if length > 0 then (.[0]|tostring) else "absent" end' "$REG"; }
  why_of()  { jq -r --arg m "$1" '[.buckets[].models[]|select(.upstream==$m)|.unsuitable_reason][0] // ""' "$REG"; }

  assert_true "context size is captured, not discarded" '[[ $(ctx_of free-a) -ge 200000 ]]'
  assert_eq "a model above the floor is schedulable" "$(suit_of free-a)" "true"
  assert_eq "a small-context model is excluded" "$(suit_of tiny-ctx-free)" "false"
  assert_eq "and the reason is recorded" "$(why_of tiny-ctx-free)" "context_too_small"
  # 1M context would sail past any context floor - only the family name gives it away.
  assert_eq "an audio model is excluded despite a huge context" "$(suit_of lyria-3-demo)" "false"
  assert_eq "recorded as non-text" "$(why_of lyria-3-demo)" "non_text_output"
  # The user rule: where we cannot determine context, accept the model as is.
  assert_eq "a model with unknown context is KEPT" "$(suit_of auto)" "true"
  assert_true "unsuitable models stay in the registry with their reason" \
    '[[ $(jq -r "[.buckets[].models[]|select(.suitable==false)]|length" "$REG") -ge 2 ]]'
  assert_true "the floor is recorded so the registry explains itself" \
    '[[ $(jq -r ".context_floor // 0" "$REG") -eq 200000 ]]'
else
  fail "discover wrote no registry"
fi

# --- 6. a credential-less agent is not invented into a bucket ---------------
rm -f "$OPENCODE_AUTH"
out="$(ids)"
assert_not_contains "an agent with no credentials contributes no bucket" "$out" "$OWN_KEY"

# --- 7. learned evidence survives a refresh ---------------------------------
# `fa discover`/`fa refresh` runs on a DAILY CRON. Every model object used to
# be rebuilt from scratch, forward-carrying only .probe and bucket-level
# .health - so every ranking signal candidates() relies on (per-model and
# per-category ok/fail counts, and any active model cooldown) was silently
# zeroed once every 24h. Prove a second discover() keeps what the first one
# (plus a run) produced, matched by upstream model id.
write_configs "sk-or-v1-DIFFERENTKEY99999999999"
T0=$(date +%s)
timeout 150 "$REPO/bin/buckets.sh" discover >/dev/null 2>&1
if [[ -s "$REG" ]]; then
  field_of() { jq -r --arg m "$1" --arg f "$2" \
    '[.buckets[].models[]|select(.upstream==$m)|.[$f]][0]' "$REG"; }

  jq '(.buckets[] | select(.models[]?.upstream == "free-a") | .models[]
       | select(.upstream == "free-a"))
      |= (.stats = {ok:7, fail:2}
        | .cat_stats = {coding:{ok:3, fail:1, at:1700000000}}
        | .cooldown_until = 9999999999)' \
    "$REG" > "$REG.tmp" && mv "$REG.tmp" "$REG"

  timeout 150 "$REPO/bin/buckets.sh" discover >/dev/null 2>&1

  assert_eq "stats.ok survives a second discover" "$(field_of free-a stats | jq .ok)" "7"
  assert_eq "stats.fail survives a second discover" "$(field_of free-a stats | jq .fail)" "2"
  assert_eq "cat_stats survives a second discover" \
    "$(field_of free-a cat_stats | jq .coding.ok)" "3"
  assert_eq "an active model cooldown survives a second discover" \
    "$(field_of free-a cooldown_until)" "9999999999"
  # Dated so it can fade (run.sh, FA_HALF_LIFE_DAYS): an undated record is
  # dated by the discover that carries it, once; a dated one keeps its date.
  assert_true "stats carried without a date are dated by that discover" \
    '[[ $(field_of free-a stats | jq ".at // 0") -ge $T0 ]]'
  assert_eq "  ...and a dated record keeps its own date" \
    "$(field_of free-a cat_stats | jq .coding.at)" "1700000000"
else
  fail "discover wrote no registry"
fi

# --- 8. agent_stats (the harness/agent ranking axis) survives a refresh too -
# Lives at the registry ROOT, not per-model, so the forward-carry above does
# not cover it - a separate, direct pass-through.
if [[ -s "$REG" ]]; then
  jq '.agent_stats = {opencode: {stats:{ok:9, fail:1}, cat_stats:{coding:{ok:4, fail:0}}}}' \
    "$REG" > "$REG.tmp" && mv "$REG.tmp" "$REG"

  timeout 150 "$REPO/bin/buckets.sh" discover >/dev/null 2>&1

  assert_eq "agent_stats.opencode.stats.ok survives a second discover" \
    "$(jq '.agent_stats.opencode.stats.ok' "$REG")" "9"
  assert_eq "agent_stats.opencode.cat_stats.coding.ok survives a second discover" \
    "$(jq '.agent_stats.opencode.cat_stats.coding.ok' "$REG")" "4"
  assert_true "agent_stats carried without a date are dated too" \
    '[[ $(jq ".agent_stats.opencode.stats.at // 0" "$REG") -ge $T0 && $(jq ".agent_stats.opencode.cat_stats.coding.at // 0" "$REG") -ge $T0 ]]'
else
  fail "discover wrote no registry"
fi

# --- 9. the registry is written under its lock ------------------------------
# run.sh records outcomes through registry_txn, under $STATE/.registry.lock.
# discover and probe used to write without it: a refresh (the daily cron)
# racing a build could lose a cooldown the build had just recorded. Hold the
# lock for four seconds; a write that respects it lands after the release.
LOCK="$FREE_AGENTS_STATE/.registry.lock"
hold_lock() { ( flock -x 9; sleep 4 ) 9>"$LOCK" & sleep 0.3; }
if [[ -s "$REG" ]]; then
  t0=$(date +%s); hold_lock
  timeout 150 "$REPO/bin/buckets.sh" discover >/dev/null 2>&1
  assert_true "discover writes the registry only once the lock is free (after $(( $(stat -c %Y "$REG") - t0 ))s)" \
    '[[ $(stat -c %Y "$REG") -ge $((t0 + 4)) ]]'
  wait
  t0=$(date +%s); hold_lock
  timeout 150 "$REPO/bin/buckets.sh" probe --bucket "$(jq -r '.buckets | keys[0]' "$REG")" >/dev/null 2>&1
  assert_true "probe records under the lock too (after $(( $(stat -c %Y "$REG") - t0 ))s)" \
    '[[ $(stat -c %Y "$REG") -ge $((t0 + 4)) ]]'
  wait
else
  fail "discover wrote no registry"
fi

# --- 10. a wallet that drops out of discovery is remembered as gone ----------
# Removing a credential used to make its bucket simply absent: nothing said a
# lane was lost. A real one stayed missing for three weeks before anyone noticed.
write_configs "sk-or-v1-DIFFERENTKEY99999999999"
timeout 150 "$REPO/bin/buckets.sh" discover >/dev/null 2>&1
gone_id="$(jq -r '.buckets | keys[] | select(startswith("openrouter:"))' "$REG" 2>/dev/null | head -1)"
assert_ne "the opencode openrouter key is a bucket to begin with" "${gone_id:-}" ""
assert_eq "nothing is gone while every credential is there" "$(jq -c '.gone // {}' "$REG")" "{}"
# opencode loses its openrouter key; its own account stays.
printf '{"opencode":{"type":"api","key":"%s"}}\n' "$OWN_KEY" > "$OPENCODE_AUTH"
timeout 150 "$REPO/bin/buckets.sh" discover >/dev/null 2>&1
assert_eq "the bucket is no longer a lane" "$(jq -r --arg k "$gone_id" '.buckets | has($k)' "$REG")" "false"
assert_eq "it is listed as gone" "$(jq -r --arg k "$gone_id" '.gone | has($k)' "$REG")" "true"
assert_eq "with the agent that reached it" "$(jq -c --arg k "$gone_id" '.gone[$k].agents' "$REG")" '["opencode"]'
assert_eq "and the credential missing, not merely empty" "$(jq -r --arg k "$gone_id" '.gone[$k].credential' "$REG")" "missing"
since1="$(jq -r --arg k "$gone_id" '.gone[$k].since' "$REG")"
assert_true "dated when it went missing" '[[ "$since1" =~ ^20[0-9]{2}-[0-9]{2}-[0-9]{2}T ]]'
sleep 1
timeout 150 "$REPO/bin/buckets.sh" discover >/dev/null 2>&1
assert_eq "a later discover keeps the date it first went missing" \
  "$(jq -r --arg k "$gone_id" '.gone[$k].since' "$REG")" "$since1"
out="$("$REPO/bin/buckets.sh" lanes --trouble 2>&1)"
assert_contains "lanes --trouble says it is gone and since when" "$out" "${gone_id} (opencode) is gone since ${since1:0:10}"
assert_contains "and what to do" "$out" "sign it in again, then: fa refresh"
assert_contains "and when the note stops, for a key removed on purpose" "$out" "this note stops on"
assert_contains "lanes -v lists it" "$("$REPO/bin/buckets.sh" lanes -v 2>&1)" "gone     ${gone_id}"
assert_contains "lanes --report has a row for it" "$("$REPO/bin/buckets.sh" lanes --report 2>&1)" \
  "${gone_id}"$'\t'"opencode"$'\t'"0"$'\t'"0"$'\t'"gone"
FA_GONE_DAYS=0 timeout 150 "$REPO/bin/buckets.sh" discover >/dev/null 2>&1
assert_eq "past FA_GONE_DAYS a wallet removed on purpose is no longer reported" \
  "$(jq -r --arg k "$gone_id" '.gone | has($k)' "$REG")" "false"
write_configs "sk-or-v1-DIFFERENTKEY99999999999"
timeout 150 "$REPO/bin/buckets.sh" discover >/dev/null 2>&1
printf '{"opencode":{"type":"api","key":"%s"}}\n' "$OWN_KEY" > "$OPENCODE_AUTH"
timeout 150 "$REPO/bin/buckets.sh" discover >/dev/null 2>&1
assert_eq "gone again" "$(jq -r --arg k "$gone_id" '.gone | has($k)' "$REG")" "true"
write_configs "sk-or-v1-DIFFERENTKEY99999999999"
timeout 150 "$REPO/bin/buckets.sh" discover >/dev/null 2>&1
assert_eq "once the credential is back, it is a bucket again" "$(jq -r --arg k "$gone_id" '.buckets | has($k)' "$REG")" "true"
assert_eq "and no longer gone" "$(jq -r --arg k "$gone_id" '.gone | has($k)' "$REG")" "false"

end_suite
final_report
