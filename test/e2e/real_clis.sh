#!/usr/bin/env bash
# real_clis.sh - the REAL agent CLIs, driven by fa, against a scripted model on
# loopback.
#
# The offline suite (test/run_all.sh) replaces every CLI with a stub, so it
# proves fa's own logic and nothing about the CLIs: that one still takes the
# flags fa gives it, still works in the folder it is told, still hands the
# prompt over unchanged, and still prints a rate limit in words classify.sh
# reads. pi 1.4.0 broke every real task through a flag while that suite stayed
# green. Here the CLI is real and only the model is not: model_fixture.py
# speaks the OpenAI protocol on 127.0.0.1 and answers by markers in the task.
#
# Nothing leaves the machine and no credential is read. Each CLI gets a
# throwaway HOME whose only provider is the fixture, its own hosted provider is
# turned off, and HTTP(S)_PROXY points at a closed port, so a CLI that reaches
# for the network anyway fails instead of getting there.
#
#   bash test/e2e/real_clis.sh                  # every one installed: opencode kilo pi
#   FA_E2E_AGENTS="pi" bash test/e2e/real_clis.sh
#   FA_E2E_REQUIRE=1 bash test/e2e/real_clis.sh # a CLI that is missing fails (CI)
#
# Not in run_all.sh, which must pass with no CLI installed. CI runs this in
# .github/workflows/real-clis.yml, at each adapter's FA_<agent>_VERIFIED_VERSION.
#
# hermes is not here: its HERMES_HOME holds its own runtime as well as its
# config, so a throwaway one makes it reinstall itself from the network, and
# pointing it at the real one would run the test against the user's Hermes -
# a gateway, its sessions and their credentials.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
export ATTEMPT_TIMEOUT="${ATTEMPT_TIMEOUT:-180}"   # a real CLI starts slower than a stub
source "$REPO/test/harness.sh"
begin_suite "the real agent CLIs, against a scripted model"

T="$(mktemp -d)"; T="$(cd "$T" && pwd -P)"
FX_PID=""
cleanup() {
  [[ -n "$FX_PID" ]] && kill "$FX_PID" 2>/dev/null
  if [[ "${FA_E2E_KEEP:-0}" == 1 ]]; then echo "kept: $T"; else rm -rf "$T"; fi
}
trap cleanup EXIT

# --- the model ---------------------------------------------------------------
python3 -I "$HERE/model_fixture.py" "$T/requests" "$T/port" </dev/null >"$T/fixture.log" 2>&1 &
FX_PID=$!
for _ in $(seq 1 100); do [[ -s "$T/port" ]] && break; sleep 0.1; done
PORT="$(cat "$T/port" 2>/dev/null)"
if [[ -z "$PORT" ]]; then echo "the model fixture did not start:"; cat "$T/fixture.log"; exit 1; fi
# A port nothing listens on: where a CLI's other traffic goes, and fails.
DEAD="$(python3 -I -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()')"
# fa asks the network whether it is up before it blames a model; here the
# fixture answers, or every refusal would read as "network down" (run.sh exit 4).
export NETCHECK_URL="http://127.0.0.1:$PORT/up"

b64() { printf '%s' "$1" | base64 -w0; }
since() { ls "$T/requests" 2>/dev/null | wc -l; }   # requests so far
# Did any request from number $1 on carry $2, byte for byte, in a user message?
model_saw() { # $1=first request $2=text
  python3 -I - "$T/requests" "$1" "$2" <<'PY'
import json, os, sys
d, first, want = sys.argv[1], int(sys.argv[2]), sys.argv[3]
def text(m):
    c = m.get("content")
    return " ".join(p.get("text", "") for p in c if isinstance(p, dict)) if isinstance(c, list) else (c or "")
for f in sorted(os.listdir(d), key=lambda f: int(f[4:-5])):
    if int(f[4:-5]) <= first:
        continue
    body = json.load(open(os.path.join(d, f)))["body"]
    if any(m.get("role") == "user" and want in text(m) for m in body.get("messages") or []):
        sys.exit(0)
sys.exit(1)
PY
}

