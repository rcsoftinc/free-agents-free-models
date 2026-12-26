# test/

Offline regression suite for `bin/`. No network, no real credentials: every suite
builds its own throwaway registry (`fixture_registry`) and runs against the stub
agent CLIs in `stubs/`.

```sh
bash test/run_all.sh          # everything
bash test/test_lease.sh       # one suite
bash bin/lib/classify.sh --self-test   # the error taxonomy, ~1s
```

| Suite | Proves |
|---|---|
| `test_lease.sh` | One task per credential at a time; unpinned tasks take different wallets |
| `test_ranking.sh` | Ranking is per-category and changes candidate order; wallet faults are not scored against a model; evidence fades: counts are halved every `FA_HALF_LIFE_DAYS` since their date, when written (a record one half-life old counts half before this attempt is added, lane time with it) and when read (four failures from five half-lives ago rank above three from today; `0` keeps lifetime totals; the date is what fades them; undated records count at face value) |
| `test_classify.sh` | The error taxonomy's self-test as a suite: attribution and precedence of every rule, the real messages seen in the wild (a Kilo sign-in, a guardrail exclusion and a paid model met with a free key park the model, never the wallet; a gateway's own 500 is transient; a setting at the provider refusing a wallet's free models is the wallet's, with no cooldown), the line a probe keeps (the error line, colour codes stripped, whitespace collapsed, cut at 300), retry windows, cooldown escalation |
| `test_probe_reason.sh` | A probe prints and keeps what a model that did not answer said, colour codes stripped and keys redacted; a setting at the provider refusing a wallet's free models is `opt_in_required`: the wallet's, out until a probe answers with no cooldown, named with the provider's line by `fa lanes -v`, `fa doctor` and the exclusion trace, walked past by the probe (a free model the setting does not cover proves the wallet) and skipped for the run when met mid-build, scored on nobody; an unresponsive wallet keeps the last model's words, and a model that said nothing leaves none and clears an old line |
| `test_setup_install.sh` | `setup.sh` on a machine with nothing on it: every agent CLI it does not find is installed with the vendor's own script (the seven URLs and install directories the adapters name, verified 2026-11-17; the stub curl plays each script and lands the agent's stub where the real binary lands; pi's under `sh`), what was installed is on PATH for the rest of the run and the cron's saved PATH, the verdict is `Not ready yet` (exit 1) with every agent that has no account and its step, or `Ready.` (exit 0) when a lane can take work - the anonymous gateways can be one; the second run, with a credential written, installs nothing again, finds the CLIs off PATH, refreshes the stale registry itself and ends Ready; an unanswered question installs nothing; a failing installer, or one that leaves nothing, is reported and the agent listed as not installed; `git` is a system dependency; the docs give the same seven lines; herdr is offered as optional by its vendor's line, left out under `FA_AUTO_INSTALL=1` unless `FA_INSTALL_HERDR=1`, installed with both, never counted as a lane, and noted by doctor as present or as absent with the line that installs it |
| `test_agent_ranking.sh` | The agent/harness axis: a model reachable through two harnesses on one wallet is offered through both, a strong per-agent record reorders them, and a failed route falls back to the next harness on the same wallet and model; `agent_stats` is recorded fault-gated like model stats, with the attempt's lane time beside the counts; `fa profile` shows per-harness and per-model ok/fail and lane minutes per pass (n/a where nothing passed, or for a record from before timing was kept) and names harnesses with no data; agent evidence fades the same way (ten successes dated ten half-lives ago rank below two from today; undated, ten beat two), and the profile shows faded counts and says so |
| `test_requeue.sh` | "All lanes busy" (exit 5) is distinguished from "everything failed" (exit 2) |
| `test_resume.sh` | Resume replays the journal, respects dependency order, never re-runs a completed task |
| `test_verify.sh` | A task that claims success without producing its declared files is failed |
| `test_metered.sh` | Metered wallets are auto-included only when detected with a token and credits remain, hidden when anon or spent, force-off at `FA_METERED=0`, force-on at `=1`/`--allow-metered`, and always ranked last |
| `test_plan.sh` | A goal becomes a valid graph; JSON buried in prose is extracted; a model returning no plan is retried rather than fatal; boundary-violating plans are rejected |
| `test_discover.sh` | Models are attributed to the credential that pays for them; the SAME key in two agents collapses to one lane; no secret is ever stored; stats carried without a date are dated once by that discover, so they can fade, and a dated record keeps its date; discover and probe write the registry only once its lock is free |
| `test_handoff.sh` | A task with dependents is asked for a handoff and a task without one is not; the dependency's note reaches its dependents and leaks into nothing else; a missing handoff degrades to the old behaviour; every run reports an estimated prompt size and oversized prompts are called out |
| `test_questions.sh` | Workers share context through the coordinator: the decision log (`.orch/decisions.md`, or `decisions:`) reaches every prompt - each task and fix round, `fa run`, the planner - uncommitted, and none when there is none; a worker that asks (`---QUESTION---`) is not work - no check, no failure, its lane not blamed, what it changed kept as a patch and off the run's branch - and the task waits with its dependents; `fa status`, `fa review` and `--news` show it; `fa answer` refuses a wrong task, a task with no question and a worker, records the answer, and the next attempt gets question and answer - in the same run when it is still going; `--all` adds it to the decision log; "None." after the work and an echoed prompt are not questions; `ask: no` turns it off; `run.sh --ask` exits 7; `fa run` lands nothing on a question |
| `test_read_first.sh` | `read` in tasks.json: the worker of a task that names files is told to read them first, from its working directory, before the task text and without their contents, and a task that names none is told nothing; a file a dependency writes - directly or through another, or a folder it writes in - is accepted before it exists; a path that will not be there (missing, written only by a sibling or by the task itself, absolute, outside the project, under `~`, an empty or non-list `read`) stops `orch.sh run` - a dry run too - with exit 3 before any agent starts, naming the task and the path, and stops `fa dispatch --detach` in the foreground with no job created; `fa plan` rejects a planner's graph with such a path and keeps one whose paths are fine, and the planner is told what `read` is for |
| `test_review.sh` | A run leaves a review: `fa review` names the branch, what it committed and the whole diff's command, whether it landed (or not, why and the `git merge`) and the project check, and per task how it ended - done with its model, verified or not, its attempts, its commit (`git show`) and each file it changed, what it wrote outside its files; failed with why and its output; waiting on you and for what - in place it says the work is uncommitted; the journal keeps each task's commit; `fa run` ends with its commit, size, files and where it went; `--news` points a dispatch at `fa review` |
| `test_land.sh` | A run never works in your directory: in a git project every run - and every `fa run` - builds on its own branch in its own worktree from your last commit, the worker seeing that commit and not your uncommitted change, and lands into the branch it started from: a fast-forward, a clean merge commit under your identity when your branch moved, the branch then deleted and the worktree reused; a conflict, an uncommitted change of yours in a file it changed, a switched branch, a failed project check or a detached HEAD leave the work on its branch with the reason and `git merge <branch>`, your files untouched, `fa resume` continuing it and a new plan saying it never landed; an undeclared change is put back unless another task owns the file; a `read` path that is only uncommitted stops the run and `fa dispatch --detach`; `fa run` commits everything it changed as one commit with its worker, keeps a failed run as a patch, takes the next free slot; without git or with `FA_IN_PLACE=1`, in place as before |
| `test_loud_lanes.sh` | A lost lane is said: `lanes --report` gives each wallet live/metered/state/since, gone wallets included; `fa doctor` counts free and metered lanes apart, warns when no free lane works, and prints a `LOST` line - agent, date, the provider's words, what to do - for a refused sign-in, an unresponsive wallet and one discovery no longer finds, but not for a working lane or a rate limit; a probe and a build's breaker date a state change and keep the date on a repeat; kilo's real "authentication token is invalid" is `auth_error`; `fa jobs --news` says `lane out:` once per project, again when the reason changes, and `lane back:` once, writing nothing into the project; a died job's time stops at its log's last write |
| `test_concurrency.sh` | Under a 12-task fan-out over 3 lanes: every task finishes, no two tasks ever share a credential, lanes genuinely overlap, and no task is ever launched into a full house - not with width forced above the lane count, and not when every task is slow to start: a task on its way to a lane counts as holding one until run.sh signals it has (`FA_LEASED_SIGNAL`) |
| `test_bootstrap.sh` | `fa bootstrap` builds a registry from real credentials, installs skills into the project, stores no secret, and is idempotent; `fa doctor` refuses before bootstrap, passes after, and warns when only one lane exists; setup with no registry and no bootstrap ends 1 and says `Not ready yet`, and with a lane ends 0 and `Ready.`; every path CLAUDE.md names exists, and every `fa` command the coordinator prompt tells a coordinator to run exists - with director mode's per-reply `fa jobs --news` check still in it |
| `test_deps.sh` | Cycles and unknown dependency ids terminate rather than hang; a task behind a failed dependency never starts while unrelated work still completes; diamonds run in order; the stall is recorded and surfaced |
| `test_breaker.sh` | A wallet fault cools the whole wallet; a model hang does not; a first cooldown is short; a cooled wallet is skipped; success resets the count |
| `test_adapters.sh` | The harness roster is single-sourced in `bin/lib/adapters.sh` (appears exactly once under `bin/`); each adapter's invoke contract loads; the dispatcher refuses an unknown harness; `fa doctor` version-checks the metered harnesses against their pins (read from the adapters) and the presence broom surfaces installed-but-unadapted CLIs (claude); `missing_deps()` (git included) and setup's `exit 3` guard work; every adapter's binary resolves to an offline stub, and no adapter reads a real credential file during a test |
| `test_schedule.sh` | `fa schedule` installs a daily `fa refresh` cron idempotently with the tool's absolute path, state-dir log and pinned state dir, saves the scheduling shell's `PATH`, replaces (never stacks beside) a line from an older copy, keeps a hand-picked time across re-installs, `unschedule` removes only its own line and the saved `PATH`, foreign crons survive both, `FA_NO_SCHEDULE=1` opts out safely, a missing crontab is a graceful note — and `fa bootstrap` wires it in automatically so a fresh clone needs no manual refresh step |
| `test_worker_guard.sh` | Every agent fa launches is marked a worker (`FA_DEPTH`), one level deeper per nesting, without changing the caller; everything that launches agents - `fa run`/`--detach`, `dispatch`/`--detach`, `go`, `plan`, `orch.sh run`, `resume`, `probe`, `discover`, `bootstrap` - refuses inside a worker with exit 6 before starting an agent, touching the registry, overwriting the task graph or creating a job; reading (`lanes`, `rank`, `status`) still works; and end to end, a worker that tries to hand its task on is refused while its own run completes, with exactly one agent ever started |
| `test_live_output.sh` | A background job's log, which its herdr pane follows, holds what an agent prints while the agent is still working, with `fa run`, `fa dispatch`, a task's verify and the project check, each line naming its agent and task; fa adds the files changed, or that work continues, for a CLI that prints nothing; what comes back to fa stays byte for byte what it was, exit codes and time limits included; colour codes and carriage returns stay out of the pane; the output isn't shown twice; and nothing changes in the foreground |
| `test_no_new_privs.sh` | Every agent fa launches, what that agent starts, a task's verify command and the project check all run with `no_new_privs`, while fa itself keeps what it had; with no working `setpriv` the work still runs; where a passwordless `sudo` exists (CI), a worker is refused it; and the coordinator prompt says how to find what it may run as root |
| `test_coordinator_lane.sh` | fa finds the agent it runs under - by executable, by the script an interpreter runs, by the agent's own directory - nearest first, with an agent fa cannot drive (claude) stopping the search and `FA_COORDINATOR` overriding; workers are kept off that agent's wallet in the candidate chain (with the reason reported), the `--workers` lane count, the dispatch gate and orch's width, but never all of them: a pinned bucket wins, and when nothing else can take the work the lane is shared; a detached job, reparented and so cut off from its ancestry, still knows who started it |
| `test_verify_command.sh` | A task's verify command decides "done": it runs in the task's workdir, only exit 0 counts, and a failure goes back to the same agent ON THE SAME LEASE with the whole task, the command and its output; it gives up after its rounds (exit 1, journaled `verify_failed`); a hung command is cut off; the model is ranked down for unverified work but neither marked dead nor parked, and the wallet stays healthy; orch passes each task's `verify` and `fa status` marks verified tasks and shows a failed command; a task the orchestrator retries after a failed verify or missing declared files is told what failed and how, whether the earlier attempt's changes are still in the directory (in place) or gone (an isolated slot is reset), and gets the whole task again - a first attempt is told nothing; the time booked per attempt (RUN-META `lane_ms`, the registry's `ms`) spans the checks, not the agent call alone |
| `test_readonly.sh` | A worker cannot pass by editing the check: read-only files (`--readonly`, `readonly:` in `.orch/config.yaml`, a task's `"readonly"`) are put back after every agent call, before verify - changed, deleted or newly created - from a snapshot, so the director's own uncommitted edit survives; the fix round is told; a `protected_edit` finding names the model; files the check itself writes (a first baseline) survive; declared and `--writable` files stay writable; `fa run` applies the project's list; orch reports changes outside a task's declared files - dropped from a worktree (kept as a patch) or kept in place - and new projects start with tests and CI read-only, in every common layout (pytest, RSpec, Maven/Gradle, Go, Jest/Vitest, .NET), while code whose name merely contains "test" stays writable. Also shows the gap as it was (no read-only: the edited test passes) |
| `test_project_check.sh` | The project's own check (`verify:` in `.orch/config.yaml`) runs once a run's tasks land, where they landed, and only when something new landed: two tasks that each pass their own check but disagree together are caught, and one worker fixes it - given the check, its output and what landed, with the tests read-only and the check as its own verify; a worker that cannot fix it, or edits the test, fails the run; `FA_PROJECT_FIX=0` only reports; isolated, the fix is committed; `fa status` shows each outcome |
| `test_push_mode.sh` | `mode: push` against a bare origin and the gh stub: refused before any work without `origin` or a logged-in gh; the run builds on a new `fa/` branch in its own worktree - the working directory keeps its commit, its branch and none of the work - with each task's declared files committed (undeclared ones never pushed); pushed, a pull request opened, CI waited for through a running check; a CI failure goes to a worker with its log and the fix is pushed, bounded by `FA_CI_FIX_ROUNDS`, and the CI files stay read-only; `automerge` merges only checked work, by whichever method the repository allows, and a pull-request workflow that has not reported yet is never taken for "no CI"; a failing project check opens a draft and waits on nothing; a plan keeps its branch and pull request while it is open (`resume`, the same plan again - which with nothing new pushes nothing), and a merged one or a new plan starts anew; a lost worktree is warned about; gh always means origin; `strict` pushes nothing and never calls gh; `setup:` runs in the run's worktree before any task, so a verify that needs it passes, and it leaves nothing in your working directory |
| `test_worktree_pool.sh` | The worktree pool: a slot survives separate orch.sh invocations, a stray file a prior task left is cleaned before the next task, a corrupted slot is recreated rather than failing the task; `setup:` runs once in a slot (when it is created, when none ran there, when the line changes), what it installs survives the slot's reset, a failing setup is reported, journaled and shown by `fa status` with the task still running and the next one trying again, and without a setup a reset still removes ignored files |
| `test_new_plan.sh` | A new plan starts a new run record: a second plan's task with an old task's id runs instead of reading as done, and the old journal is kept in `.orch/history/`; running the same plan again, `resume` after editing the plan, and a dry run keep the journal; a journal from before plans were recorded is kept when this plan has every task it names |
| `test_herdr.sh` | Outside herdr a job never calls it; inside, a detached job opens its own tab, keeping the user's focus and never splitting their pane, following the job; the tab and sidebar name the agent working there, each attempt's own, with report numbers that only go up, then idle and a notification saying `done` - or `FAILED rc=N` with the attention sound, or herdr's `blocked` with that sound when a worker asked (`ASKED - waiting on your answer`, `done - N question(s) waiting on you`), which `fa jobs` lists as `ASKED`; each task of a dispatch gets its own tab showing only its lines, with its own end state (`waiting for a free lane` is not failure), keeps it when requeued, and never relabels the plan's; herdr failing, hanging (every call time-boxed) or switched off (`FA_HERDR=0`) never costs the job; `--clean` closes only the tabs of finished jobs |
| `test_detach.sh` | `fa run --detach` and `fa dispatch --detach` return at once (measured through `$(...)`, which would wait on a leaked stdout) while the work runs on; a job outlives its caller's killed process group; `fa jobs` / `fa jobs <id>` / `fa status` report running, done, FAILED and DIED; a detached dispatch runs a chain through orch, writes its tasks' files and lists them as hands-off; a second dispatch or a resume is refused while a run holds the project; mistakes (no plan, a stdin prompt) fail in the foreground; `--news` reports each ending exactly once, names what still runs, and is silent when nothing happened; `--clean` never touches a running job |
| `test_schedule_cron.sh` | The installed line actually WORKS when run the way cron runs it (`env -i`, bare system `PATH`, `/bin/sh -c`): the refresh restores the saved `PATH`, finds the agents, writes the registry, stamps start and finish in the log and leaves the crontab alone; without its saved `PATH`, and on the pre-fix line, it fails loudly with the cause and the `PATH` it searched; `fa doctor`'s daily refresh section reports each of these |

**Every suite has been mutation-tested** — the corresponding behaviour was
deliberately broken in `bin/` and each suite caught it. A passing test that does
not fail when the code is broken is worse than no test, so treat mutation-testing
as part of adding one.

## The real CLIs: `e2e/`

A stub proves fa's own logic and nothing about the CLI it stands in for. pi
1.4.0 broke every real task through a flag while this suite stayed green.
`e2e/real_clis.sh` runs the real `opencode`, `kilo` and `pi` through `run.sh`
and `orch.sh`, the way a real task does, and replaces only the model:
`e2e/model_fixture.py` speaks the OpenAI chat protocol on 127.0.0.1 and answers
by markers in the task (`FX_WRITE:<file>:<base64>` calls the CLI's own write
tool, `FX_ASK` asks, `FX_429` / `FX_401` / `FX_500` refuse as a provider does).

```sh
bash test/e2e/real_clis.sh                   # every one installed
FA_E2E_AGENTS=pi bash test/e2e/real_clis.sh  # one
FA_E2E_KEEP=1 ...                            # keep the requests and each call's log
```

Per CLI it checks:

- the file lands in the folder fa named, by the CLI's own tool, and nowhere else;
- the task reaches the model byte for byte: quotes, accents, `$`, a line of dashes;
- a 429 comes back from the CLI, not from fa's timeout, is `rate_limited` and
  cools the wallet, and the breaker's window is fa's;
- a rejected key is `auth_error`;
- a model it does not know rests for fa's first window;
- a worker that asks makes `run.sh` exit 7, with the question;
- a one-task plan builds in its own copy, its file checked, and lands, with the
  decision log in the model's prompt.

Nothing leaves the machine. Each CLI gets a throwaway HOME whose only provider is
the fixture, its hosted provider is turned off, and its other traffic goes to a
closed port. fa's network check (`NETCHECK_URL`) asks the fixture.

It is not in `run_all.sh`, which must pass with no CLI installed.
`.github/workflows/real-clis.yml` runs it when `bin/` or `e2e/` changes, with each
CLI at its adapter's `FA_<agent>_VERIFIED_VERSION`. Run that workflow by hand with
`latest` before raising a pin.

hermes is not covered. Its `HERMES_HOME` holds its runtime as well as its config,
so a throwaway one makes it reinstall itself from the network, and the real one
is the user's Hermes, gateway and all.

What it found on its first runs (all fixed):

- **opencode and kilo changed the prompt.** Given as an argument, a message with
  a space is wrapped in quotes and its own quotes are escaped, so the model read
  `\"sí\"` for `"sí"`. Both now get it on stdin, which arrives unchanged.
- **A colour code was read as a retry window.** An error that opens in red
  (`\e[91m`, opencode's for a model it does not know) rested the model 91
  minutes, every time, in place of fa's own window. `strip_ansi` now runs before
  any text is read.
- **The harness broke kilo.** It points `KILO_DB` at `/nonexistent`, so no suite
  reads a real credential, and kilo reads that variable as its own database
  path. The e2e suite unsets these variables for the CLI, whose HOME is already
  a throwaway one.
- **kilo 7.6.2 never gave up on a 429.** It retried until fa's timeout, so fa
  saw a hung model, never the rate limit, and the wallet stayed in. Only CI ran
  that version; the pin is now 7.8.18, which gives up after five retries.

## Not yet covered

Nothing structural. Every `bin/` script has a suite, and every suite has been
mutation-tested. What is NOT tested, deliberately:

- **Real model behaviour.** Even `e2e/` scripts the model. Whether a given free
  model can follow a spec is not a property a suite can assert.
- **Live provider failures.** The taxonomy is tested against captured error
  strings (`bin/lib/classify.sh --self-test`), and `e2e/` shows how each CLI
  prints the errors the fixture sends - in the words the fixture chose, not a
  live provider's.

## How the concurrency test detects a violation

`test_concurrency.sh` cannot observe the lease from outside, so the stub agent
does it: each invocation takes an atomic `mkdir` lock keyed on its lane (the
fixture gives every bucket its own models, so the model prefix IS the lane) and
records a violation if a second call arrives while the first is still running.
Only the stub knows the true start and end of an invocation.

It also asserts the run was genuinely *concurrent* — a serial run would satisfy
the no-overlap invariant trivially — by checking that invocations on different
lanes overlapped in time.

## Safety by default

Sourcing `harness.sh` points everything a suite could damage or spend at
something disposable, before any suite body runs - a suite that forgets a
setting gets the safe one, not the developer's:

- **State** - `FREE_AGENTS_STATE` is a temp dir, and `begin_suite` refuses to
  run if the engine would resolve anything else.
- **Credentials** - every adapter's credential-file override (`OPENCODE_AUTH`,
  `PI_AUTH`, ... - read from the adapters themselves) points at nothing. A suite
  that needs one fabricates it, as `test_bootstrap.sh` does.
- **Agent CLIs** - every adapter's binary has a stub in `stubs/`, which
  `sandbox_on` puts first on `PATH`. `pi` once had none: every bootstrap in the
  suite drove the real `pi` with the real key, and nothing failed - the
  requests just quietly went out. `test_adapters.sh` now asserts both of these.
- **Crontab** - `FA_CRONTAB_CMD` is the stub, which keeps its "crontab" in
  `$FAKE_CRONTAB`.
- **herdr** - every `HERDR_*` variable is unset, so a suite run from a herdr
  pane cannot open panes in that live session; `stubs/herdr` logs what would
  have been asked of it, and `test_herdr.sh` opts in against that stub.
- **The coordinator** - `FA_COORDINATOR=none`, so the agent the suite happens
  to run under never holds a lane back; `test_coordinator_lane.sh` opts in.
- **Prompts** - `run_all.sh` gives every suite `</dev/null`, so a y/N prompt
  reads EOF instead of waiting on a terminal.

A new adapter needs a stub in `stubs/` named after its binary, in the same
commit.

## On a clean machine (CI)

`.github/workflows/tests.yml` runs `run_all.sh` on every push to master and
every pull request, on Ubuntu 24.04 and 26.04. Those machines have none of what
a developer's has: no agent CLIs, no credentials, no git identity, nothing in
`~/.local`. `sandbox_on` keeps the real `PATH` behind the stubs, so a suite
that calls a CLI with no stub - or never calls `sandbox_on` - quietly uses
whatever is installed, passes here and fails there. Setting up CI found two:
the presence-broom check in `test_adapters.sh` needed the real `claude`, and
`test_hermes_nous.sh` the real `hermes`. To see what CI sees before pushing:

```sh
env -i HOME="$(mktemp -d)" PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
  LANG=C.UTF-8 bash test/run_all.sh
```

## Writing a new suite

```bash
#!/usr/bin/env bash
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"     # always call the engine as "$REPO/bin/..."
source "$HERE/harness.sh"
begin_suite "what it proves"
fixture_registry 3 || exit 1       # sets FREE_AGENTS_STATE; never call in $( )
sandbox_on                         # stub opencode/kilo/hermes on PATH
...
end_suite
final_report
```

Stub modes: `success ratelimit error hang slow plan ask`, set with
`mode_for opencode hang` (agent name lowercase — the stub reads `${basename}_STUB_MODE`;
the `pi` stub implements `success ratelimit error hang slow`).
