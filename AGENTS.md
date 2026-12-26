# Agent Workflow — Read This First

Every coding agent (opencode, kilo, hermes, pi, copilot, cursor, agy) reads this file. It decides **how** you work on a request.

## If fa launched you, you are a worker

When the coordinator hands a task to a lane, the agent that receives it is a
**worker**: it does that one task itself, directly. Everything below about the
gate, planning and dispatching is the coordinator's job, not yours - and fa
enforces it: `fa run`, `fa dispatch`, `fa plan` and `orch.sh` refuse to start
inside a worker (exit 6). Do the work, verify it, write the exit report.

Two things in your prompt come from the coordinator and bind you. A
`=== DECISIONS ===` block is the project's decision log: what holds for every
task, so follow it. A `=== IF YOU WOULD HAVE TO GUESS ===` block lets you ask:
when the task cannot be done without a decision that is not yours to make, do
not guess and do not do part of it - change nothing and end your reply with a
line that says only `---QUESTION---`, then the question, the options you see
and the one you would choose. A reply that asks is not taken as work; the
coordinator answers and the task runs again with the answer.

## Default: work directly

Read what you need, edit, verify, report. No skills, no subagents, no ceremony.
**This is the right answer for almost everything**, including tasks that sound big.

Fanning out is not free: every worker re-reads its own spec, and workers that land
on the same credential race each other into the same rate limit. Orchestration pays
only when the work genuinely splits.

## The gate: when to orchestrate instead

Do **not** decide from the wording of the request. "Big project", "architecture" and
"full-stack" are not evidence, and a plainly-worded request can be perfectly
parallel. Decide from the structure of the work and the state of the machine —
and do not compute this gate in your head. Write the task graph (Phase 1 below),
then run `fa dispatch` and trust its printed decision:

```sh
fa dispatch     # no goal: evaluates the tasks.json you already wrote (Phase 1)
```

This is real code, not a restatement of the rule for you to re-derive: it checks
whether at least one pair of tasks has no dependency on each other (a genuine
split) and whether `fa lanes` reports **≥2**, and prints a `SPLIT EVALUATION`
line naming both, then either tells you to work directly or dispatches
`fa orch run` itself. Its lane count leaves out your own wallet - the one
you, the coordinator, are running on - since a worker there would race your
conversation into the same rate limit. `fa dispatch "<goal>"` (with a goal) also plans first —
useful for a one-shot invocation with no context already loaded, but paying for
that cold re-derivation of a project you already understand is rarely what you
want mid-conversation.

If it says work directly, parallelism has nothing to do (no real split) or
nowhere to go (fewer than 2 lanes — concurrent tasks would queue behind one
credential and collide). **Work directly.**

(If `fa` is not on PATH this project was installed `--standalone`; use
`bash bin/orch.sh` and `bash bin/buckets.sh lanes` directly instead.)

A useful check before committing to a split: if you cannot write each task's file
boundary down, the tasks are not actually independent and you have not found a
split — you have found one task. `files` is enforced, not documentation: two
tasks declaring the same file are never run concurrently, and `fa dispatch`'s
own split check relies on that guarantee already holding for any two tasks it
considers independent.

## Orchestrate workflow

### Phase 0 — Declare (cheap)
State the tasks you foresee, with their file boundaries. Do not write code yet.
If the user has not approved a plan, outline it in ≤10 lines and ask. Whether
this actually orchestrates is `fa dispatch`'s call, not a mode you declare here
— see Phase 2.

### Phase 1 — Plan in ONE context
Produce a task graph. Every task carries its own spec: everything no file says.
The worker works in a copy of the project - your last commit, plus what the run
has committed - and can open any file in it, but it has not seen the
conversation, the goal or another task's output. Name what it must read first
in `read` instead of quoting it, and put what holds for **every** task in the
decision log (`.orch/decisions.md`), which every worker is given, instead of
repeating it in each prompt.

Requirements travel verbatim: the user's exact strings, error messages, formats
and examples go word for word, in their own language, into a committed file named
in `read` - never reworded, shortened or translated into the prompt.

