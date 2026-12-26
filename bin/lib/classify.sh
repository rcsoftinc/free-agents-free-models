# classify.sh - the single error taxonomy. Source, do not execute.
#
# Exit codes from these CLIs are not trustworthy: hermes returns 0 on HTTP 404
# and on a billing refusal, and opencode has been observed exiting 0 on credit
# errors. Classification is therefore CONTENT-first, with rc used only to catch
# a kill.
#
# Attribution is the point of this file. Each state says WHO is at fault, which
# decides what may be written to the learning store:
#
#   state             attributable to   effect
#   ----------------------------------------------------------------------
#   ok                model+bucket      success stats, bucket healthy
#   rate_limited      BUCKET            bucket cooldown (breaker)
#   no_credits        BUCKET            bucket cooldown, long
#   auth_error        BUCKET            bucket cooldown, long
#   opt_in_required   BUCKET            out until a probe answers, no cooldown:
#                                       a person turns a setting on first
#   context_overflow  neither           caller's prompt is too big; retry smaller
#   timeout           MODEL             model cooldown only
#   dead              MODEL             model cooldown, long
#   local_network     NOBODY            record NOTHING, retry after connectivity
#
# local_network is the one that protects the learning store: a failure we caused
# is not evidence about anyone's model, and a minute of bad wifi must not bench
# good models for three days.

# classify_ex echoes "state<TAB>matched", where matched is yes|no.
#
# "no" means NOTHING in the taxonomy recognised the text and it fell through to
# the default. That is the single most valuable signal this tool produces: every
# real classification bug found so far - a billing refusal read as dead, a model
# 404 read as an auth failure that cooled a whole wallet - was invisible because
# the default is silent and the text was discarded.
#
# classify() is a thin wrapper so existing callers and the self-test are unchanged.
classify() { classify_ex "$1" "${2:-}" | cut -f1; }

# A CLI's terminal codes, gone: opencode and kilo colour their output even with
# no terminal, and the number in a code read as a retry window. An error that
# opens in red - opencode's for a model it does not know, "\e[91m\e[1mError:" -
# rested the model 91 minutes in place of fa's own window, every time, so a
# blip waited nine times too long and a vanished model never backed off
# (test/e2e/real_clis.sh found it). A reset, \e[0m, read as 0 and was ignored.
strip_ansi() { sed $'s/\e\\[[0-9;?]*[A-Za-z]//g'; }

