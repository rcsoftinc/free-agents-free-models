# Working on this repo

This file is for an agent **improving the tool**. If you are here to *use* it on
someone's project, you want `prompts/coordinator.md` instead — different job.

## What this is, in one paragraph

It runs AI coding agent CLIs (opencode, kilo, hermes and the rest of
`FA_AGENTS` in `bin/lib/adapters.sh` - the roster lives there and nowhere else)
on **free models** without ever blocking on a rate limit. The central idea: **a bucket is
one wallet — one `(provider, credential)` pair — and the wallet is the unit of
rate limiting, therefore the unit of scheduling.** Never the agent. Two agents
configured with the same API key are **one lane**, and running them in parallel
only races that wallet into its own limit. Parallel width = number of healthy
buckets, nothing else.

## Read in order

1. **`docs/dev/SESSION.md`** — current state, the invariants, every bug the suite
   found, what is deliberately untested, and a ranked "next if resuming" list.
   Start here; it is the only file that is kept current on purpose.
2. **`docs/dev/ALIGNMENT.md`** — the design and why: bucket identity, error
   attribution, build order.
3. **`README.md`** — the user-facing story, and when a registry refresh is needed.
4. **`docs/SETUP.md`** — install, where each agent hides its credentials, and the
   full file layout (project side vs machine-wide).
5. **`test/`** — offline against stubs (the current count is in
   `docs/dev/SESSION.md`). The most reliable specification here; prose can
   drift, these cannot.

## Invariants — breaking one of these is a regression, not a refactor

- **One task per credential at a time.** Two agents on one key are not faster.
  That includes the coordinator: workers are kept off the wallet of the agent
  fa runs under (`coordinator_buckets`, common.sh), or the director's own
  conversation races a build into one rate limit.
- **Attribution decides blast radius.** Wallet faults (rate limit / billing /
  auth) cool the **wallet**; a model hang demotes the **model** only;
  `local_network` is recorded **nowhere** — a failure we caused is not evidence
  about a provider, and it would poison the rankings, the one thing that compounds.
- **Cooldowns escalate.** A first failure is short (15m). A single transient 401
  once benched a healthy 21-model wallet for 24 hours.
- **Verify, do not trust.** A declared file must exist afterwards *and*, on an
  existing codebase, must have changed - and a task's own `verify` command must
  exit 0, run against read-only files (tests, CI) that the worker's edits were
  put back from first. An agent reporting success is not evidence; the outcome
  recorded for ranking is the verified one. Once a run lands, the project's own
  check (`verify:` in `.orch/config.yaml`) proves the tasks together - each
  task's check proves only that task.
- **These CLIs exit 0 on hard failures.** Classify on output, never on `rc`.
- **They ignore `cd`.** Containment is per-agent: `opencode --dir`, `kilo --dir`,
  hermes via `HOME` + `HERMES_HOME`. There is no uniform flag.
- **Staleness compares what discovery *examined*, not what it produced.** The
  registry records `identified` and `examined_agents` for exactly this reason: a
  credential that reached no free model yields no bucket, and would otherwise
  read as "new" on every single run.
- **A run leaves your working directory alone until it lands.** In a git
  project every run (and every `fa run`) builds in its own worktree on its own
  branch, from the last commit; the project check runs there, on what lands.
  Landing is the one write to your directory, and only through git: a
  fast-forward, or a merge `merge-tree` says is clean - never over a change of
  yours, never on a branch you switched away from, never after a failed check.
  What cannot land stays on its branch with the reason. Push mode instead
  pushes plainly, never forced; `automerge` needs CI passing, or - with no CI
  at all - the project check. Workers never push; fa does, after the run.
- **A journal belongs to one plan.** Plans name tasks with short slugs, so a
  new plan's `api` would read as done because an old plan had one: `orch run`
  on a different plan moves the journal to `.orch/history/` first. `resume`
  never does.
- **Workers never dispatch.** Every agent fa launches carries `FA_DEPTH`
  (`adapter_invoke`), and everything that launches agents refuses inside one
  (`refuse_if_worker`, exit 6). Two levels only: coordinator and workers. A
  rule in a prompt is not enough - workers read AGENTS.md too, and a free model
  told to "delegate" will.
- **Workers cannot use `sudo`.** Every agent and check runs through
  `timeout_no_tty` (common.sh), which sets `no_new_privs`, so a rule meant for the
  coordinator does nothing for a worker. Checks get it too, because they run code a
  worker just edited. Nothing may start either one around that helper. An agent
  that runs commands in a long-lived service escapes it: hermes does, through its
  gateway, so that service needs the flag itself (`docs/SETUP.md`).
- **One writer per artifact.** Two copies of one thing, and the wrong copy wins
  by ordering — this repo has been bitten twice (a stale coordinator playbook
  under `.opencode/`, and `.orch/.gitignore`). If you find yourself writing a
  second definition of something, don't.
- **Workers share context through the coordinator, never with each other.** The
  decision log goes to every worker and only the coordinator writes it; a worker
  that would have to guess asks, and its reply is not work until it is answered.
  A channel between workers would let one worker's confident mistake reach all
  of them, with nobody deciding.

## The tooling

```
bin/fa            single entry point; fa help lists every command
bin/buckets.sh    credential registry      identify | discover | probe | lanes | show | profile | quota
bin/run.sh        dispatch engine          one task -> one result, with fallback
bin/plan.sh       goal -> task graph       rejects malformed graphs locally
bin/orch.sh       per-project task graph   init | run | status | resume
bin/lib/adapters.sh   the agent roster (FA_AGENTS); one file per agent in adapters/
bin/lib/install.sh    what setup.sh runs to install a missing agent CLI: its vendor's script
bin/lib/classify.sh   the error taxonomy - has its own self-test
bin/lib/schedule.sh   the daily refresh cron, and doctor's report on it
bin/lib/jobs.sh       background jobs: fa run/dispatch --detach, fa jobs
bin/lib/herdr.sh      what jobs show inside herdr: a tab each, the agent's name and state
```