```json
{ "tasks": [
    { "id": "api",
      "prompt": "<what no file says: what to build, the interface contract, what NOT to touch>",
      "deps": [],
      "files": ["src/api.js"],
      "read": ["docs/api.md", "src/db.js"],
      "category": "coding",
      "verify": "npm test -- api" } ] }
```

Each `read` path must be committed, or in `files` of a task this one depends
on - the run refuses to start otherwise, and says which.

`files` is not documentation — the runner refuses to run overlapping tasks
concurrently, and it verifies afterwards that the declared files exist.
`verify` (optional, but use it whenever the project can check the work) is a
shell command run in the task's workdir after the worker finishes: only exit
0 counts as done, and a failure goes back to the same worker with its output.
Scope it to the task - a parallel task's worktree has only its own changes.
Files the project lists as read-only (`readonly:` in `.orch/config.yaml` - by
default its tests and CI files), plus any in a task's own `"readonly"`, are
put back after the worker runs, before the check: a worker cannot pass by
editing the test. A task may still write any file it declares in `files`.

A task can also declare `"when": {"dep":"api", "path":".decision", "equals":
"yes"}` to run only if `api`'s handoff included a matching `result: {...}`
line (ask for one explicitly in `api`'s own spec if you need this — a
dependent's `when` clause does not by itself make its dependency report one).
`api` must still be listed in this task's own `deps` too. An unsatisfied
`when` **skips** the task (not a failure — downstream tasks still proceed).
Use this for a real conditional branch in the graph, never to fake a retry:
resending the same failed work to a different model hoping for a correction
is explicitly rejected elsewhere in this project's own design notes, and a
`when` clause is not an exception to that.

### Phase 1b — Keep the small work

Do not dispatch everything. Take the small, quick, context-heavy tasks yourself
and give the lanes the substantial, well-bounded ones. Your context is already
loaded; a worker starts cold, on a weaker model. It can stop and ask, but each
question is a round trip through you, and a task that waits on one holds up
everything that depends on it. **If writing the spec would take as long as
doing the work, do the work.**

### Phase 2 — Dispatch
```sh
fa dispatch     # decides DIRECT vs ORCHESTRATE for real (see "The gate" above),
                # and dispatches fa orch run itself when it decides ORCHESTRATE
fa status       # progress, from the journal - and any question a worker asked
fa answer api "uuid4 strings"   # answer it (--all: into the decision log, for every task)
fa resume       # after any interruption, or once a question is answered
fa review       # what the last run did, per task: how it ended, its commit, its files
```
If `fa dispatch` prints `-> DIRECT`, the mechanical check did not confirm a real
split (or there is nowhere to run one) — do Phase 1's tasks yourself instead of
continuing this workflow. If it prints `-> ORCHESTRATE`, it has already run
`fa orch run`: the runner holds **one lane per credential**, routes around busy
and rate-limited wallets, and journals every transition. You do not schedule;
you specify.

To stay available to the user while work runs, add `--detach`: `fa dispatch
--detach` (or `fa run --detach "task"` for a single task) returns at once with a
job id and runs it in the background - the whole plan, whatever the split; a
chain simply runs one task at a time. Check on it with `fa jobs` / `fa status`.
It works in its own copy, so your working directory is yours meanwhile - but
keep out of the files it lists until it ends, or its work cannot land cleanly. Keep quick work for yourself:
a worker starts cold, on a free model, without your conversation. The pasted
coordinator prompt (`prompts/coordinator.md`, "I direct, you stay available")
makes this the default for anything slower than a reply, and has you run
`fa jobs --news` at the start of every reply to catch what has finished.

### Phase 3 — Review and integrate
Start from `fa review`: per task how it ended, which model wrote it, whether its
own check passed, its commit and the files it changed; then the project check
and whether the run **landed** on your branch - or, if it did not, why, and the
`git merge` that takes it. Then review by **diff and test output**, not by
re-reading the repo, and not by what a worker says it did. Do not re-architect a
worker's code — fix integration gaps only. Answer a waiting question
(`fa answer`) or escalate it; escalate real blockers.

## Task categories

Every task has a `category` that determines its verification:

| Category | Output | Verification |
|----------|--------|--------------|
| `coding` (default) | Code changes | Files exist, tests pass (if `--validate`) |
| `research` | Investigation report | Report file exists in `docs/` or `.orch/reports/`, no code modified |
| `reasoning` | Analysis or design | Files exist, logic is sound |
| `general` | Mixed output | Files exist |
| `fast` | Quick task | Files exist |

If `category` is omitted, it defaults to `coding`.

## Project modes

`.orch/config.yaml` decides what happens to a run's work once its tasks are
done:

```yaml
# .orch/config.yaml
mode: strict      # the run lands on your branch, when git can do it cleanly (default)
# mode: local     # the same, and nothing ever touches a remote
# mode: push      # fa pushes the run's branch and opens a pull request
automerge: false  # push mode: merge it once its checks pass
verify: npm test  # the project's own check, on what the run will land
# setup: npm ci   # what a fresh checkout needs before a task runs in it
# decisions: docs/decisions.md   # the decision log (default .orch/decisions.md)
ask: yes          # a worker that would have to guess asks; no: it decides
```

- In a git project every run builds on its own branch, `fa/<time>`, in its own
  worktree, from your last commit; your working directory is not touched while
  it runs.
- **strict** (default) and **local**: at the end the run **lands** on the
  branch you started from - a fast-forward, or a merge commit when your branch
  moved and git says the two merge cleanly. Otherwise (a conflict, an
  uncommitted change of yours in a file it changed, a failed project check) it
  waits on its branch, and `fa status` says why. Nothing is pushed.
- **push**: after the run, fa itself pushes the run's branch (built in its own
  worktree), opens the pull request, waits for CI and sends what fails back to
  a worker.