classify_ex() { # $1=rc $2=output -> state<TAB>matched
  local rc="${1:-0}" t
  t="$(printf '%s' "${2:-}" | strip_ansi | tr '[:upper:]' '[:lower:]')"

  if printf '%s' "$t" | grep -qE 'could not resolve host|name or service not known|network is unreachable|no route to host|connection refused|temporary failure in name resolution|ssl connect error|tls handshake|connection reset by peer'; then
    printf 'local_network\tyes\n'; return
  fi

  # A worker its own agent refused did nothing, whatever it exits with: agy prints
  # this and exits 0 when headless mode meets a tool it may not approve.
  if printf '%s' "$t" | grep -qE 'headless mode cannot prompt'; then
    printf 'dead\tyes\n'; return
  fi

  # A setting on the ACCOUNT stands between this credential and the free models
  # it lists: opencode's console refuses every free model until "Allow free
  # endpoints that train on request data" is on, OpenRouter's privacy page the
  # same for endpoints that train on prompts ("no endpoints found matching your
  # data policy"). The wallet's, since every free model on it fails the same
  # way - but no cooldown mends it: a person turns the setting on, then a probe
  # lets the wallet back in (common.sh wallet_answered_pred). Ahead of the
  # model-scope rules because the wording is unmistakable and no model-scope
  # message carries it. Until now it fell to the default, dead, and the one
  # line that said what to do was discarded with the rest of the output.
  if printf '%s' "$t" | grep -qE 'train on request data|allow free endpoints|matching your data policy|enable prompt training'; then
    printf 'opt_in_required\tyes\n'; return
  fi

  # MODEL-SCOPE FIRST. These messages arrive carrying an HTTP status that belongs
  # to a different category - "HTTP 401: Model x-preview-f-free is not supported"
  # is a statement about one MODEL, not about the credential. Matching 401 first
  # would cool the entire wallet for 24h because one model is unsupported, which
  # is the single most expensive misclassification available here.
  # "not supported" alone also matches wallet-scope text like "This
  # authentication method is not supported for this endpoint" - requiring
  # "model" nearby keeps this rule scoped to what its own comment above
  # describes, so a real credential/account fault is not misread as a
  # single unsupported model and left unattributed to the wallet.
  if printf '%s' "$t" | grep -qE 'model.{0,40}not supported|unknown model|no such model|does not exist|model .* not found|invalid model'; then
    printf 'dead\tyes\n'; return
  fi
  # Not available to THIS credential, said of one model: kilo's gateway models
  # that want a Kilo sign-in, an OpenRouter endpoint the account's guardrail
  # excludes, a paid model a free key is told to switch away from. The wallet
  # is fine for every other model, so these park the model, never the wallet
  # - read as a credit or sign-in fault they would cool a working wallet over
  # one model it was never going to get. (Seen 25 times as unclassified, each
  # defaulting to dead anyway; now said so, and no longer a finding.)
  if printf '%s' "$t" | grep -qE 'need to sign in|sign in to use this model|guardrail restrictions|switch to a free model|add credits to continue|requires more credits'; then
    printf 'dead\tyes\n'; return
  fi

  # Account-wide free-tier exhaustion. This is a WALLET fault and must trip the
  # breaker: every other model on the same account will fail identically, so
  # walking them one at a time is pure waste. Note these messages say neither
  # "429" nor "insufficient balance".
  if printf '%s' "$t" | grep -qE 'free usage exceeded|usage exceeded|subscribe to|upgrade to continue|free tier.*exceeded|daily limit reached'; then
    printf 'no_credits\tyes\n'; return
  fi

  # "try again later" and "overloaded" alone are generic retry language that
  # a transient upstream blip uses too (see provider_error below, whose own
  # comment says exactly this must NOT cool the wallet) - moved there instead
  # of matched here first.
  if printf '%s' "$t" | grep -qE '429|rate.?limit|too many requests|temporarily rate-limited|in-flight requests'; then
    printf 'rate_limited\tyes\n'; return
  fi
  if printf '%s' "$t" | grep -qE 'insufficient balance|model access is unavailable|subscribe or add credits|exceed your available credits|quota|billing|payment required|402'; then
    printf 'no_credits\tyes\n'; return
  fi
  if printf '%s' "$t" | grep -qE 'unauthorized|forbidden|invalid api key|authentication|401|403'; then
    printf 'auth_error\tyes\n'; return
  fi
  # Bare "too large" also matches a transport/payload-size error like "HTTP
  # 413: Request body too large, reduce payload size" - unrelated to the
  # PROMPT being too big for the model's context window. Requiring a
  # context/token/prompt word nearby keeps this rule about what its own
  # state name promises.
  if printf '%s' "$t" | grep -qE 'context length|maximum context|token limit exceeded|(prompt|input|context|tokens?).{0,20}too large|too large.{0,20}(context|tokens?)'; then
    printf 'context_overflow\tyes\n'; return
  fi

  # A gateway failing upstream is usually transient and says nothing about the
  # model's health - parking it for 72h like a genuinely dead model throws away a
  # working endpoint over a blip. Short cooldown instead.
  if printf '%s' "$t" | grep -qE 'upstream request failed|provider returned error|upstream error|bad gateway|service unavailable|50[234]|try again later|overloaded|unexpected server error|internal server error|unknownerror|finish_reason: error'; then
    printf 'provider_error\tyes\n'; return
  fi

  if printf '%s' "$t" | grep -qE 'not found|404'; then
    printf 'dead\tyes\n'; return
  fi
  # 124 = timeout(1) killed it, 143 = SIGTERM. A hang is the model's fault.
  if [[ "$rc" == "124" || "$rc" == "143" ]]; then printf 'timeout\tyes\n'; return; fi
  [[ "$rc" == "0" ]] && { printf 'ok\tyes\n'; return; }
  # Nothing matched. Still classified as dead - the safe default, unchanged - but
  # now flagged so the caller can keep the evidence.
  printf 'dead\tno\n'
}

