#!/usr/bin/env bash
# Proves a lost lane is said, not just recorded. Two real lanes failed their
# sign-in every night for four weeks and a third dropped out of discovery,
# while the nightly refresh finished rc=0 and doctor said READY with "6
# healthy lanes" - three of them metered. Now: a wallet's health keeps the
# date its state changed; doctor counts free and metered lanes apart, warns
# when no free lane works, and lists every wallet that needs a person with
# what it said and what to do; `fa jobs --news`, which a coordinator runs every
# turn, says once when a lane is lost and when it is back; and a job that died
# stops its clock where its log stopped.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
source "$HERE/harness.sh"
begin_suite "lost lanes are loud"
fixture_registry 4 || exit 1     # b0 opencode, b1 kilo, b2 hermes, b3 opencode
sandbox_on
clear_modes
REG="$FIXTURE_DIR/buckets.json"
BK="$REPO/bin/buckets.sh"; FA="$REPO/bin/fa"
PROJ="$(mktemp -d)"; trap 'rm -rf "$PROJ" "$FIXTURE_DIR"' EXIT
news() { ( cd "$PROJ" && "$FA" jobs --news ) 2>&1; }
set_health() { # $1=bucket $2=health json
  jq --arg b "$1" --argjson h "$2" '.buckets[$b].health = $h' "$REG" > "$REG.t" && mv "$REG.t" "$REG"
}

# The shape of the real machine: one free lane working, one free lane whose
# sign-in is refused since 26 November, a metered allowance working, a free
# lane that answers nothing, and a wallet discovery stopped finding.
AUTH='Error: Your authentication token is invalid. Please sign in again.'
set_health b1:fp1 "$(jq -nc --arg r "$AUTH" '{state:"auth_error",consecutive_failures:27,cooldown_until:null,since:"2026-11-26T03:01:00Z",reason:$r}')"
set_health b2:fp2 '{"state":"unresponsive","consecutive_failures":0,"cooldown_until":null}'
jq '.buckets["b3:fp3"].metered = true | .buckets["b3:fp3"].credential_fp = "tok3"
    | .gone = {"nous:9162a7f63a81": {provider:"nous", agents:["hermes"], since:"2026-12-04T03:00:01Z", credential:"missing"}}' \
  "$REG" > "$REG.t" && mv "$REG.t" "$REG"

# --- 1. the report tools read ---------------------------------------------------
rep="$("$BK" lanes --report)"
row() { awk -F'\t' -v k="$1" '$1 == k' <<<"$rep"; }
assert_eq "a working free lane: live, not metered" "$(row b0:fp0 | cut -f3,4)" $'1\t0'
assert_eq "the refused one: not live, with its state and since" "$(row b1:fp1 | cut -f3,5,6)" $'0\tauth_error\t2026-11-26T03:01:00Z'
assert_eq "the metered one: live and metered" "$(row b3:fp3 | cut -f3,4)" $'1\t1'
assert_eq "the gone one has a row" "$(row nous:9162a7f63a81 | cut -f2,5,6)" $'hermes\tgone\t2026-12-04T03:00:01Z'
assert_eq "lanes still counts the live ones" "$("$BK" lanes)" "2"

# --- 2. doctor says which are free, and what was lost ---------------------------
doc="$(timeout 90 "$FA" doctor 2>&1)"
assert_contains "doctor splits the lanes" "$doc" "2 lane(s) (1 free, 1 metered)"
assert_contains "it names the refused lane, its agent and the date" "$doc" \
  "LOST    b1:fp1 (kilo) is out since 2026-11-26: its sign-in is refused."
assert_contains "with what the provider said, once punctuated" "$doc" "It says: ${AUTH} Sign kilo"
assert_contains "and what to do" "$doc" "Sign kilo in again, then: fa probe --bucket b1:fp1"
assert_contains "it names the one that answers nothing" "$doc" \
  "LOST    b2:fp2 (hermes) is out: no model answered its last probe. Recheck: fa probe --bucket b2:fp2"
assert_contains "and the one discovery lost" "$doc" \
  "LOST    nous:9162a7f63a81 (hermes) is gone since 2026-12-04: discovery no longer finds its credential."
assert_contains "with when that note stops" "$doc" "this note stops on 2026-12-18."
assert_not_contains "a working lane is not listed" "$doc" "b0:fp0 (opencode) is"
assert_not_contains "nor the metered one" "$doc" "b3:fp3 (opencode) is"
assert_not_contains "with a free lane left there is no warning" "$doc" "no free lane works"
# A rate limit cools down by itself: not something to tell a person.
set_health b0:fp0 "{\"state\":\"rate_limited\",\"consecutive_failures\":2,\"cooldown_until\":$(( $(date +%s) + 600 ))}"
doc="$(timeout 90 "$FA" doctor 2>&1)"
assert_not_contains "a lane cooling down from a rate limit is not LOST" "$doc" "b0:fp0 (opencode) is"
assert_contains "but with no free lane working, doctor warns" "$doc" \
  "WARN    no free lane works: only metered allowances (1) can take work, and they run out"
