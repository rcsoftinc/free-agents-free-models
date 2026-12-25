---
name: free-agents-free-models
description: Use when running AI coding work across multiple free-model agents (opencode, kilo, hermes) without hitting rate limits - dispatching a single task with automatic fallback, or running a multi-task project in parallel across independent API credentials. Schedules on CREDENTIAL BUCKETS rather than agents, so two agents sharing one API key are correctly treated as one lane. Provides bin/buckets.sh (registry, lane count, health), bin/run.sh (single dispatch with fallback chain and circuit breaker), bin/plan.sh (goal to task graph), bin/orch.sh (task graph with crash-safe resume). Keywords: free models, rate limited, 429, fallback, multi-agent, orchestrate, parallel, opencode, kilo, hermes, openrouter, quota, resume, lanes, buckets.
---

# free-agents-free-models

Run real work on free models across several agent runtimes, without a rate limit
ever stopping you and without two workers fighting over the same API key.

## The one idea

**A bucket is one wallet: `(provider, credential)`. It is the unit of rate
limiting, so it is the unit of scheduling.**

Not the agent. Three agents configured with the same OpenRouter key are **one**
lane — running them together does not go faster, it races that one key into its
own 429. Two agents with different keys are two lanes even when they run the same
model. Bucket ids are derived from the credential, so this is detected, never
assumed: put one key in two agents and they collapse into a single lane
automatically.

## First run on a machine

```sh
bin/buckets.sh discover     # find credentials + the models each can actually reach
bin/buckets.sh probe        # prove each wallet answers
bin/buckets.sh show
```

Discovery enumerates models **per credential the agent actually holds**, never
from third-party metadata — otherwise you get routes that look real and dispatch
into nothing.

## Everyday use

```sh
bin/buckets.sh lanes            # how many independent lanes are healthy (offline)
bin/run.sh -w DIR "do a thing"  # one task, with fallback across every lane
bin/plan.sh -w DIR "goal"       # a goal -> .orch/tasks.json
bin/orch.sh run tasks.json      # run the graph; width = healthy lanes
bin/orch.sh status              # progress, from the journal; questions waiting
bin/orch.sh resume              # safe after ANY interruption
bin/fa review                   # what the last run did: per task its end, check, commit, files
bin/fa answer <task> "<answer>" # answer a worker's question (--all: into the decision log)
```

## When to fan out

Only when **both** hold:

1. ≥2 tasks with **disjoint file sets** and no dependency between them.
2. `bin/buckets.sh lanes` ≥ 2.

With one healthy lane, orchestrating a perfectly splittable job is *worse* than
doing it directly. If you cannot write each task's file boundary down, you have
one task, not several.

## What the engine handles so you don't

- **One lane per credential**, held under `flock`. Busy lanes are skipped, not queued.
- **A circuit breaker.** A wallet returning rate-limit / billing / auth errors is
  cooled down and its remaining models are skipped — instead of discovering the
  account is limited one model at a time.
- **Attribution.** A model that hangs is demoted alone. A network failure of *yours*
  is recorded nowhere: a failure you caused is not evidence about someone's model,
  and writing it down would poison the only state that compounds.
- **Containment.** Each agent needs a *different* mechanism — `opencode --dir`,
  `kilo --dir`, and hermes via `HOME` (it honours neither `cwd` nor `--in`).
- **Verification.** A task's declared `files` must exist afterwards. An agent
  reporting success is not evidence the work happened.
- **Its own copy.** In a git project every run builds on its own branch, in
  its own worktree, from the last commit, and lands on the branch it started
  from - a fast-forward, or a merge git says is clean. Otherwise it waits on its
  branch, and `fa status` says why.
- **Shared context, through the coordinator.** The decision log
  (`.orch/decisions.md`) goes into every worker's prompt. A worker that would
  have to guess asks instead (`---QUESTION---`): its reply is not work, its lane
  is not blamed, and the task waits, with what depends on it, for `fa answer`.
  Workers never talk to each other.

## Task graph

```json
{ "tasks": [
    { "id": "api", "deps": [], "files": ["src/api.js"], "category": "coding",
      "verify": "npm test -- api", "read": ["docs/api.md", "src/db.js"],
      "prompt": "what no file says - the worker sees NOTHING of this conversation" } ] }
```

`read` names the files the worker reads first, from its own copy of the project,
instead of having them quoted into `prompt`; each must exist, or be written by a
task this one depends on, or the run does not start.

`files` is enforced, not documentation: overlapping tasks never run concurrently,
and the files are checked afterwards. `verify` is the task's own definition of
done - run in its workdir after the worker finishes; only exit 0 counts, and a
failure goes back to the same worker with the output (`run.sh --verify CMD`).
The whole project's check is `verify:` in `.orch/config.yaml`, run on the run's
branch - on what will land - once its tasks are done; a failure goes to one
worker, and a check that still fails does not land. `mode: push` there takes a
run's work to its own branch and a pull request, and CI's failures back to a
worker - workers themselves never push.

## State

```
~/.local/state/free-agents/buckets.json   wallets + health   (GLOBAL - learned)
<project>/.orch/journal.ndjson            append-only run log (PER PROJECT)
```

Learning is global because a dead wallet is dead everywhere. Run state is local so
two projects can run at once. Resume replays the journal — there is no mutable
status field for a crash to leave lying.

## Install into a project

```sh
cd /path/to/project
gh repo clone rcsoftinc/free-agents-free-models .free-agents
.free-agents/setup.sh
```

The tool lives in `.free-agents/` (gitignored); `setup.sh` installs what is
missing, creates `.orch/` and, on a new machine, builds the registry
(`fa bootstrap`, which also links these skill cards; `fa install-skills` does
only that). Then start any agent from
that directory and paste `.free-agents/prompts/coordinator.md`.

## Exit codes

`run.sh`: 0 ok · 1 the work did not pass its checks · 2 exhausted · 3 setup ·
4 network down · **5 no lane free (requeue — nothing was tried and nothing is
broken)** · 6 refused inside a worker · **7 the worker asked a question instead
(not a failure)**.
`orch.sh`: 0 nothing failed (blocked tasks and questions are not failures) ·
1 a task or the project check failed, or the work did not land or push.

## Gotchas that cost real time

- These CLIs **exit 0 on hard failures** (hermes returns 0 on HTTP 404 and on a
  billing refusal). Classify on output, never on exit code.
- A route is `(agent, model, provider)`. `hermes -m X` resolves against its *active*
  provider only; omit `--provider` and every model from another gateway 404s and
  looks dead.
- A model can write to an absolute path regardless of any flag. Verify.