## Before you commit

```sh
bash test/run_all.sh          # must print ALL SUITES PASSED
bin/fa doctor                 # registry state must not have regressed
```

A change to an adapter, run.sh, orch.sh or classify.sh: also run
`bash test/e2e/real_clis.sh`, the real CLIs against a scripted model on
loopback (no credential, no provider). It skips a CLI that is not installed.

CI runs the same suite on every push to master and every pull request
(`.github/workflows/tests.yml`, Ubuntu 24.04 and 26.04), on machines with none
of your agent CLIs, credentials or git identity. A test that passes here and
fails there is leaning on something installed on your machine;
`test/README.md` shows how to run the suite the way CI sees it.

The suite is offline and runs against `test/stubs/`. It must stay that way — no
test may contact a provider or touch the real registry at
`~/.local/state/free-agents/`. `test/harness.sh` redirects `FREE_AGENTS_STATE` to
a temp dir at source time and asserts it is disposable; do not defeat that. A
test must also never write into the checkout it is testing.

The harness does the same for every adapter's credential file, the crontab
and herdr (no suite may open panes in a live session), and **a new adapter needs a stub in `test/stubs/` in the same commit.**
`pi` shipped without one: `sandbox_on` keeps the real `PATH` behind the stubs,
so every bootstrap in the suite drove the real `pi` with the real key for two
weeks, and nothing failed. `test/test_adapters.sh` now fails on exactly that.

## How real usage feeds back

Heavy use surfaces things no test suite can invent. Findings are how they get
back here:

```sh
fa findings                    # what the tool noticed it handled badly
fa findings --note "..."       # something only you or the coordinator saw
fa findings --issue            # format them as GitHub issues
fa findings --issue --post     # same, then actually file each NEW one via
                                # `gh issue create`, after listing them and
                                # asking once (needs `gh`, installed + logged in)
fa findings --ack              # mark as seen
```

Nine kinds, and the split matters:

| kind | what it means |
|---|---|
| `unclassified` | provider output no taxonomy rule matched — handled as `dead`, but the text is kept |
| `all_lanes_failed` | every healthy lane failed on one task, so the **task** is the suspect, not the credentials |
| `unverified_repeat` | a task claimed success without producing its files, more than once |
| `missing_handoff` | a task with dependents wrote no handoff line, so they ran blind. Nothing failed; the work quietly got worse |
| `deadlock` | a task graph could not progress |
| `orphan_abandoned` | a task's previous attempt vanished mid-run (no PID left alive, no terminal event) — resume redispatched it fresh |
| `malformed_result` | a task's `result:` handoff line was not valid JSON — a `when` clause reading it sees `{}` instead |
| `protected_edit` | a worker changed a file its task may not touch (read-only) — put back before any check ran, and the model named |
| `note` | recorded by hand — the channel for what no heuristic reaches |

The first eight are the tool noticing something about itself. **`note` is the one
that catches "the spec was ambiguous" or "the plan split this wrong"** — real
failures that no detector will ever see. If you are the coordinator and you
notice one, record it; otherwise it dies with the terminal session.

Findings are never auto-filed **without asking** — `--issue` alone only ever
prints; `--issue --post` will actually open each new one on GitHub (against
this clone's own `origin` remote, never the project you happen to be
standing in), but only after listing every title it is about to file and
getting one explicit yes. An already-filed fingerprint is skipped on every
later `--post`, so a repeat occurrence never opens a second issue for the
same thing. Everything is redacted on the way in (keys, JWTs, bearer tokens,
emails) so a finding is safe to paste into a public issue — or to file
directly. Repeats collapse by fingerprint, so twenty occurrences are one row
with a count.

**Real provider error text is the only source of truth for the taxonomy**: two of
the first four real messages we saw were misclassified, and no amount of invented
test data would have caught either.

## What is deliberately not tested

- **Real agent behaviour.** Everything runs against stubs; whether a free model
  can follow a spec is not assertable here.
- **A live provider failure mid-build.** Three projects, 19 tasks, not one
  genuine mid-flight failure yet. The breaker, cooldown escalation and cross-wallet
  rerouting are verified only by the suite. **Do not force this by hammering
  providers** — it will happen on its own during a large build.

## Working agreements

- **Update `docs/dev/SESSION.md` whenever the state of the work changes**, so a
  closed window loses nothing.
- **No co-authors; `Assisted-by` instead.** Commits carry only their author: no
  `Co-Authored-By` trailers, for Claude or anyone else. fa's own commits use the project's
  identity (`fa_commit` in orch.sh), so it never adds a contributor the project didn't
  choose. What wrote the code goes in an `Assisted-by: <agent>:<model>` trailer, which
  GitHub does not count as a contributor: fa writes it from the RUN-META footer of the
  attempt that succeeded (`assisted_by`), never from what a model says it is, and never
  with the bucket. A commit made by the coordinator names itself the same way, with the
  model id its harness gives it (`Assisted-by: claude-code:claude-opus-5-5`).
- `AGENTS.md` decides *how* to work — direct vs orchestrate — and applies to
  every agent, including work on this repo. Its gate: **≥2 tasks with disjoint
  file sets and no interdependency, AND `fa lanes` ≥ 2.** Default is direct.