# Providers often state their own retry window ("retrying in 3h 53m",
# "try again in 45 seconds"). An advertised window beats any guess we could make:
# retrying earlier just burns an attempt, and later wastes the lane.
retry_after_secs() { # $1=output -> seconds, or empty
  local t h m sec
  t="$(printf '%s' "${1:-}" | strip_ansi | tr '[:upper:]' '[:lower:]')"
  h="$(printf '%s' "$t" | grep -oE '(retry|retrying|try again)[^0-9]{0,12}([0-9]+) ?h' | grep -oE '[0-9]+' | head -1)"
  m="$(printf '%s' "$t" | grep -oE '([0-9]+) ?m(in|inutes?)?\b' | grep -oE '[0-9]+' | head -1)"
  sec="$(printf '%s' "$t" | grep -oE 'retry-after[^0-9]{0,4}([0-9]+)' | grep -oE '[0-9]+' | head -1)"
  if [[ -n "$h" || -n "$m" ]]; then
    printf '%s' "$(( ${h:-0} * 3600 + ${m:-0} * 60 ))"
  elif [[ -n "$sec" ]]; then
    printf '%s' "$sec"
  fi
}

# The provider's own words, one line, for a person to read: the first line of
# the output that names an error, else its first line with any text. Colour
# codes stripped, whitespace collapsed, cut at 300 characters. A probe used to
# keep only the state it classified the output into, and the one line that said
# what to do about it ("Turn on ... at <url>") was discarded with the rest, so
# the only way to learn why a wallet was out was to run its CLI by hand. Not
# redacted here: the callers pass it through findings.sh's redact before it is
# written anywhere, since a provider can echo a key back.
error_excerpt() { # $1=output -> one line, or empty
  printf '%s\n' "${1:-}" | strip_ansi | tr -d '\r' \
    | awk '{ gsub(/[ \t]+/, " "); sub(/^ /, ""); sub(/ $/, "") }
           NF && first == "" { first = $0 }
           NF && hit == "" && tolower($0) ~ /error|fail|denied|refus|invalid|exceed|limit|unauthori|forbidden|not found|unavailable|require|credit|sign in|quota|policy|turn on|enable/ { hit = $0 }
           END { s = (hit != "" ? hit : first); if (length(s) > 300) s = substr(s, 1, 297) "..."; print s }'
}

# Is this state the WALLET's fault? Only these may trip the bucket breaker.
# opt_in_required is held by state, not by time (cooldown_for gives it none,
# common.sh's wallet_answered_pred keeps it out): a setting nobody has turned
# on does not wear off.
is_bucket_fault() {
  case "$1" in rate_limited|no_credits|auth_error|opt_in_required) return 0 ;; *) return 1 ;; esac
}

