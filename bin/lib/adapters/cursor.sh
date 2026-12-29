# cursor.sh - adapter for Cursor's agent CLI.
#
# METERED: like copilot, a depleting monthly allowance - off unless
# FA_ALLOW_METERED=1 and always tried last.
# Auto-routed: no model list (a vendor "Auto" selector), so one pseudo-model.
# Identity: `cursor-agent status` reports the account email.
# Invoke:   cursor-agent -p prompt -f (trusts the dir) --output-format text.

FA_cursor_BINARY="cursor-agent,cursor"
FA_cursor_METERED=1
# 2026-12-29: cursor-agent 2026.11.30 switched itself to the Grok CLI
# ("grok 2.0.31 ... [unified]", recorded in ~/.cursor/grok-switch.json). Its
# help no longer lists -f (invoke passes it), -p is now --single, and status
# says "Not logged in" until `cursor-agent login` ("Sign in to Grok"). This
# lane is out until the adapter is verified against it with a real, metered
# call. The pin stays at the last cursor verified: doctor's "differs" is the
# right warning.
FA_cursor_VERIFIED_VERSION="2026.09.18"
FA_cursor_VERSION_BIN="cursor-agent"
FA_cursor_INSTALL_URL="https://cursor.com/install"
FA_cursor_BIN_DIR=".local/bin"

cursor_identify() {
  command -v cursor-agent >/dev/null 2>&1 || return 0
  local ident="anon" who
  who="$(timeout_no_tty 20 cursor-agent status 2>/dev/null \
    | grep -oE '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+' | head -1 || true)"
  [[ -n "$who" ]] && ident="$(fp "$who")"
  printf 'cursor\x1fcursor\x1fcursor\x1f%s\x1f%s\x1f{"metered":true}\n' \
    "$ident" "cursor:status"
}

cursor_models() { # -> model rows, agent-prefixed (see buckets.sh)
  command -v cursor-agent >/dev/null 2>&1 || return 0
  printf 'cursor\tcursor\tauto\tauto\ttrue\t0\t0\t\n'
}

cursor_caps() { printf 'web,code,reasoning,shell,git,file'; }

# Unverified guess: this project never confirmed cursor-agent's own login
# subcommand (only `status`, `-p`, `--output-format`, `-f` are exercised
# elsewhere). Says so rather than stating a guess as fact.
cursor_login_hint() { printf 'cursor-agent login   (unverified guess at the subcommand - if it errors, just run `cursor-agent` once and follow its own prompt instead)'; }

cursor_invoke() { # $1=model $2=provider $3=prompt ; echoes output, returns rc
  local prompt="$3" rc=0 out=""
  local t="${INVOKE_TIMEOUT:-${ATTEMPT_TIMEOUT:-${PROBE_TIMEOUT:-300}}}"
  # -f trusts the directory (it refuses to run headless otherwise).
  if [[ -n "${FA_WORKDIR:-}" ]]; then
    out="$(cd "$FA_WORKDIR" && timeout_no_tty "$t" cursor-agent -p "$prompt" \
      --output-format text -f </dev/null 2>&1)" || rc=$?
  else
    out="$(timeout_no_tty "$t" cursor-agent -p "$prompt" --output-format text -f \
      </dev/null 2>&1)" || rc=$?
  fi
  printf '%s' "$out"
  return $rc
}