- **verify:** when it fails after a run, one worker gets its output and must
  make it pass - in the code; the read-only files are part of the check.

A worker never pushes, opens a pull request or merges anything, in any mode:
fa does that, after the run, in push mode. A task that seems to need it is the
wrong task.

## Isolation

In a git project a worker never works in the user's directory. A run builds in
its own worktree (`.orch/worktrees/run`), and when the orchestrator runs tasks
with disjoint file sets in parallel, each gets a pool slot of its own
(`.orch/worktrees/pool-N`). As a worker:

- You work in a separate copy of the repository: the last commit, plus what
  this run has committed before you.
- Files the user has not committed - an ignored `.env`, say - are not there,
  unless the project's `setup:` puts them in.
- You do NOT have access to push, pull, or interact with remote repositories.
- Focus ONLY on the task you were given, and only on the files it declares:
  anything else you change is dropped, kept aside as a patch.
- Your declared files are committed and merged back when you complete
  successfully.

## Exit report

Before ending your session, you MUST report:
- **Files changed**: list every file you created or edited
- **Verification status**: did tests/build/lint pass? what was the result?
- **Remaining work**: what's left to do (if anything)

No silent exits. If you end without reporting, you have failed the task.

## User instruction precedence

A current, explicit, concrete user instruction overrides any standing rule
within its exact scope. Ambiguity requires clarification first.
Destructive, irreversible, or security-sensitive actions still need explicit
user approval — no standing rule overrides this.

## What actually costs you

The scarce resource is **requests per credential**, not tokens. Free tokens cost
nothing, so the goal is not to minimise words — it is to keep independent wallets
busy and never to stack work onto one.

- Keep Phase 0/1 small: plan ≤10 lines, specs ≤6 lines each.
- Never re-read the whole repo per task: the spec carries what no file says,
  `read` names the files to start from, and the decision log what holds for all.
- A task that fails on every lane is a bad task, not a bad wallet. Rewrite the spec.

## Working on free models

These models are weaker at long agentic loops than frontier models. Tight,
file-bounded, self-contained specs are not token discipline — they are the
difference between a task succeeding and failing.

An agent reporting success is **not** evidence the work happened. Check the files.