# Cooldown seconds per state, ESCALATING with consecutive failures.
#
# A first failure is treated as possibly transient, however severe it looks. This
# matters: a single 401 blip was observed benching a healthy 21-model wallet for
# 24h, and the wallet answered fine seconds later. A genuinely bad key or an empty
# balance re-fails immediately and escalates to the long window on its own, so
# nothing is lost by starting short - while a blip costs minutes instead of a day.
#
# Escalation: attempt 1 -> base, 2 -> base x4, 3+ -> the long window, capped.
cooldown_for() { # $1=state $2=consecutive_failures(optional, default 1) -> seconds
  local state="$1" n="${2:-1}" base cap
  case "$state" in
    rate_limited)     base="${COOLDOWN_RATE_LIMITED:-900}";   cap="${CAP_RATE_LIMITED:-3600}" ;;   # 15m -> 1h
    no_credits)       base="${COOLDOWN_NO_CREDITS:-1800}";    cap="${CAP_NO_CREDITS:-86400}" ;;    # 30m -> 24h
    auth_error)       base="${COOLDOWN_AUTH_ERROR:-900}";     cap="${CAP_AUTH_ERROR:-86400}" ;;    # 15m -> 24h
    timeout)          base="${COOLDOWN_TIMEOUT:-600}";        cap="${CAP_TIMEOUT:-3600}" ;;
    provider_error)   base="${COOLDOWN_PROVIDER_ERROR:-600}"; cap="${CAP_PROVIDER_ERROR:-3600}" ;;
    dead)             base="${COOLDOWN_DEAD:-3600}";          cap="${CAP_DEAD:-259200}" ;;         # 1h -> 72h
    # Held by STATE until a probe answers (common.sh): a setting nobody has
    # turned on does not wear off, and a timer would only put the wallet back
    # in the lane count to fail the same way.
    opt_in_required)  echo 0; return ;;
    context_overflow) echo 0; return ;;
    *)                echo 0; return ;;
  esac
  [[ "$n" -lt 1 ]] && n=1
  local secs="$base" i
  # Escalate x4 per consecutive failure until the cap is reached, not a fixed
  # 3 doublings (x64 max) - that bound sat below the ratio auth_error (needs
  # x96) and dead (needs x72) actually need to ever reach their configured
  # cap, so a persistently bad credential or a genuinely dead model was
  # retried hours sooner than the tuned constants intended, however many
  # times it kept failing. Breaking once the cap is hit avoids growing $secs
  # without bound for a very large $n.
  for ((i=1; i<n; i++)); do
    secs=$((secs * 4))
    [[ "$secs" -ge "$cap" ]] && break
  done
  [[ "$secs" -gt "$cap" ]] && secs="$cap"
  echo "$secs"
}

# Cheap connectivity check, used to tell "our network died" from "their API died"
# before anything is written to the learning store.
network_up() {
  curl -sS --max-time 8 -o /dev/null "${NETCHECK_URL:-https://cloudflare.com/cdn-cgi/trace}" 2>/dev/null
}

# --- self-test -----------------------------------------------------------
# Run: bash bin/lib/classify.sh --self-test
# Cases marked (D3) are real outputs observed from these CLIs, where the exit
# code said success and only the text revealed the failure.
_ct() { # rc, text, expected
  local got; got="$(classify "$1" "$2")"
  if [[ "$got" == "$3" ]]; then printf '  ok   %-16s %s\n' "$3" "${2:0:46}"
  else printf '  FAIL %-16s got=%-16s %s\n' "$3" "$got" "${2:0:46}"; return 1; fi
}

# Like _ct, and the text must be RECOGNISED by a rule (matched=yes), not fall
# through to the default - which is also "dead", so for a dead case _ct alone
# cannot tell a rule from its absence.
_ck() { # rc, text, expected
  local got; got="$(classify_ex "$1" "$2")"
  if [[ "$got" == "$3"$'\t'"yes" ]]; then printf '  ok   %-16s %s\n' "$3" "${2:0:46}"
  else printf '  FAIL %-16s got=%-20s %s\n' "$3" "${got/$'\t'/,}" "${2:0:46}"; return 1; fi
}