set_health b0:fp0 '{"state":"ok","consecutive_failures":0,"cooldown_until":null}'

# --- 3. a state change is dated, and a repeat is not -------------------------------
reg_since() { jq -r --arg b "$1" '.buckets[$b].health.since // ""' "$REG"; }
mode_for opencode authfail
timeout 60 "$BK" probe --bucket b0:fp0 >/dev/null 2>&1
assert_eq "kilo's real message is a refused sign-in" "$(jq -r '.buckets["b0:fp0"].health.state' "$REG")" "auth_error"
s1="$(reg_since b0:fp0)"
assert_true "the moment it went out is kept" '[[ "$s1" =~ ^20[0-9]{2}-[0-9]{2}-[0-9]{2}T ]]'
sleep 1
timeout 60 "$BK" probe --bucket b0:fp0 >/dev/null 2>&1
assert_eq "failing again the same way keeps that moment" "$(reg_since b0:fp0)" "$s1"
clear_modes
timeout 60 "$BK" probe --bucket b0:fp0 >/dev/null 2>&1
assert_eq "an answer puts it back" "$(jq -r '.buckets["b0:fp0"].health.state' "$REG")" "ok"
assert_ne "and dates that too" "$(reg_since b0:fp0)" "$s1"
# The same during a build: run.sh's breaker writes health as well.
set_health b0:fp0 '{"state":"ok","consecutive_failures":0,"cooldown_until":null,"since":"2026-01-01T00:00:00Z"}'
mode_for opencode authfail
( cd "$PROJ" && timeout 60 "$FA" run -b b0:fp0 "do a thing" ) >/dev/null 2>&1
clear_modes
assert_eq "a build that meets the refusal records it" "$(jq -r '.buckets["b0:fp0"].health.state' "$REG")" "auth_error"
assert_ne "dated by that build, not left at the old state's date" "$(reg_since b0:fp0)" "2026-01-01T00:00:00Z"
assert_true "with a real date" '[[ "$(reg_since b0:fp0)" =~ ^20[0-9]{2}- ]]'
mark_unresp_since="$(jq -r '.buckets["b2:fp2"].health.since // ""' "$REG")"
mode_for hermes hang
LIVENESS_TRIES=1 ATTEMPT_TIMEOUT=2 PROBE_TIMEOUT=2 timeout 60 "$BK" probe --bucket b2:fp2 >/dev/null 2>&1
clear_modes
assert_eq "a wallet already unresponsive stays dated where it was" \
  "$(jq -r '.buckets["b2:fp2"].health.since // ""' "$REG")" "$mark_unresp_since"
set_health b0:fp0 '{"state":"ok","consecutive_failures":0,"cooldown_until":null}'

# --- 4. fa jobs --news says a lost lane once, and says when it is back ---------------
out="$(news)"
assert_contains "the first --news in a project says what is out" "$out" "lane out: b1:fp1 (kilo) is out since 2026-11-26"
assert_contains "every one of them" "$out" "lane out: b2:fp2 (hermes) is out"
assert_contains "the gone one too" "$out" "lane out: nous:9162a7f63a81 (hermes) is gone"
assert_eq "the next --news says nothing - it was said" "$(news)" ""
assert_true "and nothing was written into the project" '[[ ! -e "$PROJ/.orch" ]]'
set_health b1:fp1 '{"state":"ok","consecutive_failures":0,"cooldown_until":null}'
assert_eq "a lane back is news" "$(news)" "lane back: b1:fp1 works again"
assert_eq "once" "$(news)" ""
set_health b1:fp1 '{"state":"no_credits","consecutive_failures":1,"cooldown_until":null,"reason":"quota exceeded"}'
out="$(news)"
assert_contains "a lane lost for a new reason is news again" "$out" "lane out: b1:fp1 (kilo) is out"
assert_contains "with that reason" "$out" "its allowance is spent. It says: quota exceeded."
set_health b1:fp1 '{"state":"auth_error","consecutive_failures":1,"cooldown_until":null}'
assert_contains "and out in another way after that, again" "$(news)" "lane out: b1:fp1 (kilo) is out: its sign-in is refused."
P2="$(mktemp -d)"
assert_contains "another project's coordinator hears it for itself" "$( (cd "$P2" && "$FA" jobs --news) 2>&1)" "lane out: b1:fp1"
rm -rf "$P2"

# --- 5. a job that died stops its clock where its log stopped -----------------------
J="$PROJ/.orch/jobs/j1"; mkdir -p "$J"
start=$(( $(date +%s) - 86400 ))
printf '%s' "$start" > "$J/started_at"; printf 'fa run x' > "$J/cmd"; printf 'working\n' > "$J/log"
touch -d "@$(( start + 65 ))" "$J/log"
out="$( (cd "$PROJ" && "$FA" jobs) 2>&1)"
assert_contains "a died job is DIED" "$out" "DIED"
assert_contains "and ran for as long as its log was written to" "$out" "1m05s"

end_suite
final_report
