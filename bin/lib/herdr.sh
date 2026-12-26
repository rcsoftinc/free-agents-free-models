# herdr.sh - what fa shows inside herdr. Sourced by common.sh.
#
# Inside herdr (HERDR_ENV=1, the herdr CLI on PATH), a background job gets a tab of
# its own, and so does each task of a dispatch. A tab streams the job's log (fa jobs
# --follow), and it and herdr's sidebar name the agent working in it, with its state.
# A notification says how a job ended.
#
# A view and nothing more. Agents still run in the background with no terminal, so
# herdr cannot recognize them itself, and fa reports them by name instead. The job
# runs exactly as it does anywhere else, so closing a tab stops nothing, and every
# herdr call is best-effort and time-boxed: herdr failing must never fail, or stall, a
# job or the coordinator that started it. FA_HERDR=0 turns it all off. bin/fa runs
# under set -e, so a read of a file that may be missing here needs its || true.
#
# A view is a folder holding what fa opened for one thing: the job's own folder, or
# tasks/<id> under it for a task. FA_HERDR_VIEW says which one the current work is in.
# Where herdr comes from, for setup.sh's offer (bin/lib/install.sh) and doctor's
# note. Not an agent and not a dependency - fa runs the same without it, with no
# tabs - so setup offers it, and FA_AUTO_INSTALL=1 leaves it out unless
# FA_INSTALL_HERDR=1 says so. The vendor's own script, which puts the binary in
# ~/.local/bin: what put herdr 0.9.5 on the machine this was written on, read on
# 2026-11-17.
FA_OPTIONAL_TOOLS=(herdr)
FA_herdr_BINARY="herdr"
FA_herdr_INSTALL_URL="https://herdr.dev/install.sh"
FA_herdr_INSTALL_SHELL="sh"
FA_herdr_BIN_DIR=".local/bin"
FA_herdr_WHY="inside it, every job gets a tab"

herdr_on() { [[ "${HERDR_ENV:-}" == 1 && "${FA_HERDR:-1}" != 0 ]] && have herdr; }

# Its JSON on stdout, or nothing - within FA_HERDR_TIMEOUT seconds per call, so
# a hung herdr server costs a detach a few seconds, never the coordinator.
hcall() { timeout "${FA_HERDR_TIMEOUT:-5}" herdr "$@" 2>/dev/null; }

herdr_fa() { printf '%q' "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/fa"; }

herdr_open_view() { # $1=view folder $2=command to run there -> records the tab, or nothing
  local view="$1" follow="$2" out pane tab where=()
  [[ -n "${HERDR_WORKSPACE_ID:-}" ]] && where=(--workspace "$HERDR_WORKSPACE_ID")
  out="$(hcall tab create "${where[@]}" --cwd "$PWD" --label "fa $(basename "$view")" --no-focus)" || return 0
  pane="$(jq -r '.result.root_pane.pane_id // empty' <<<"$out" 2>/dev/null || true)"
  tab="$(jq -r '.result.tab.tab_id // empty' <<<"$out" 2>/dev/null || true)"
  [[ -n "$pane" ]] || return 0
  mkdir -p "$view"
  printf '%s\n' "$pane" > "$view/herdr_pane"
  printf '%s\n' "$tab" > "$view/herdr_tab"
  hcall pane run "$pane" "$follow" >/dev/null
  return 0
}

herdr_open_job() { # $1=job folder
  herdr_open_view "$1" "$(herdr_fa) jobs --follow $(basename "$1")"
}

# The calling task's own tab, when it runs inside a background job. A task put back
# in the queue keeps the one it had. With no tab, the task must not fall back on the
# job's view, or tasks running side by side would keep relabelling the plan's tab.
herdr_open_task() { # $1=task id
  [[ -n "${FA_LIVE_LOG:-}" ]] && herdr_on || return 0
  local job view
  job="$(dirname "$FA_LIVE_LOG")"; view="${job}/tasks/$1"
  [[ -s "$view/herdr_pane" ]] ||
    herdr_open_view "$view" "$(herdr_fa) jobs --follow $(basename "$job") $(printf '%q' "$1")"
  if [[ -s "$view/herdr_pane" ]]; then export FA_HERDR_VIEW="$view"; else unset FA_HERDR_VIEW; fi
  return 0
}