# --- each CLI's own world: a HOME that knows only the fixture ----------------
cli_home() { # $1=agent -> E_ENV (the environment it runs in), and its config
  local a="$1" h="$T/$1/home" v
  # The harness points every adapter's path variable at /nonexistent, so no
  # suite reads a real credential - and kilo reads KILO_DB itself, as its
  # database. This HOME is already a throwaway one: the CLI gets its defaults.
  E_UNSET=()
  while IFS= read -r v; do E_UNSET+=(-u "$v"); done \
    < <(grep -ohE '^[A-Z][A-Z0-9_]*="\$\{[A-Z][A-Z0-9_]*:-\$HOME/' "$REPO"/bin/lib/adapters/*.sh | cut -d= -f1)
  mkdir -p "$h/.config" "$h/.local/share" "$h/.cache" "$h/.local/state"
  E_ENV=(HOME="$h" XDG_CONFIG_HOME="$h/.config" XDG_DATA_HOME="$h/.local/share"
         XDG_CACHE_HOME="$h/.cache" XDG_STATE_HOME="$h/.local/state"
         HTTP_PROXY="http://127.0.0.1:$DEAD" HTTPS_PROXY="http://127.0.0.1:$DEAD"
         http_proxy="http://127.0.0.1:$DEAD" https_proxy="http://127.0.0.1:$DEAD"
         ALL_PROXY="http://127.0.0.1:$DEAD" NO_PROXY=127.0.0.1,localhost no_proxy=127.0.0.1,localhost
         npm_config_offline=true)
  local provider; provider="$(jq -n --arg u "http://127.0.0.1:$PORT/v1" '{
      npm: "@ai-sdk/openai-compatible", name: "Fixture",
      options: {baseURL: $u, apiKey: "fixture"},
      models: {fixture: {name: "Fixture", cost: {input: 0, output: 0},
                         limit: {context: 200000, output: 32000}}}}')"
  case "$a" in
    opencode)
      mkdir -p "$h/.config/opencode"
      jq -n --argjson p "$provider" '{autoupdate: false, share: "disabled",
        disabled_providers: ["opencode"], provider: {fixture: $p}}' > "$h/.config/opencode/opencode.json"
      E_ENV+=(OPENCODE_DISABLE_AUTOUPDATE=1 OPENCODE_DISABLE_MODELS_FETCH=1) ;;
    kilo)
      mkdir -p "$h/.config/kilo"
      jq -n --argjson p "$provider" '{autoupdate: false, share: "disabled",
        disabled_providers: ["kilo", "opencode"], provider: {fixture: $p}}' > "$h/.config/kilo/kilo.json"
      E_ENV+=(KILO_DISABLE_AUTOUPDATE=1 OPENCODE_DISABLE_AUTOUPDATE=1 OPENCODE_DISABLE_MODELS_FETCH=1) ;;
    pi)
      mkdir -p "$h/.pi/agent"
      jq -n --arg u "http://127.0.0.1:$PORT/v1" '{providers: {fixture: {baseUrl: $u,
        api: "openai-completions", apiKey: "fixture", models: [{id: "fixture",
        contextWindow: 200000, maxTokens: 32000,
        cost: {input: 0, output: 0, cacheRead: 0, cacheWrite: 0}}]}}}' > "$h/.pi/agent/models.json"
      E_ENV+=(PI_CODING_AGENT_DIR="$h/.pi/agent" PI_OFFLINE=1 PI_TELEMETRY=0) ;;
  esac
}

# A registry with one lane, the fixture's model reached through agent $1 - or
# $2, a model the CLI has never heard of.
cli_registry() { # $1=agent [$2=model_arg] ; sets FREE_AGENTS_STATE - call it plainly, never in $( )
  local dir="$T/$1/state"; mkdir -p "$dir"
  jq -n --arg a "$1" --arg m "${2:-fixture/fixture}" '{schema: 1, generated_at: "2026-01-01T00:00:00Z", phantom_routes: [],
    buckets: {("e2e-" + $a + ":fx"): {id: ("e2e-" + $a + ":fx"), provider: "fixture",
      credential_fp: "fx", credential_sources: ["fixture"], reachable_via: [$a], preferred_agent: $a,
      limits: {}, health: {state: "ok", consecutive_failures: 0, cooldown_until: 0, last_used: 0},
      models: [{upstream: "fixture", free: true,
        routes: [{agent: $a, model_arg: $m, provider: "fixture"}],
        probe: {state: "ok", at: null, ms: 1}}]}},
    counts: {buckets: 1, free_models: 1, phantom: 0}}' > "$dir/buckets.json"
  export FREE_AGENTS_STATE="$dir"
}

wallet_state() { jq -r '.buckets[].health.state' "$FREE_AGENTS_STATE/buckets.json"; }

run_cli() { # $1=agent $2=workdir, then run.sh's own arguments -> $rc, $out, $err, $meta
  local a="$1" w="$2"; shift 2
  CALLS=$((CALLS + 1))
  local log="$T/$a/run.$CALLS.err"           # each call's log kept, for FA_E2E_KEEP
  out="$(cd "$T" && env "${E_UNSET[@]}" "${E_ENV[@]}" "$REPO/bin/run.sh" -b "e2e-$a:fx" -w "$w" "$@" 2>"$log")"; rc=$?
  printf '%s' "$out" > "$T/$a/run.$CALLS.out"
  err="$(cat "$log")"
  meta="$(grep -m1 -- '---RUN-META---' <<<"$err" | sed 's/^---RUN-META--- //')"
}

CALLS=0
agents="${FA_E2E_AGENTS:-opencode kilo pi}"
ran=0
for a in $agents; do
  bin="$(command -v "$a" 2>/dev/null)"
  if [[ -z "$bin" ]]; then
    if [[ "${FA_E2E_REQUIRE:-0}" == 1 ]]; then fail "$a is not installed"; else echo "  SKIP: $a is not installed"; fi
    continue
  fi
  ran=$((ran + 1))
  verified="$(grep -oE "FA_${a}_VERIFIED_VERSION=\"[^\"]+\"" "$REPO/bin/lib/adapters/$a.sh" | cut -d'"' -f2)"
  have="$("$bin" --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1)"
  echo "--- $a $have (fa verified $verified) ---"
  mkdir -p "$T/$a"
  cli_home "$a"
  cli_registry "$a"

  # 1. It works where it is told, and the prompt reaches the model unchanged.
  W="$T/$a/work"; mkdir -p "$W"
  task="Write hello.txt. Keep this exactly: «¿Debería decir \"sí\"?» it's \$HOME and \`ls\`
-- a line that starts with dashes
last line"
  n="$(since)"
  run_cli "$a" "$W" "FX_WRITE:hello.txt:$(b64 "hello from $a
") $task"
  assert_eq "$a: a task that writes its file succeeds" "$rc" "0"
  assert_eq "  ...through $a" "$(jq -r '.agent // empty' <<<"$meta" 2>/dev/null)" "$a"
  assert_eq "  ...and the file is in the folder fa named, written by $a's own tool" \
    "$(cat "$W/hello.txt" 2>/dev/null)" "hello from $a"
  assert_true "  ...not where fa was started" '[[ ! -e "$T/hello.txt" ]]'
  assert_true "  ...nor in the CLI's home" '[[ -z "$(find "$T/$a/home" -name hello.txt -print -quit)" ]]'
  assert_true "  ...and the model got the task byte for byte: quotes, accents, \$, a line of dashes" \
    'model_saw "$n" "$task"'

  # 2. What a provider's refusal looks like by the time it reaches fa.
  t0=$SECONDS
  run_cli "$a" "$W" "FX_429 do the work"
  # kilo 7.6.2 retried a 429 for as long as it was let, so fa saw a timeout and
  # never the rate limit: the wallet stayed in, and every model on it hung.
  assert_true "$a: a rate limit comes back from the CLI, not from fa's timeout ($((SECONDS - t0))s)" \
    '[[ $((SECONDS - t0)) -lt 120 ]]'
  # What fa read is on the wallet: RUN-META's state is the whole chain's.
  assert_eq "$a: a rate limit ends the chain, not taken as work" "$rc" "2"
  assert_eq "  ...read as a rate limit, which cools the wallet" "$(wallet_state)" "rate_limited"
  # One refusal can be noise; the second trips the wallet's breaker, for fa's
  # own window - never longer than an hour for a rate limit. kilo's red,
  # \e[91m, once made it 91 minutes.
  run_cli "$a" "$W" "FX_429 do the work"
  left=$(( $(jq -r '.buckets[].health.cooldown_until' "$FREE_AGENTS_STATE/buckets.json") - $(date +%s) ))
  assert_true "  ...a second trips the breaker for fa's own window, not a colour code read as minutes (${left}s)" \
    '[[ "$left" -gt 0 && "$left" -le 3600 ]]'
  cli_registry "$a"                                    # the lane back, for what follows
  run_cli "$a" "$W" "FX_401 do the work"
  assert_eq "$a: a rejected key is read as one" "$(wallet_state)" "auth_error"
  cli_registry "$a"

  # A model the CLI does not know: free models vanish and change names. opencode
  # and kilo print its error in red first, \e[91m, which read as "91 minutes".
  cli_registry "$a" fixture/no-such-model
  run_cli "$a" "$W" "do the work"
  assert_ne "$a: a model it does not know is not taken as work" "$rc" "0"
  left=$(( $(jq -r '.buckets[].models[0].cooldown_until' "$FREE_AGENTS_STATE/buckets.json") - $(date +%s) ))
  assert_true "  ...and the model rests for fa's first window, at most an hour, not 91 minutes (${left}s)" \
    '[[ "$left" -gt 0 && "$left" -le 3600 ]]'
  cli_registry "$a"

  # 3. A worker that asks instead of guessing.
  run_cli "$a" "$W" --ask "FX_ASK decide the ids"
  assert_eq "$a: a worker that asks makes run.sh exit 7" "$rc" "7"
  assert_contains "  ...with its question" "$meta" "Should ids be uuid or int?"

  # 4. A whole plan: in its own copy, its file checked, landed, the decision log read.
  P="$T/$a/project"; mkdir -p "$P/.orch"
  printf 'mode: strict\n' > "$P/.orch/config.yaml"
  printf 'notes\n' > "$P/notes.txt"
  decision="Every id is a uuid - decided $a"
  printf '# Decisions\n\n- %s\n' "$decision" > "$P/.orch/decisions.md"
  jq -n --arg p "FX_WRITE:greeting.txt:$(b64 "hi from the plan
") write greeting.txt" \
    '{tasks: [{id: "greet", prompt: $p, deps: [], files: ["greeting.txt"], category: "general"}]}' \
    > "$P/.orch/tasks.json"
  git -C "$P" init -q -b main
  git -C "$P" config user.name t; git -C "$P" config user.email t@t
  git -C "$P" add -A; git -C "$P" commit -qm init
  n="$(since)"
  pout="$(cd "$P" && env "${E_UNSET[@]}" "${E_ENV[@]}" TASK_RETRIES=0 timeout 600 "$REPO/bin/orch.sh" run </dev/null 2>&1)"; prc=$?
  assert_eq "$a: a plan of one task runs to the end" "$prc" "0"
  assert_eq "  ...its declared file checked and landed on your branch" \
    "$(git -C "$P" show main:greeting.txt 2>/dev/null)" "hi from the plan"
  # A write into your folder would be there still, or would have stopped the
  # landing: an untracked greeting.txt blocks the merge that brings it.
  assert_eq "  ...built in its own copy: your folder holds only what landed" \
    "$(git -C "$P" status --porcelain --untracked-files=all -- . ':!.orch')" ""
  assert_true "  ...and the model was given the decision log" 'model_saw "$n" "$decision"'
  [[ "$prc" == 0 ]] || printf '%s\n' "$pout" | tail -15 | sed 's/^/    /'
done

if [[ "$ran" == 0 && "${FA_E2E_REQUIRE:-0}" != 1 ]]; then
  echo "  (none of $agents is installed: nothing to test)"
fi
end_suite
final_report