classify_self_test() {
  local fails=0
  echo "classify() self-test"
  _ct 0 "OK"                                                   ok               || fails=1
  _ct 1 "HTTP 429 Too Many Requests"                           rate_limited     || fails=1
  _ct 0 "provider is temporarily rate-limited upstream"        rate_limited     || fails=1
  # (D3) hermes exits 0 while refusing on billing
  _ct 0 "model access is unavailable. Subscribe or add credits" no_credits      || fails=1
  _ct 0 "Unauthorized: Insufficient balance"                   no_credits       || fails=1
  _ct 1 "401 Unauthorized"                                     auth_error       || fails=1
  _ct 1 "context length exceeded"                              context_overflow || fails=1
  # (D3) hermes exits 0 on an unknown model; (D6) a missing --provider looks identical
  _ct 0 "HTTP 404: Model 'x' not found."                       dead             || fails=1
  # (D3) hermes: free period ended for a model — model-level, not wallet
  _ct 0 "HTTP 404: This model's free period has ended. Please select a different model to continue!" dead || fails=1
  # (D2) a malformed invocation must not be mistaken for a dead model's fault
  _ct 2 "hermes: error: unrecognized arguments: list"          dead             || fails=1
  _ct 0 "jetski: no output produced - a tool required the \"command\" permission that headless mode cannot prompt for" dead || fails=1
  _ct 124 ""                                                   timeout          || fails=1
  _ct 143 ""                                                   timeout          || fails=1
  # the store-protecting cases: ours, not theirs
  _ct 1 "curl: (6) Could not resolve host: openrouter.ai"      local_network    || fails=1
  _ct 1 "Connection refused"                                   local_network    || fails=1
  _ct 1 "Temporary failure in name resolution"                 local_network    || fails=1
  # precedence: a rate-limit mentioning a model must not read as 'dead'
  _ct 1 "429 rate limit on model not found in pool"            rate_limited     || fails=1
  # precedence: wallet-scope "not supported" text without a model name must
  # not read as a single unsupported model (it would leave the wallet fault
  # unattributed and every model on it gets walked one by one for nothing).
  _ct 1 "HTTP 401: This authentication method is not supported for this endpoint" \
                                                                auth_error       || fails=1
  # real (kilo, every nightly refresh from 2026-11-26): an expired stored
  # sign-in, on the anonymous gateway lane as well as the keyed one.
  _ct 1 "Error: Your authentication token is invalid. Please sign in again." \
                                                                auth_error       || fails=1
  # precedence: generic "please retry" language must not read as a wallet-
  # wide rate limit - it says nothing about whether the wallet's quota is
  # exhausted, only that this one call had a transient upstream hiccup.
  _ct 1 "Service temporarily down, try again later"            provider_error   || fails=1
  _ct 1 "Error 503: The model is overloaded. Please retry your request" \
                                                                provider_error   || fails=1
  # precedence: a payload/transport size error is not the PROMPT being too
  # big for the model's context window - scoring it as context_overflow
  # would silently deflate a model that was never actually asked anything.
  _ct 1 "HTTP 413: Request body too large, reduce payload size" dead            || fails=1
  _ct 1 "Error: your prompt is too large for this model's context window" \
                                                                context_overflow || fails=1

  echo "real messages observed in the wild"
  # A gateway blip, not a dead model - 72h would discard a working endpoint.
  _ct 1 "Error from provider (Console): Upstream request failed: [404] Provider returned error" \
                                                               provider_error   || fails=1
  # Account-wide free-tier exhaustion. Says neither "429" nor "insufficient
  # balance", yet every other model on the account will fail the same way.
  _ct 1 "Free usage exceeded, subscribe to Go [retrying in 3h 53m attempt #1]" \
                                                               no_credits       || fails=1
  _ct 1 "Unauthorized: Insufficient balance"                   no_credits       || fails=1
  # Carries a 401 but is a statement about ONE MODEL. Reading the status first
  # would cool the whole wallet for 24h because one model is unsupported.
  _ct 1 "HTTP 401: Model x-preview-f-free is not supported"    dead             || fails=1
  # ... while a real credential failure must still condemn the wallet.
  _ct 1 "HTTP 401 Unauthorized: invalid api key"               auth_error       || fails=1
  # One model this credential does not get, on a wallet that is otherwise
  # fine: kilo's gateway models behind a Kilo sign-in, an endpoint the
  # account's OpenRouter guardrail excludes, a paid model met with a free key.
  # Each parks the model; none may cool the wallet.
  _ck 1 "Error: You need to sign in to use this model."        dead             || fails=1
  _ck 1 "Error: 0 endpoints out of 1 requested are available matching your guardrail restrictions" \
                                                                dead             || fails=1
  _ck 1 "Error: Add credits to continue, or switch to a free model" dead         || fails=1
  _ck 1 "Error: This request requires more credits, or fewer max_tokens. You requested up to 32000 tokens" \
                                                                dead             || fails=1
  # A gateway's own 500 and a provider that errored mid-answer: transient,
  # a short park - not 72h for a working endpoint.
  _ck 1 '{"name":"UnknownError","data":{"message":"Unexpected server error. Check server logs for details."}}' \
                                                                provider_error   || fails=1
  _ck 1 "Provider finish_reason: error"                         provider_error   || fails=1
  # A setting on the account standing between the credential and every free
  # model it lists: the wallet's, and no cooldown mends it.
  _ck 1 'Error: Free models may train on request data. Turn on "Allow free endpoints that train on request data" at https://opencode.ai/console/org_x/settings/privacy#training to use them.' \
                                                                opt_in_required  || fails=1
  _ck 1 "No endpoints found matching your data policy (Free model publication). Configure: https://openrouter.ai/settings/privacy" \
                                                                opt_in_required  || fails=1

  echo "the provider's own words (what a probe keeps)"
  local ex
  ex="$(error_excerpt "$(printf '\033[0m\n> build · beam-free\n\033[0m\n\033[91m\033[1mError: \033[0mFree models may train on request data. Turn it on.\n')")"
  [[ "$ex" == "Error: Free models may train on request data. Turn it on." ]] \
    && echo "  ok   the error line, colour codes stripped, not the banner above it" \
    || { echo "  FAIL excerpt: '$ex'"; fails=1; }
  ex="$(error_excerpt $'  some   text\n\nmore')"
  [[ "$ex" == "some text" ]] \
    && echo "  ok   no error line: the first line with text, whitespace collapsed" \
    || { echo "  FAIL excerpt: '$ex'"; fails=1; }
  [[ -z "$(error_excerpt $'\n  \n')" ]] \
    && echo "  ok   nothing said, nothing kept" || { echo "  FAIL excerpt of nothing"; fails=1; }
  ex="$(error_excerpt "$(printf 'error %0400d' 0)")"
  [[ ${#ex} -eq 300 && "$ex" == *... ]] \
    && echo "  ok   cut at 300 characters" || { echo "  FAIL excerpt length ${#ex}"; fails=1; }

  echo "advertised retry windows"
  [[ "$(retry_after_secs 'retrying in 3h 53m attempt #1')" == "13980" ]] \
    && echo "  ok   parsed 3h 53m as 13980s" || { echo "  FAIL 3h53m"; fails=1; }
  [[ "$(retry_after_secs 'please try again in 45 minutes')" == "2700" ]] \
    && echo "  ok   parsed 45 minutes"       || { echo "  FAIL 45m"; fails=1; }
  [[ -z "$(retry_after_secs 'no window mentioned here')" ]] \
    && echo "  ok   no window -> no hint"    || { echo "  FAIL spurious hint"; fails=1; }
  # What opencode prints for a model it does not know: its red is not 91 minutes.
  [[ -z "$(retry_after_secs $'\e[91m\e[1mError: \e[0m{\n  "name": "UnknownError"')" ]] \
    && echo "  ok   a colour code is not a window" || { echo "  FAIL colour code read as a window"; fails=1; }
  [[ "$(retry_after_secs $'\e[91mError: \e[0mtry again in 45 minutes')" == "2700" ]] \
    && echo "  ok   a window in colour still counts" || { echo "  FAIL coloured window"; fails=1; }

  echo "cooldown escalation (a first failure must not bench a wallet for a day)"
  [[ "$(cooldown_for auth_error 1)" -le 1800 ]] \
    && echo "  ok   first auth_error <= 30min" || { echo "  FAIL first auth_error too long"; fails=1; }
  [[ "$(cooldown_for auth_error 4)" -ge 3600 ]] \
    && echo "  ok   repeated auth_error escalates" || { echo "  FAIL no escalation"; fails=1; }
  [[ "$(cooldown_for no_credits 1)" -lt "$(cooldown_for no_credits 3)" ]] \
    && echo "  ok   no_credits escalates with repeats" || { echo "  FAIL"; fails=1; }
  [[ "$(cooldown_for local_network 9)" == "0" ]] \
    && echo "  ok   local_network never cools, however many times" || { echo "  FAIL"; fails=1; }
  # The cap must be REACHABLE, not just "escalated some" - auth_error needs a
  # x96 ratio and dead needs x72 to ever hit their configured cap; a fixed
  # x64 ceiling on the escalation loop looked like it worked (it clears the
  # weak >=3600 check above) while permanently falling short of both.
  [[ "$(cooldown_for auth_error 20)" == "$(( ${CAP_AUTH_ERROR:-86400} ))" ]] \
    && echo "  ok   auth_error escalation reaches its configured cap" \
    || { echo "  FAIL auth_error never reaches its cap"; fails=1; }
  [[ "$(cooldown_for dead 20)" == "$(( ${CAP_DEAD:-259200} ))" ]] \
    && echo "  ok   dead escalation reaches its configured cap" \
    || { echo "  FAIL dead never reaches its cap"; fails=1; }

  echo "unknown-text detection (the signal findings are built on)"
  [[ "$(classify_ex 1 "HTTP 429 rate limit" | cut -f2)" == "yes" ]] \
    && echo "  ok   a recognised message reports matched=yes" || { echo "  FAIL"; fails=1; }
  [[ "$(classify_ex 1 "Flurgle bimble wozzat 7" | cut -f2)" == "no" ]] \
    && echo "  ok   an unrecognised message reports matched=no" || { echo "  FAIL"; fails=1; }
  [[ "$(classify_ex 1 "Flurgle bimble wozzat 7" | cut -f1)" == "dead" ]] \
    && echo "  ok   and is still classified dead - behaviour unchanged" || { echo "  FAIL"; fails=1; }
  [[ "$(classify_ex 0 "OK" | cut -f2)" == "yes" ]] \
    && echo "  ok   success is never reported as unknown" || { echo "  FAIL"; fails=1; }

  echo "attribution"
  is_bucket_fault rate_limited && echo "  ok   rate_limited blames the wallet"   || { echo "  FAIL"; fails=1; }
  is_bucket_fault timeout      && { echo "  FAIL timeout must not blame the wallet"; fails=1; } \
                               || echo "  ok   timeout blames the model only"
  is_bucket_fault local_network && { echo "  FAIL network must blame nobody"; fails=1; } \
                                || echo "  ok   local_network blames nobody"
  [[ "$(cooldown_for local_network)" == "0" ]] && echo "  ok   local_network has no cooldown" \
                                               || { echo "  FAIL"; fails=1; }
  is_bucket_fault opt_in_required && echo "  ok   opt_in_required blames the wallet" || { echo "  FAIL"; fails=1; }
  [[ "$(cooldown_for opt_in_required 5)" == "0" ]] \
    && echo "  ok   opt_in_required has no cooldown: held until a probe answers" || { echo "  FAIL"; fails=1; }
  [[ $fails -eq 0 ]] && echo "PASS" || { echo "FAIL"; return 1; }
}

# Guarded as an `if`, not `[[ ]] && cmd`: when this file is SOURCED under
# `set -e`, a trailing && whose test is false returns 1 and aborts the caller.
if [[ "${BASH_SOURCE[0]}" == "${0}" && "${1:-}" == "--self-test" ]]; then
  classify_self_test
fi