# The agent the current work just started: its name in the sidebar and on the tab.
# Each attempt calls this, so a fallback to another agent shows.
herdr_agent_working() { # $1=agent
  [[ -n "${FA_HERDR_VIEW:-}" ]] && herdr_on || return 0
  local pane name
  pane="$(cat "$FA_HERDR_VIEW/herdr_pane" 2>/dev/null || true)"
  [[ -n "$pane" ]] || return 0
  name="$(basename "$FA_HERDR_VIEW")"
  printf '%s\n' "$1" 2>/dev/null > "$FA_HERDR_VIEW/herdr_agent" || true
  hcall pane report-agent --source fa --agent "$1" --state working \
    --message "$name: $1" --seq "$(now_ms)" "$pane" >/dev/null
  hcall tab rename "$(cat "$FA_HERDR_VIEW/herdr_tab" 2>/dev/null || true)" "$name $1" >/dev/null
  return 0
}

# How a view ended: idle, or blocked when it waits on you - a worker asked instead
# of guessing, and herdr's blocked is the state that says a person is needed.
herdr_view_ended() { # $1=view folder $2=message [$3=idle|blocked]; keeps the agent's name, or says fa
  local pane agent
  pane="$(cat "$1/herdr_pane" 2>/dev/null || true)"
  [[ -n "$pane" ]] || return 0
  agent="$(cat "$1/herdr_agent" 2>/dev/null || true)"
  hcall pane report-agent --source fa --agent "${agent:-fa}" --state "${3:-idle}" \
    --message "$2" --seq "$(now_ms)" "$pane" >/dev/null
  return 0
}

# A task's sidebar state once it ends. Only ever a task's: a plan's tab says how the
# plan ended. Exit 5 is not failure, just no lane free yet (see run.sh), and 7 is
# not failure either: the worker asked, and the task waits on an answer.
herdr_task_ended() { # $1=rc
  [[ "${FA_HERDR_VIEW:-}" == */tasks/* ]] && herdr_on || return 0
  local verdict state=idle
  case "$1" in
    0) verdict="done" ;;
    5) verdict="waiting for a free lane" ;;
    7) verdict="asked a question - waiting on you"; state=blocked ;;
    *) verdict="FAILED rc=$1" ;;
  esac
  herdr_view_ended "$FA_HERDR_VIEW" "$(basename "$FA_HERDR_VIEW") $verdict" "$state"
}

# A job that ended with questions waiting ($4, from job_waiting) is blocked, not
# done: the sidebar says so and the notification asks for attention.
herdr_report() { # $1=job folder $2=working|ended [$3=rc] [$4=questions waiting]: the sidebar, and the end
  local dir="$1" pane id cmd verdict sound state=idle
  herdr_on || return 0
  pane="$(cat "$dir/herdr_pane" 2>/dev/null || true)"
  id="$(basename "$dir")"; cmd="$(cat "$dir/cmd" 2>/dev/null || true)"
  if [[ "$2" == working ]]; then
    [[ -n "$pane" ]] && hcall pane report-agent --source fa --agent fa --state working \
      --message "$id: $cmd" --seq "$(now_ms)" "$pane" >/dev/null
    return 0
  fi
  verdict="done"; sound="done"
  [[ "${3:-}" == 0 ]] || { verdict="FAILED rc=${3:-?}"; sound="request"; }
  if [[ "${3:-}" == 7 ]]; then
    verdict="ASKED - waiting on your answer"; state=blocked; sound="request"
  elif [[ -n "${4:-}" ]]; then
    verdict+=" - ${4} question(s) waiting on you"; state=blocked; sound="request"
  fi
  herdr_view_ended "$dir" "$id $verdict" "$state"
  hcall notification show "fa $id $verdict" --body "$cmd" --sound "$sound" >/dev/null
  return 0
}
