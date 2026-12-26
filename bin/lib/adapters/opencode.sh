# opencode.sh - adapter for the opencode CLI.
#
# Identity: ~/.local/share/opencode/auth.json (api-key entries, e.g. opencode
#   account, openrouter).
# Models:   `opencode models --verbose` - shared parser with kilo, in
#   buckets.sh (models_from_verbose), which owns the discovery machinery.
#   Opencode also hosts its own zen models (providerID=opencode) — these form
#   a separate bucket since they need no credential (like kilo:anon).
# Invoke:   opencode run -m model, the prompt on stdin; contained with --dir
#   when a workdir is given (FA_WORKDIR). Not as an argument: opencode quotes
#   an argument holding a space and escapes its quotes, so the model read
#   "...say \"sí\"..." for ...say "sí"... (test/e2e/real_clis.sh). Stdin
#   reaches it byte for byte, and has no 128 KiB limit per argument.

OPENCODE_AUTH="${OPENCODE_AUTH:-$HOME/.local/share/opencode/auth.json}"

FA_opencode_BINARY="opencode"
FA_opencode_METERED=0
FA_opencode_VERIFIED_VERSION="1.18.33"
FA_opencode_VERSION_BIN="opencode"
FA_opencode_INSTALL_URL="https://opencode.ai/install"
FA_opencode_BIN_DIR=".opencode/bin"

opencode_identify() { # -> identity rows (see buckets.sh for the schema)
  command -v opencode >/dev/null 2>&1 || return 0
  # Always emit an identity for opencode's own zen models — they need no
  # credential and are available even without an auth file (like kilo:anon).
  # Ident "zen" distinguishes this from credential-backed opencode buckets.
  printf 'opencode\x1fopencode\x1fopencode\x1fzen\x1fopencode:anonymous\x1f{}\n'
  if [[ -f "$OPENCODE_AUTH" ]]; then
    local provider key
    while IFS=$'\x1f' read -r provider key; do
      [[ -z "$provider" ]] && continue
      printf 'opencode\x1f%s\x1f%s\x1f%s\x1fopencode:auth.json\x1f{}\n' \
        "$provider" "$provider" "$(fp "$key")"
    done < <(jq -r 'to_entries[] | [.key, (.value.key // .value.apiKey // .value.access // "")] | join("\u001f")' "$OPENCODE_AUTH" 2>/dev/null)
  fi
}

opencode_models() { # -> model rows, agent-prefixed (see buckets.sh)
  command -v opencode >/dev/null 2>&1 || return 0
  models_from_verbose opencode | sed 's/^/opencode\t/'
}

opencode_caps() { printf 'code,reasoning,shell,git,file'; }

# Verified (docs/SETUP.md): its own interactive login, per provider.
opencode_login_hint() { printf 'opencode auth login   (its own account or an OpenRouter key; or OPENCODE_OPENROUTER_KEY in keys.env)'; }

opencode_provision_key() { # $1=provider (default openrouter) $2=key -> 0 on success
  local provider="${1:-openrouter}" key="${2:-}"
  [[ -z "$key" ]] && return 1
  json_merge_file "$OPENCODE_AUTH" '.[$p] = {"type":"api","key":$k}' \
    --arg p "$provider" --arg k "$key"
}

opencode_invoke() { # $1=model $2=provider $3=prompt ; echoes output, returns rc
  local model="$1" prompt="$3" rc=0 out=""
  local t="${INVOKE_TIMEOUT:-${ATTEMPT_TIMEOUT:-${PROBE_TIMEOUT:-300}}}"
  if [[ -n "${FA_WORKDIR:-}" ]]; then
    out="$(printf '%s' "$prompt" | timeout_no_tty "$t" opencode run --dir "$FA_WORKDIR" -m "$model" \
      2>&1)" || rc=$?
  else
    out="$(printf '%s' "$prompt" | timeout_no_tty "$t" opencode run -m "$model" 2>&1)" || rc=$?
  fi
  printf '%s' "$out"
  return $rc
}