# free-agents-free-models

[![tests](https://github.com/rcsoftinc/free-agents-free-models/actions/workflows/tests.yml/badge.svg)](https://github.com/rcsoftinc/free-agents-free-models/actions/workflows/tests.yml)

Run real coding work on **free models** across several agent CLIs (opencode, kilo, hermes, copilot, cursor, agy, pi) without a rate limit ever stopping you, and without two workers fighting over the same API key.

[English](README.md) | [Español](README.es.md)

## What it is

A scheduling layer that turns free AI models into parallel build lanes. The core insight: **a bucket is one wallet — one `(provider, credential)` pair — and the wallet is the unit of rate limiting, therefore the unit of scheduling.**

Give each agent a different free API key, and you get more lanes. opencode, kilo, and hermes each ship with their own free models, and each accepts additional gateway keys. Every distinct credential is an independent quota you can run in parallel.

The scheduling unit is the **credential**, not the agent:
- **Different keys → real parallelism.** Two agents with different keys are two lanes even when running the same model.
- **The same key in two agents is ONE lane.** Running both does not go faster — it races that single key into its own rate limit. The tool detects this automatically and flags it as a shared wallet.

## Environment

**Linux and macOS** run natively. **Windows requires WSL2** — all agents (opencode, kilo, hermes, pi, copilot, cursor, agy) must be installed inside the WSL environment, and `.free-agents` runs from there. The tool itself is pure shell — no native Windows build exists.

Inside WSL:
- Use an Ubuntu or Debian distro
- Install Node.js 18+ and Python 3.11+
- All agent CLIs go into `/usr/local/nodejs/bin/` or `~/.local/bin/`
- The registry at `~/.local/state/free-agents` is WSL-native

You can trigger runs from Windows PowerShell or VS Code Remote — but the agents and the `fa` binary live in Linux.

## How it works

You work inside an agent's TUI the way you always have. The difference is that the agent has access to parallel lanes and decides when to use them.

> **New to this?** [`docs/WALKTHROUGH.md`](docs/WALKTHROUGH.md) tells the whole flow as a short story: one small project, from `mkdir` to production, from the director's chair - every prompt, decision and check along the way.

### Step 1: Open your TUI

Open any supported agent (opencode, kilo, hermes, pi, agy, copilot, cursor). Use tmux or herdr to see multiple windows at once — this is the recommended setup because you'll see workers being launched in their own windows.

### Step 2: Paste the coordinator prompt

Paste `.free-agents/prompts/coordinator.md` into the TUI at the start of a session. The agent reads it, runs `fa doctor` to check the machine, and from that point on it's the coordinator — it decides what to build, when to split work, and how to dispatch.

### Step 3: Work normally

Talk to the agent. Ask it to build something, research something, fix something. The agent picks the mode:
- **Small task** → does it directly in your TUI
- **Anything slower than a reply** → writes a spec, naming the files the worker should read, and runs it in the background (`--detach`), then comes straight back to you - you keep asking it things while the work runs
- **Multi-part build** → writes the task graph and dispatches it in the background, in parallel across your lanes where the pieces are independent

At the start of every reply it checks `fa jobs --news`, and when a job has ended it reads `fa review`, checks the diff and the tests, answers what a worker asked (or brings you the question when only you can answer it), and tells you what landed. That is the coordinator prompt's **director mode**: you decide, it stays available. Tell it to work in the foreground whenever you'd rather wait.

### Step 4: Monitor (optional)

Open another terminal and run `fa status` to see what's running - task progress, plus any background jobs; `fa jobs --follow <id>` streams one job's log until it ends. Inside [herdr](https://herdr.dev), every background job opens a pane of its own beside the coordinator's, so you don't need the other terminal at all (see Background work below).

When it finishes, the orchestrator prints an exit report: what landed and where, verification status, remaining work, and any question waiting on you. `fa review` shows it again later, task by task.

## Visual Guide

### 1. What is a lane?

A lane is one wallet — one `(provider, credential)` pair. The wallet is the unit of rate limiting, therefore the unit of scheduling.

```
┌─────────────────────────────────────────────────────────────┐
│  LANE = one wallet = one (provider, credential) pair       │
├─────────────────────────────────────────────────────────────┤
│                                                             │
│  ┌──────────────┐    ┌──────────────┐    ┌──────────────┐  │
│  │  Credential  │    │    Models    │    │    Health    │  │
│  │              │    │              │    │              │  │
│  │  provider:   │───▶│  model_a     │    │  state: ok   │  │
│  │  openrouter  │    │  model_b     │    │  failures: 0 │  │
│  │  fp: 845a..  │    │  model_c     │    │  cooldown: - │  │
│  └──────────────┘    └──────────────┘    └──────────────┘  │
│                                                             │
│  Different keys = different lanes = real parallelism        │
│  Same key in two agents = ONE lane = they race each other   │
└─────────────────────────────────────────────────────────────┘
```

#### Credential collapse

```
  hermes ──▶ nous:9162a7f63a81 ──┐
                                 ├──▶ SAME LANE (one wallet)
  opencode ──▶ nous:9162a7f63a81 ─┘

  opencode ──▶ openrouter:845a3f963b8a ──┐
                                          ├──▶ DIFFERENT LANES (parallel)
  pi ──▶ openrouter:131083dc00f2 ────────┘
```

### 2. What happens when you run a task?

```
  ┌─────────┐
  │  fa run │
  │ "task"  │
  └────┬────┘
       │
       ▼
  ┌──────────────┐     ┌──────────────┐
  │  PLAN        │────▶│  Task spec   │
  │  goal → spec │     │  + read list │
  └──────┬───────┘     │  + decisions │
         │             └──────────────┘
         ▼
  ┌──────────────┐
  │  DISPATCH    │
  │  pick lane   │
  └──────┬───────┘
         │
         ▼
  ┌──────────────┐     ┌──────────────┐
  │  INVOKE      │────▶│  Agent runs  │
  │  agent + model│     │  the task    │
  └──────┬───────┘     └──────────────┘
         │
         ▼
  ┌──────────────┐
  │  CLASSIFY    │
  │  output      │
  └──────┬───────┘
         │
    ┌────┴────┐
    │         │
    ▼         ▼
┌───────┐ ┌───────┐
│  OK   │ │ FAIL  │
└───┬───┘ └───┬───┘
    │         │
    │         ▼
    │    ┌──────────┐     ┌──────────────┐
    │    │  RETRY   │────▶│  Same lane,  │
    │    │  same lane│     │  same model  │
    │    └────┬─────┘     └──────────────┘
    │         │
    │    ┌────┴────┐
    │    │         │
    │    ▼         ▼
    │ ┌───────┐ ┌──────────┐
    │ │  OK   │ │ EXHAUSTED│
    │ └───────┘ └────┬─────┘
    │                │
    │                ▼
    │         ┌──────────────┐
    │         │  FALLBACK    │
    │         │  next lane   │
    │         └──────┬───────┘
    │                │
    │           ┌────┴────┐
    │           │         │
    │           ▼         ▼
    │        ┌───────┐ ┌───────┐
    │        │  OK   │ │ FAIL  │──▶ circuit breaker
    │        └───────┘ └───────┘    (cooldown wallet)
    │
    ▼
┌──────────┐
│  DONE    │
│  report  │
└──────────┘
```

There is a third outcome besides OK and FAIL: the worker **asks**. A reply that ends with a `---QUESTION---` line is not work - no check runs on it and its lane is not blamed - and the task waits for an answer (see [Background work](#background-work-the-coordinator-stays-free)).

### 3. How does the orchestrator think?

```
                    ┌─────────────────┐
                    │  fa orch run    │
                    │  tasks.json     │
                    └────────┬────────┘
                             │
                             ▼
                    ┌─────────────────┐
                    │  Work splits?   │
                    │  ≥2 tasks,      │
                    │  disjoint files │
                    └────────┬────────┘
                             │
                    ┌────────┴────────┐
                    │                 │
                   YES               NO
                    │                 │
                    ▼                 ▼
           ┌───────────────┐  ┌───────────────┐
           │  Lanes ≥ 2?   │  │  WORK DIRECT  │
           │  fa lanes -v  │  │  (one task)   │
           └───────┬───────┘  └───────────────┘
                   │
           ┌───────┴───────┐
           │               │
          YES              NO
           │               │
           ▼               ▼
    ┌──────────────┐  ┌──────────────┐
    │  DISPATCH    │  │  WORK DIRECT │
    │  parallel    │  │  (one lane)  │
    │  + isolation │  └──────────────┘
    └──────┬───────┘
           │
           ▼
    ┌──────────────┐
    │  PER TASK:   │
    │  pick lane   │
    │  by ranking  │
    │  + health    │
    └──────┬───────┘
           │
           ▼
    ┌──────────────┐
    │  RUN         │
    │  agent +     │
    │  model       │
    └──────┬───────┘
           │
           ▼
    ┌──────────────┐
    │  VERIFY      │
    │  files exist │
    │  tests pass  │
    └──────┬───────┘
           │
    ┌──────┴──────┐
    │             │
   FAIL          PASS
    │             │
    ▼             ▼
  ┌──────┐   ┌──────────┐
  │RETRY │   │  MERGE,  │
  │or    │   │  check,  │
  │FALLB.│   │  land    │
  └──────┘   └──────────┘
```

### 4. Concrete scenario: "Build a React dashboard"

Using the actual registry state (8 lanes, 163 free models):

```
┌─────────────────────────────────────────────────────────────────┐
│  REGISTRY: 8 lanes, 163 free models                            │
├─────────────────────────────────────────────────────────────────┤
│                                                                 │
│  opencode:zen             ── opencode    4 free (hosted)        │
│  openrouter:845a3f963b8a  ── opencode   27 free (OR key 1)     │
│  openrouter:131083dc00f2  ── pi         13 free (OR key 2)     │
│  kilo:anon                ── kilo       23 free (no key)       │
│  nous:6b7db10dba77        ── hermes      7 free (Nous key)     │
│  copilot:bbc7cfd0e9b0     ── copilot     1 (metered, last)     │
│  cursor:eca81fa11190      ── cursor      1 (metered, last)     │
│  antigravity:67da9cad9d70  ── agy        14 (metered, last)     │
│                                                                 │
└─────────────────────────────────────────────────────────────────┘

SCENARIO: "Build a React dashboard with tests"

┌─────────────────────────────────────────────────────────────────┐
│  STEP 1: PLAN                                                   │
│  ┌─────────────┐  ┌─────────────┐  ┌─────────────┐             │
│  │ Task A: API │  │ Task B: UI  │  │ Task C: Tests│            │
│  │ src/api.js  │  │ src/components│ │ src/tests/  │            │
│  │ deps: []    │  │ deps: [A]   │  │ deps: [A,B] │             │
│  └──────┬──────┘  └──────┬──────┘  └──────┬──────┘             │
│         │                │                │                     │
│         ▼                ▼                ▼                     │
│  ┌─────────────────────────────────────────────────────────┐   │
│  │  STEP 2: DISPATCH (parallel where possible)             │   │
│  │                                                         │   │
│  │  Task A ──▶ openrouter:131083dc00f2 (pi, 13 models)    │   │
│  │  Task B ──▶ opencode:zen (hosted, no credential)       │   │
│  │  Task C ──▶ kilo:anon (23 models, no key)             │   │
│  │                                                         │   │
│  │  All three run SIMULTANEOUSLY on independent wallets   │   │
│  └─────────────────────────────────────────────────────────┘   │
│         │                                                       │
│         ▼                                                       │
│  ┌─────────────────────────────────────────────────────────┐   │
│  │  STEP 3: EXECUTE                                         │   │
│  │                                                         │   │
│  │  pi runs api.js ──────────────▶ ✓ success               │   │
│  │  opencode runs components ────▶ ✓ success               │   │
│  │  kilo runs tests ─────────────▶ ✗ failure               │   │
│  │       │                                                 │   │
│  │       └──▶ FALLBACK to next lane: nous:6b7db10dba77     │   │
│  │           hermes runs tests ──▶ ✓ success               │   │
│  └─────────────────────────────────────────────────────────┘   │
│         │                                                       │
│         ▼                                                       │
│  ┌─────────────────────────────────────────────────────────┐   │
│  │  STEP 4: VERIFY & REPORT                                │   │
│  │                                                         │   │
│  │  ✓ api.js exists, syntax OK                             │   │
│  │  ✓ components/ exists, syntax OK                        │   │
│  │  ✓ tests/ exists, syntax OK                             │   │
│  │                                                         │   │
│  │  Files changed: 12                                      │   │
│  │  Verification: all pass                                 │   │
│  │  Remaining work: none                                   │   │
│  └─────────────────────────────────────────────────────────┘   │
│                                                                 │
└─────────────────────────────────────────────────────────────────┘
```

### 5. Failure handling: "Keep things running no matter what"

```
┌─────────────────────────────────────────────────────────────────┐
│  FAILURE MODES AND RESPONSES                                    │
├─────────────────────────────────────────────────────────────────┤
│                                                                 │
│  1. MODEL RETURNS GARBAGE                                       │
│     ┌──────────┐    ┌──────────┐    ┌──────────┐              │
│     │ classify │───▶│  RETRY   │───▶│  same    │              │
│     │ = soft   │    │  same    │    │  lane    │              │
│     └──────────┘    │  lane    │    └──────────┘              │
│                     └──────────┘                                │
│                                                                 │
│  2. RATE LIMITED (429)                                          │
│     ┌──────────┐    ┌──────────┐    ┌──────────┐              │
│     │ classify │───▶│ FALLBACK │───▶│ next     │              │
│     │ = 429    │    │ next lane│    │ healthy  │              │
│     └──────────┘    └──────────┘    └──────────┘              │
│                                                                 │
│  3. CREDENTIAL DEAD (401, billing)                              │
│     ┌──────────┐    ┌──────────┐    ┌──────────┐              │
│     │ classify │───▶│ FALLBACK │───▶│ next     │              │
│     │ = auth   │    │ skip lane│    │ lane     │              │
│     └──────────┘    └──────────┘    └──────────┘              │
│                                                                 │
│  4. CONSECUTIVE FAILURES                                        │
│     ┌──────────┐    ┌──────────┐    ┌──────────┐              │
│     │ 3 fails  │───▶│ CIRCUIT  │───▶│ FREEZE   │              │
│     │ in a row │    │ BREAKER  │    │ wallet   │              │
│     └──────────┘    └──────────┘    │ 15 min   │              │
│                                     └──────────┘              │
│                                                                 │
│  5. ALL LANES EXHAUSTED                                         │
│     ┌──────────┐    ┌──────────┐                               │
│     │ no lanes │───▶│ TASK     │                               │
│     │ healthy  │    │ FAILS    │                               │
│     └──────────┘    └──────────┘                               │
│                                                                 │
└─────────────────────────────────────────────────────────────────┘
```

### 6. Metered lanes: when they're used

```
┌─────────────────────────────────────────────────────────────────┐
│  LANE SELECTION ORDER (auto mode)                               │
├─────────────────────────────────────────────────────────────────┤
│                                                                 │
│  1. Free lanes (unlimited)                                      │
│     ┌─────────────────────────────────────────────────────┐    │
│     │  kilo:anon, opencode:zen, openrouter:*, nous:*,     │    │
│     │  pi:*                                               │    │
│     └─────────────────────────────────────────────────────┘    │
│                                                                 │
│  2. Metered lanes (depleting)                                   │
│     ┌─────────────────────────────────────────────────────┐    │
│     │  copilot:bbc7cfd0e9b0 (200 credits, renews Oct 1)  │    │
│     │  cursor:eca81fa11190 (metered)                     │    │
│     │  antigravity:67da9cad9d70 (metered, weekly)         │    │
│     └─────────────────────────────────────────────────────┘    │
│                                                                 │
│  Metered lanes are tried LAST, only when all free lanes are     │
│  busy, cold, or exhausted. Copilot and cursor cannot bill you:  │
│  they stop when credits run out and renew monthly. agy has      │
│  weekly limits, and its pricing page makes no such promise.     │
│                                                                 │
│  --no-metered  → skip step 2 entirely                          │
│  --allow-metered → force step 2 even if free lanes available   │
│                                                                 │
└─────────────────────────────────────────────────────────────────┘
```

## Setup (one-time)

```sh
cd myproject
gh repo clone rcsoftinc/free-agents-free-models .free-agents
.free-agents/setup.sh
```

That one script is the whole setup: it installs missing system dependencies
and agent CLIs, provisions credentials where it safely can, guides you
through the rest, and bootstraps the registry — and prints "Ready." only when
a lane can take work. On a new machine that takes two runs (below). The three
subsections are what it does, in detail, not separate steps you also need to
run.

> **Windows note:** all agents must be installed inside WSL2, and `.free-agents` runs from there. See [Environment](README.md#environment).

### Missing dependencies and agent CLIs

`setup.sh` checks for the system tools (jq, curl, flock, sqlite3, timeout, git)
and installs the missing ones with apt. For each agent CLI it does not find
(opencode, kilo, hermes, copilot, cursor, agy, pi) it offers the vendor's own
install script - the same `curl -fsSL <url> | bash` line the vendor's page
gives, named in `bin/lib/adapters/<agent>.sh`; the seven lines, and where each
one puts its binary, are in [docs/SETUP.md](docs/SETUP.md#1-agent-clis). Use
`FA_AUTO_INSTALL=1` to skip the questions (with no terminal to ask on, a
question reads as no):

```sh
FA_AUTO_INSTALL=1 .free-agents/setup.sh
```

A CLI installed this way is on PATH for the rest of that run and in every new
shell; the shell you ran setup from needs the `export PATH=...` line setup
prints at the end.

herdr is offered the same way, as optional: inside it every job gets a tab,
and fa runs the same without it. `FA_AUTO_INSTALL=1` leaves it out unless
`FA_INSTALL_HERDR=1` is set as well, since a terminal workspace is a
preference, not something fa needs; `fa doctor` notes whether it is there.

**On a new machine, setup takes two runs.** The first run installs everything
and ends `Not ready yet`, with the list of agents that have no account behind
them and the step that gives each one an account - a login is consent, so
nothing here does it for you. Log in or paste keys, then run it again: the
second run finds the credentials, builds the registry of lanes from them (or
refreshes one that has gone stale) and ends `Ready.` Every run ends with the
same verdict, and its exit code says it too: 0 when a lane can take work, 1
when none can, 3 when a system tool is missing - so `setup.sh && ...` is safe
to script.

### Credentials on a fresh machine

Installing the CLIs is not the same as logging into them. `setup.sh` also
handles credentials, in two tiers:

- **opencode, kilo, pi** need nothing but a raw API key. Copy
  `keys.env.example` to `keys.env` (gitignored), paste a **different**
  OpenRouter key on each line you want to use — the same key twice is one
  wallet, not two — and `setup.sh` writes each one straight into that
  agent's own config file. No `keys.env`, no problem: this step is a silent
  no-op.
- **copilot, cursor, agy, hermes** need a real account login, which nothing
  can safely do on your behalf. `setup.sh` detects who's already logged in,
  offers each remaining one's login step interactively, and — whether you
  logged in right there or skipped it — prints a final summary of every
  account still not logged in, with the exact command for each, plus what to
  run afterward: `.free-agents/setup.sh` or `fa bootstrap` again, to pick up
  whatever you just logged into.

Full detail, including the exact file each credential lives in and why some
of the guided-login commands are marked "unverified guess": `docs/SETUP.md`.

### Registry bootstrap

On a machine with no registry yet, `setup.sh` runs `fa bootstrap` itself
(~2 min, contacts each provider once to see what your credentials reach,
stores no secrets) and prints your lane count when it's done — you do not
need to run it separately. Skip this with `--no-bootstrap` if you want to
review credentials first and bootstrap later by hand.

**A wallet can drop out.** If no model on a wallet answers its probe, it stops
counting as a lane and gets no tasks until one does. `fa doctor` and `fa lanes -v`
name it and repeat what the provider said, and the coordinator tells you. A
setting at the provider that refuses its free models (opencode's "Allow free
endpoints that train on request data", OpenRouter's data policy) is named as
that, with the line to act on: turn it on, then recheck. The daily refresh
rechecks it; to recheck sooner, run `fa probe --bucket <id>` or ask your
coordinator to. Details:
[When a wallet drops out](docs/SETUP.md#when-a-wallet-drops-out).

**A lost lane is said, not just recorded.** Each wallet that needs you - its
sign-in refused, its allowance spent, nothing answering, a provider setting in
the way, or a credential discovery no longer finds - is a `LOST` line in
`fa doctor` and in the refresh log, with the date it went out, what the
provider said and what to do. A wallet that drops out of discovery is kept as
*gone* for 14 days (`FA_GONE_DAYS`), so a key you removed on purpose stops
being mentioned. The coordinator also hears it between sessions: `fa jobs
--news`, which it runs every turn, says `lane out:` the first time and
`lane back:` when the lane works again, once each. Doctor counts free and
metered lanes apart ("6 healthy lane(s) (3 free, 3 metered)") and warns when
no free lane works, because metered allowances run out.

### Permissions

You approve work at the task level, through the coordinator, and workers never
stop to ask about a command. **Do not start herdr or the agents as root:** every
worker and every command it runs would be root too. Workers cannot use `sudo`, so
when work really needs root, you run it, or the coordinator does from exact commands
you allow in sudoers. Details:
[Permissions](docs/SETUP.md#permissions-running-without-approving-every-command).

### First run

If `setup.sh` flagged any accounts as not yet logged in and you want them,
log in now and re-run `.free-agents/setup.sh` (its own summary tells you
this). Otherwise, start your preferred agent (opencode, kilo, hermes, pi, agy, copilot, cursor) and pass it the coordinator prompt:

```
.free-agents/prompts/coordinator.md
```

The agent reads it, runs `fa doctor`, and becomes the coordinator — it decides what to build, when to split work, and how to dispatch across your lanes.

## Agent roles

Each agent brings something different beyond just its tooling — different model access, different containment semantics, different failure modes. Here's what each one adds to your pool:

### opencode

Two distinct wallets. First, **zen models** — hosted by opencode itself, no credential needed, 4 free models (zen). Second, any OpenRouter key you configure, giving you access to 200+ community models. Opencode uses `--dir` for containment (real process isolation), which makes it one of the safest lanes for parallel work. Its model list includes context size and max output, so the scheduler can match task complexity to model capacity.

### kilo

The **biggest unauthenticated pool** — 23 free models with no key needed at all. It also accepts OpenRouter keys via `kilo.jsonc`, so you can stack it with a different key than opencode to double your OpenRouter lanes. Kilo uses `--dir` for containment. Its models include output modality (text, audio, etc.), which helps the scheduler avoid sending text tasks to audio models. Watch for: it can be verbose — classify on output patterns, not exit code.

### hermes

The **multi-provider generalist**. It reaches Nous, Kilo gateway, OpenRouter, and others through a single CLI — each becomes a separate lane. Hermes is the only agent that reads gateway-specific free signals (isFree, zero pricing, `:free` suffix), so it surfaces models others miss. Containment is different: it ignores `--dir`, so fa uses `HOME` redirection instead. Its OAuth tokens rotate hourly — the registry fingerprints the stable subject, not the token.

### pi

The **OpenRouter lane**. Pi backed by OpenRouter lists hundreds of models, and fa uses only the `:free` ones (13 when last checked). It's a strong general-purpose worker: it runs in the task's workdir (it has no `--add-dir`), straightforward `--model` + `--print` invocation, standard OpenRouter catalog with clear context sizes. Watch for: `:batch` models are a discounted paid tier, not free, so the adapter never treats them as free.

### agy (Antigravity)

The **Google-quality lane** with 14 models (Gemini, Claude, GPT-OSS). It is metered: Antigravity's $0 tier has weekly rate limits, so it is tried last, and `agy` publishes no balance to check. Uses Google OAuth — the adapter fingerprints the refresh token (stable) so token rotation doesn't create duplicate lanes. Uses `--add-dir` for containment. Useful when you want models from Google's ecosystem without managing an API key directly. The `--print` flag makes it non-interactive and script-friendly.

### copilot

The **metered safety net**. 200 monthly credits, renews monthly, `overage_permitted: false` — it stops rather than bills. Auto-routed (no model selector, one bucket with "auto"). Tried last by default, only when all free lanes are busy or cold. Uses `--allow-all` + `--add-dir` for containment. Its strength is not volume but reliability — GitHub's models tend to be well-tested and current.

### cursor

The **second metered lane**, similar to copilot: auto-routed, depleting monthly allowance, tried last. Reports account email via `cursor-agent status`. Uses `-f` to trust the directory (it refuses to run headless otherwise). Like copilot, its value is as a fallback when free lanes are exhausted — not as a primary worker.

## Orchestration roles

When the coordinator decides a task splits into independent pieces, three conceptual roles emerge. These aren't tied to specific agents — they're about who does what during a run.

### Coordinator (you, in the TUI)

The agent you're talking to. It decides what to build, keeps small work for itself, and dispatches the substantial, self-contained pieces to workers.

Its job is to:
- **Hold context** — your TUI session has the project and the conversation; a worker has neither. What every task must know goes once into the decision log, `.orch/decisions.md`, which every worker gets whole; what one task must know goes in its prompt or its `read` list. Keep the log to decisions, one per line: it is in every prompt, so a run start says its size and warns past ~1500 tokens (`FA_DECISIONS_WARN_TOKENS`).
- **Point, don't paste** — a worker works in a copy of the project and can open any file in it, but knows nothing of the conversation. Name what it must read first in the task's `read` list (the code it extends, the style to match, the spec it implements) and keep the prompt for what no file says: the decision, the interface, the edge cases, what not to touch. In a git project the copy is the last commit plus what the run has committed, never what is uncommitted, so commit what a worker must see: a `read` path that is only in your working directory is refused, with that reason.
- **Requirements travel verbatim** — exact strings, error messages, formats and examples are never reworded, shortened or translated on their way to a worker. They go word for word, in their own language, into a committed file named in `read`, one numbered item each, and the prompt points at them ("implement S1-S4 of docs/specs/export.md"). A paraphrase drops exactly the detail a check looks for: in [gentle-shell#1718](https://github.com/Gentleman-Programming/gentle-shell/pull/1718), a 73-line spec handed over in paraphrase left 13 of its 26 hidden checks failing, and handing it over by reference was the fix.
- **Guard the gate** — only split when 2+ tasks have disjoint file sets AND 2+ lanes are available. With one lane, working directly is strictly better.
- **Keep the small things** — one-line fixes, renames, config tweaks, glue files cost a lane more than they cost you. If writing the spec takes about as long as doing the work, do the work.
- **Answer what workers ask** — a worker that would have to guess asks instead, and its task waits. Answer from what you know (`fa answer <task> "<answer>"`, with `--all` when it holds for every task), or take the question to the user when it is theirs to decide.
- **Record judgment** — the tool sees outputs, not intent. When a spec was ambiguous, a split caused a collision, or a worker missed the point, write it with `fa findings`. Those observations are lost when the session closes.

### Background work: the coordinator stays free

`fa run` and `fa dispatch` normally hold the coordinator until the work is done, and while they do, you can't ask it anything. Add `--detach` and the same work starts in the background; the command returns at once with a job id, and the conversation is yours again.

```sh
fa run --detach "fix the parser bug described in ISSUE.md"   # one task, one worker
fa dispatch --detach                                          # the plan in .orch/tasks.json
fa dispatch --detach "add OAuth login"                        # plan it too, in the background
fa jobs                 # this project's background jobs: running / done / FAILED / DIED
fa jobs j3              # one job: state, exit code, the last lines of its log
fa jobs --follow j3     # stream its log until it ends
fa status               # task progress, with background jobs at the end
fa review               # what the last run did: per task its end, model, check, commit, files
fa answer api "uuid4"   # answer the question a worker asked instead of guessing (--all: for every task)
fa jobs --clean         # drop the finished ones
```

- **Workers share what was decided, through you.** They never talk to each other - one-shot CLIs cannot listen mid-run, and a confident mistake would spread to every worker that read it. Two things carry the shared context instead:
  - **The decision log**, `.orch/decisions.md` (or `decisions:` in config.yaml): what holds for every task - names, formats, interfaces, choices made. fa puts it, whole, into every worker's prompt: each task, each fix round, `fa run` and the planner. It is read from your working directory, so a decision you write down reaches the next task even while a run is going. The coordinator is its only writer; keep it to decisions, one per line.
  - **Questions.** A worker that would have to guess - the task reads two ways, it contradicts the code or a decision, it needs something it does not have - stops and ends its reply with a `---QUESTION---` line and its question, the options and its pick. That reply is not work: no check runs, the lane is not blamed, what it changed is kept apart as a patch, and the task waits - with what depends on it - while the rest of the run goes on. `fa status` shows it (`ASKED`), `fa jobs --news` says it is waiting. `fa answer <task> "<answer>"` answers it: the task runs again with the question and the answer, in the same run if it is still going, otherwise on `fa resume`. `--all` adds the answer to the decision log too, so one question answered once reaches every worker. `ask: no` in config.yaml lets workers make the call themselves.
- **Each run leaves a review.** `fa review` prints `.orch/results/_review.txt`, written when a run ends: the branch it built on, how much it committed and the `git diff` for all of it, whether it landed (or why not, with the `git merge`), the project check, and per task how it ended (done and by which model, failed and why, waiting on you and for what), whether its own check passed, its attempts, its commit with `git show <sha>` and the files it changed, and what fa dropped or put back. A `fa run` ends with the same for its one commit. It says where to look; reading the diff is still the review.

- **Splitting is still the gate's call.** A detached dispatch runs the plan whatever its shape - a chain simply runs one task at a time - because the point is not speed but keeping the coordinator available. Whether it *parallelises* is still decided by the gate: genuinely independent tasks on 2+ lanes.
- **It works in its own copy.** In a git project, every run - a dispatch or a `fa run`, in the foreground or detached - builds on its own branch in its own worktree under `.orch/worktrees/`, from your last commit, and never writes in your working directory while it runs. At the end it **lands** into the branch it started from: a fast-forward, or a merge commit when your branch moved meanwhile and git says the two merge cleanly. Otherwise - a conflict, an uncommitted change of yours in a file the run changed, you switched branch, the project check fails - nothing of yours is touched: the work waits on its branch, `fa status` says why, and `git merge <branch>` takes it. Workers see only what is committed, so commit first what they must read. Without git, with no commit yet, or with `FA_IN_PLACE=1`, a run works in your directory as before.
- **Hands off its files anyway.** A detached dispatch prints the files its plan declares. If you edit one too, the landing stops rather than mix the two.
- **One run per project.** While a plan is running, a second `fa dispatch` or `fa resume` in that project is refused - two runs replaying one journal would each dispatch the same tasks. Detached `fa run` jobs are separate and can run side by side, one lane each.
- **The coordinator keeps its own wallet.** fa finds which agent CLI it is running under (by walking up its own process tree) and keeps workers off every wallet that agent reaches - otherwise a worker and your conversation race one rate limit, and the coordinator starts failing mid-build. `fa lanes -v` and `fa doctor` show what is held back; the dispatch gate counts only the lanes left. If the coordinator's wallet is the only lane, it is shared rather than leaving work stuck. `FA_COORDINATOR=none` turns it off.
- **Inside herdr, every job gets a tab.** When fa runs inside a herdr pane (`HERDR_ENV=1`), a detached job opens a tab that follows its log, your focus left where it was, and each task of a `fa dispatch` opens its own, showing only that task's lines. What an agent prints appears there as it prints it, and every few seconds fa adds the time spent and the files changed, which is all you get from a CLI that prints nothing until it ends (pi, hermes). The tab and the sidebar name the agent working there, `working` and then `done` - or `blocked` when a worker asked a question and the work waits on your answer - and a notification says how a job ended (with herdr's attention sound on a failure or a question). fa supplies those names: agents run in the background with no terminal, so herdr can't recognize them itself, and you can't type to them. The tab is only a window: closing it stops nothing, and herdr being down or slow never fails or stalls a job (every call is time-boxed). `fa jobs --clean` closes the tabs of finished jobs - only ones fa opened. `FA_HERDR=0` turns it off.
- **It outlives its caller.** A job runs in its own session with its own log, so an agent CLI that ends a shell call (or kills it) does not take the job down. A job that dies anyway - the machine went to sleep - shows as `DIED`, never as running.

Small work is still faster done directly: a worker starts cold, on a free model, without this conversation. Detach what would otherwise keep you waiting.

### Workers (dispatched agents)

Cold-start agents that receive a written task, run it in a copy of the project, and report back. They don't talk to you or to each other and don't see other tasks; when a task would make one guess, it asks the coordinator instead of guessing.

Their constraints:
- **Workers never dispatch.** Every agent fa launches is marked as a worker (`FA_DEPTH`), and `fa run`, `fa dispatch`, `fa plan`, `fa resume` and the rest of what launches agents refuse inside one (exit 6). AGENTS.md is read by workers too; without this, a worker that decided to hand its task on would start another layer of workers. Two levels, always: coordinator and workers.
- **No shared state** — in a git project the run works in a worktree of its own, and tasks that run in parallel each get a pool slot of their own (`--isolate`, switched on by itself for them); a worker sees nothing of the others. What they share comes through the coordinator: the decision log, the handoffs of the tasks they depend on, and answers.
- **No conversation** — the worker never sees this conversation. Its prompt, the decision log and its `read` list are all it knows of what you decided.
- **It reads what it is pointed at** — `"read": ["docs/spec.md", "src/util.js"]` in tasks.json lists the files a task's worker reads first, from its own copy of the project; the prompt says so and names them, nothing of them is pasted in. Each path must be inside the project and there when the task starts: in the project already, or in `files` of a task it depends on (directly or through another; a folder counts when such a task writes inside it). One that is neither is a spec error, so `fa orch run` (a dry run too) and `fa dispatch --detach` refuse the plan before any agent starts, naming the task and the path, and `fa plan` rejects a planner's graph that has one.
- **Declared files are enforced** — overlapping tasks never run together. Files are checked after execution; byte-identical files count as unverified.
- **Tests stay the tests** — files listed as read-only (`readonly:` in `.orch/config.yaml`, which a new project gets for its test folders and CI files, plus a task's own `"readonly"`) are snapshotted before a worker runs and put back after every one of its calls, *before* any check — so a worker can no longer pass its `verify` by editing the test it failed. Restored from that snapshot, not from git, so your own uncommitted edits survive. A task may still write any file it declares in `files`. `fa status` notes what was put back (`fa findings` records who tried), and lists anything a task changed **outside** its declared files: dropped - not committed, so it never lands, and kept as `.orch/results/<task>.undeclared.patch` - or, in a project without git, kept in place. `fa run` applies the project's list too; `--writable FILE` exempts a file.
- **A task can define its own "done"** — `"verify": "./gradlew test --tests '*Parser*'"` in tasks.json (or `fa run --verify "..."`) runs in the task's workdir once the worker reports success, and only exit 0 counts. A failure goes back to the same worker, on the same lane, with the whole task and the command's output, for up to `--validate-rounds` checks; the ranking learns from the verified outcome, not the worker's claim. If it still fails past its rounds and the orchestrator retries it (`TASK_RETRIES`, 2 by default), the retry is told which check the earlier attempt failed and how, and whether that attempt's changes are still in the directory (in place) or gone (an isolated worktree is reset first); a first attempt is told nothing. `fa status` marks verified tasks and shows a failed command so you can run it yourself. Scope the command to its task: in a parallel run each worktree has only its own changes.
- **The whole project, checked before a run lands** — `verify:` in `.orch/config.yaml` (say `npm test`, `dotnet test`, `./gradlew test`) is the project's own check. Each task's `verify` proves that task; two tasks can each pass theirs and still break each other. So once a run's tasks are done, fa runs this on the run's branch - exactly what would land - and when it fails sends one worker to fix it — with the check's output, the read-only files held, and the check itself as that worker's `verify`. It runs only when something new was done since it last ran. `fa status` shows how it ended, and a check nobody could fix fails the run and holds its work back on its branch. `FA_PROJECT_FIX=0` reports without fixing.
- **A fresh checkout gets what git does not carry** — `setup:` in `.orch/config.yaml` (say `npm ci`, `pip install -e .`, `dotnet restore`) runs once in every new worktree before any task runs there: the run's own worktree, a pool slot, a `fa run` slot, and again in each when the line changes. A worktree has only what git carries: an ignored `.env` or `node_modules` has to come from `setup:` (say `npm ci && ln -sf ../../../.env .env`). What it installs stays between tasks (a slot with a setup is reset to HEAD keeping its ignored files), so a task's `verify` or the project check does not fail for a missing install. A failing setup is reported (`fa status`) and the tasks still run; `FA_SETUP_TIMEOUT` (1800s) bounds it.
- **Category matters** — tasks declare a category (`coding`, `reasoning`, `research`, `general`, `fast`). The scheduler tracks which models succeed per category and ranks future picks accordingly. A model good at coding may be bad at research — the category keeps that signal separate.
- **Complexity is optional context, not a gate (yet)** — a task can declare `"complexity": "trivial" | "standard" | "substantial"`. `fa dispatch` surfaces it (a hint when every task in a batch is trivial) but does not yet branch on it; a real batch-dispatch mode for grouping trivial tasks onto one lane is on the roadmap, not built.

### Work that waits

Some tasks can't be done yet: they need credentials you don't have, a service that isn't provisioned, or a decision only you can make. Mark them with a `blocked` field — they're never dispatched, never counted as failures, and anything depending on them waits with them. When you unblock them, `fa resume` picks them up. The coordinator should ask before assuming something is blocked.

A task whose worker asked a question waits the same way, without anyone marking it: not dispatched again, not a failure, its dependents waiting with it, until `fa answer` (see Background work above).

### Handoffs

Tasks that have dependents pass context forward via a structured block at the end of their output:

```
---HANDOFF---
decisions: <what you chose and why>
rejected: <alternatives considered and why they were rejected>
open: <questions or decisions the next task must make>
```

This block is given to tasks that declared this one as a dependency. If a task writes nothing, its dependent gets a fixed caution line instead of a silent gap — "no handoff was provided, verify this dependency's output directly."

The handoff is **not** a summarizer — no extra model call, no lane spent. The worker is already generating output; we just structure its ending.

A task can add one more line — `result: <one-line JSON>` — but only when something downstream actually needs it: a dependent task declaring `"when": {"dep": "api", "path": ".decision", "equals": "yes"}` in its own spec will only be asked for that line, and will only run at all if the value matches. An unsatisfied `when` **skips** the task (not a failure — anything depending on the skipped task still proceeds normally).

### Categories of work

| Category | Best for | What the scheduler learns |
|----------|----------|---------------------------|
| **coding** | Implementation, features, bug fixes | Which models write correct code, respect file boundaries, follow specs |
| **reasoning** | Debugging, root cause analysis, design decisions | Which models reason about tradeoffs, trace logic, explain clearly |
| **research** | Comparing options, evaluating approaches, reading docs | Which models synthesize information, cite sources, avoid hallucination |
| **general** | Mixed tasks that don't fit above | Overall model quality across varied work |
| **fast** | Simple queries, formatting, single-file tweaks | Which models are quick without being sloppy |

### Project modes

What happens to a run's work once its tasks are done, per project (`mode:` in `.orch/config.yaml`):

| Mode | What happens |
|------|--------------|
| **strict** (default) | The run builds on its own branch, `fa/<time>`, each task's declared files a commit, and lands in the branch you had checked out — a fast-forward, or a clean merge — for you to review. What cannot land stays on its branch, with the reason |
| **local** | The same; it never touches a remote |
| **push** | The work goes to a new branch, `fa/<time>`, built in its own worktree, so your working directory is never switched or touched. Each task's declared files are committed there. fa pushes it (never forced), opens a pull request — a draft if the project check fails — and waits for the checks GitHub reports on it. A failing check goes to a worker with its log, up to `FA_CI_FIX_ROUNDS` (2) times. A plan keeps its branch and pull request while that is open — `fa resume`, or the same plan run again, adds to it; a new plan, or one whose pull request was merged or closed, starts anew |

Push mode needs git, a remote named `origin` and `gh` logged in; fa refuses to start a run without them. `base: <branch>` sets where pull requests go (default: the branch checked out). With `automerge: true`, fa merges the pull request — but only work something checked: CI passed, or there is no CI and the project check passed. It tries a merge commit, then squash, then rebase, whichever the repository allows; `git pull` in your project afterwards to get it. In push mode a file a task wrote outside its declared ones is not committed, so it never reaches the branch (`fa status` lists it). Every wait is bounded: `FA_CI_APPEAR` (120s for a first check to show up, else "no CI" — except where a workflow runs on pull requests: that one is waited for, however long GitHub takes to start it), `FA_CI_TIMEOUT` (3600s, and a timeout never merges), polled every `FA_CI_POLL` (15s). Tried end to end against real GitHub: a free model's task, CI failing on a rule the task never mentioned, a second worker fixing it from CI's log, CI passing, the pull request merged — in under three minutes.

Set by editing `.orch/config.yaml` directly (there is no `fa config` command).

## How models and harnesses are ranked

Every dispatch walks a ranked chain of `(bucket, model, agent)` candidates —
which wallet, which model, and which CLI harness to route it through. Nothing
is fixed in advance; everything is learned from what has actually worked,
separately per task category, on two independent axes:

**Model ranking.** Per-category success/failure counts, so a model good at
`coding` is never assumed good at `reasoning`. A model with no history yet in
a category falls back to a cold-start guess — context size, a few name
heuristics, and an optional seed opinion you can hand-edit or generate from a
leaderboard in `data/model-seed.json` (see its own `_README` key for the
format, including per-category overrides). The moment real evidence exists
for that category, it wins outright — the guess never competes with it again.

**Agent/harness ranking.** The same model, reachable through two different
CLIs on one wallet (say, both opencode and kilo hold the same OpenRouter
key), is ranked between them too — and if the higher-ranked harness starts
failing, the next attempt automatically falls back to the other harness on
the *same* wallet and model, before ever trying a different model or a
different wallet.

**Evidence fades.** Every count the ranking reads is halved every 30 days
from the day it was written (`FA_HALF_LIFE_DAYS`; `0` keeps lifetime
totals), both when a record is written and when it is read, so a model is
judged on recent form. Free models change under the same name: a model
demoted months ago fades back to a cold start instead of running only once
everything above it has failed. A decay, never a reset. `fa profile` shows
the faded counts, since those are what the ranking sees.

See what the tool has learned, without spending a request:

```sh
fa rank coding      # the full ranked candidate chain for a category
fa profile          # per-harness and per-model record: ok/fail, and lane minutes per pass
```

Beside each rate, `fa profile` shows what a pass cost: the minutes a lane was
held per attempt that passed its checks, with the time of the attempts that did
not. On free lanes that time is the scarce resource, so it is the number that
separates two models with the same pass rate. It is shown, not ranked on.

And when a multi-part goal is worth splitting across lanes at all — instead
of you (or the agent) guessing — is itself a mechanical check:

```sh
fa dispatch "goal"  # plans, then prints its DIRECT vs ORCHESTRATE decision
fa dispatch         # same check, against a task graph you already wrote
```

## Supported agents

| Agent | Location | Identity source | Notes |
|-------|----------|-----------------|-------|
| opencode | `/usr/local/nodejs/bin/opencode` | `~/.local/share/opencode/auth.json` | Also has zen models (hosted, no credential) |
| kilo | `/usr/local/nodejs/bin/kilo` | unauthenticated | 23 free models, no key needed |
| hermes | `hermes` on PATH | `~/.hermes/auth.json` | Multi-provider (nous, kilo, etc.) |
| copilot | `/usr/local/nodejs/bin/copilot` | GitHub OAuth | Metered (200 credits, renews monthly) |
| cursor | `/usr/local/nodejs/bin/cursor-agent` | cursor status | Metered |
| agy | `~/.local/bin/agy` | Google OAuth | Metered (weekly limits; 14+ models: Gemini, Claude, GPT) |
| pi | `/usr/local/nodejs/bin/pi` | `~/.pi/agent/auth.json` | OpenRouter-backed |

## Features

| Feature | What it does |
|---------|--------------|
| **Lane detection** | Discovers every credential your agents hold, attributes each model to its wallet |
| **Parallel dispatch** | Runs independent tasks on separate lanes simultaneously |
| **Its own branch, then it lands** | In a git project every run builds on its own branch in its own worktree, from the last commit, and lands on the branch it started from only when git can do it cleanly; your working directory is never written while it runs |
| **Isolated execution** | Parallel tasks run in pool slots of their own, git worktrees reused across tasks and runs instead of a fresh checkout/teardown per task (`--isolate`, on by itself for parallel tasks) |
| **Fallback chain** | Tries the next healthy lane when one fails — no manual intervention |
| **Agent/harness ranking** | Learns which CLI actually gets results per category, and falls back to the next-best harness on the same wallet and model before trying anything else (`fa profile`) |
| **Bucket circuit breaker** | Freezes a wallet after consecutive failures, skips all its models instantly |
| **`fa dispatch`** | The orchestrate-vs-direct decision as real code, not a rule a coordinator has to compute correctly by hand — prints its evaluation, dispatches when it decides to |
| **`fa rank`** | Read-only view of the ranked candidate chain for a category — see why a model/agent was picked, without spending a request |
| **Exclusion trace** | `--dry-run` and the empty-chain guard explain WHY a bucket/model/route didn't make the candidate chain (cooling down, excluded, unsuitable, capability mismatch) — not just that none did |
| **`fa quota`** | Opt-in live check against OpenRouter's own published ledger (usage/limit) — the one place this tool asks a provider directly instead of inferring quota from a failed attempt |
| **Provider ToS notes** | Hand-maintained ToS/evidence per provider (`data/provider-notes.json`, optional, same rules as the model seed); `fa show`/`fa lanes -v` flag a caution- or avoid-rated wallet |
| **Graph visualization** | Render the task graph as an ASCII diagram (`fa graph`, `fa plan --graph`) — verify the split before spending tokens |
| **`when` conditional edges** | A task can run only if a completed dependency's reported result matches — a real branch in the task graph, not just a wait |
| **Crash-safe resume** | Append-only journal; resume any run after interruption, without redispatching a task whose child from a killed process is still running |
| **Metered lanes** | Auto-includes copilot/cursor/agy when detected with credits, tried last |
| **Validation gate** | Optional post-build syntax check with auto-fix loop (`--validate`) |
| **Project check & push mode** | The project's own check (`verify:`) on every run's branch before it lands, a failure sent to a worker; `mode: push` takes the work to a branch, a pull request and CI, and CI's failures back to a worker |
| **Handoffs** | Structured decisions + rejected + open block passed to dependents; no extra model call. A dependency that leaves no handoff gets a soft caution injected into its dependent's prompt instead of a silent gap |
| **`read` lists** | A task names the files its worker opens first, from its own copy of the project, instead of having them pasted in; a path that will not be there refuses the plan before any agent starts |
| **Decision log** | `.orch/decisions.md`, written by the coordinator, goes whole into every worker's prompt: what holds for every task is said once |
| **Questions** | A worker that would have to guess asks instead (`---QUESTION---`); the task waits, the lane is not blamed, the rest runs on; `fa answer` answers, `--all` into the decision log |
| **`fa review`** | What a run did, per task: how it ended and by which model, its check, its commit and files, what was dropped or put back, and whether the run landed |
| **Findings** | Records what the tool noticed it handled badly; pasteable into issues, or filed directly with `fa findings --issue --post` (asks once before filing anything) |

## Capabilities

Each agent declares what it can do. The scheduler matches task requirements to agent capabilities:

| Agent | Capabilities |
|-------|-------------|
| **opencode** | `code,reasoning,shell,git,file` |
| **kilo** | `code,reasoning,shell,git,file` |
| **hermes** | `web,browser,code,research,reasoning,shell,git,file` |
| **copilot** | `code,reasoning,shell,git,file` |
| **cursor** | `web,code,reasoning,shell,git,file` |
| **agy** | `web,code,research,reasoning,file` |
| **pi** | `code,reasoning,file` |

### Category → Required Capabilities

| Category | Required | Eligible agents |
|----------|----------|-----------------|
| **coding** | `code` | all |
| **research** | `web` OR `research` | hermes, cursor, agy |
| **reasoning** | `reasoning` | all |
| **fast** | `code` | all |
| **general** | `code` | all |

## Bootstrap (once per machine)

`setup.sh` already runs this for you on a machine with no registry (see
[Setup](#setup-one-time)) — this section is what that step actually does,
for running it by hand later (a new credential, a second machine) or after
`setup.sh --no-bootstrap`:

```sh
fa bootstrap    # discover credentials, probe wallets, install skills
fa doctor       # verify the machine
fa lanes -v     # what you ended up with
```

`bootstrap` reads whatever credentials your agents already hold — it never asks for keys and never stores one. The registry is **machine-wide** at `~/.local/state/free-agents`. One bootstrap serves every project on the box.

`bootstrap` installs a **daily refresh** crontab, so a fresh clone needs no manual step. `fa schedule` / `fa unschedule` manage it.

- **It remembers your `PATH`.** Cron runs jobs with a bare system `PATH` that finds none of the agent CLIs, so `fa schedule` saves the `PATH` of the shell it runs in, and the scheduled run (`fa refresh --scheduled`) restores it. Installed an agent somewhere new? Run `fa schedule` again.
- **It reports on itself.** Each run is stamped in `~/.local/state/free-agents/refresh.log`, and `fa doctor` has a **daily refresh** section: whether the scheduled run can find every installed agent, how the last run ended, and whether the registry has gone stale anyway.
- **It runs at 03:00, if the machine is on.** Cron does not catch up a missed run. If yours is usually off or asleep then, pick an hour it is on: `FA_SCHEDULE_HH=13 FA_SCHEDULE_MIN=0 fa schedule` — later refreshes keep that time.

## Adding a new agent

1. Create `bin/lib/adapters/<agent>.sh` — implement `agent_identify`, `agent_models`, `agent_invoke`
2. Add to `FA_AGENTS` array in `bin/lib/adapters.sh`
3. Run `fa discover` to populate the registry

Each adapter identifies credentials, lists models (agent-prefixed TSV), and invokes the CLI with the right containment flags.

## Layout

```
.free-agents/
├── README.md
├── setup.sh                  make the parent directory a project
├── keys.env.example          template for optional non-interactive key setup
├── AGENTS.md                 the routing gate the coordinator follows
├── prompts/coordinator.md    paste this into any agent TUI
├── bin/
│   ├── fa                    single entry point
│   ├── buckets.sh            credential registry: lanes, discover, probe, show
│   ├── run.sh                dispatch engine: fallback, lease, breaker
│   ├── plan.sh               goal -> task graph
│   ├── orch.sh               task graph + journal-based resume
│   └── lib/                  common.sh, deps.sh, adapters.sh, classify.sh, keys.sh, install.sh, quota.sh,
│                             schedule.sh, jobs.sh, findings.sh, graph.sh, analyze.sh, herdr.sh
│       └── adapters/         one file per harness (opencode, kilo, hermes, copilot, cursor, agy, pi)
├── data/model-seed.json      OPTIONAL cold-start opinion - hand-edit or generate from
│                             a leaderboard; delete it and nothing breaks (see its own
│                             "_README" key for the format)
├── data/provider-notes.json  OPTIONAL ToS/evidence note per provider - same rules as
│                             model-seed.json above
├── skills/                   skill cards, linked by `fa bootstrap`
├── state/                    the credential registry (gitignored, regenerated)
├── docs/                     SETUP.md, design history in dev/
└── test/                     stub agent CLIs + harness, for offline testing
```

## State

```
~/.local/state/free-agents/buckets.json   wallets + health   GLOBAL (learned)
<project>/.orch/tasks.json                task graph        PER PROJECT (committed)
<project>/.orch/config.yaml               project mode      PER PROJECT (committed)
<project>/.orch/decisions.md              decision log      PER PROJECT (committed)
<project>/.orch/journal.ndjson            append-only log   PER PROJECT
<project>/.orch/results/                  agent transcripts PER PROJECT
<project>/.orch/handoffs/                 task handoffs     PER PROJECT
<project>/.orch/worktrees/                worktrees         PER PROJECT (temp: the run's run/, pool slots, fa run's solo-N)
<project>/.orch/history/                  earlier plans' journals PER PROJECT (gitignored)
<project>/.orch/jobs/                     background jobs   PER PROJECT (gitignored)
<project>/.orch/learnings.md              patterns from runs PER PROJECT (fa analyze --learnings)
```

A new plan starts a new journal: `fa orch run` (or `fa dispatch`) on a plan other than the one the journal belongs to moves it to `.orch/history/`, so a new plan's task never reads as done because an older plan had a task with the same id. `fa resume`, and running the same plan again, keep it — done tasks stay done.

## Reproducibility

**Reproducible:** the tool, the install, the routing rules, the error taxonomy, and the *shape* of a run.

**Not reproducible, by nature:**
- **Model output.** Free models are nondeterministic; the same plan yields different code each run. Tasks declare `files` and the runner verifies them.
- **Which model serves a task.** Depends on live wallet health. The journal records what actually happened.
- **The free-model roster.** Providers add and remove free models constantly. Re-run `fa discover && fa probe` to self-heal.

A **project** is reproducible: commit `.orch/tasks.json`, and anyone with their own lanes can run `fa orch run .orch/tasks.json`.

## Tests

```sh
bash test/run_all.sh               # every suite, offline: stub agent CLIs, fixture registry
bash test/e2e/real_clis.sh         # the real opencode, kilo and pi, against a scripted model on loopback
bin/lib/classify.sh --self-test    # error taxonomy, 61 cases, offline, ~1s
bin/fa doctor                      # deps, harness CLIs+versions, presence, self-test, lanes
bin/fa lanes                       # smoke check: >0 means credentials work
DRY_RUN_LIMIT=0 bin/run.sh --dry-run   # the full candidate chain, spends nothing
```

CI runs the same suite on every push to master and every pull request, on Ubuntu 24.04 and 26.04 (`.github/workflows/tests.yml`). When `bin/` changes it also runs the real CLIs, each at the version its adapter was verified with (`.github/workflows/real-clis.yml`; `test/README.md` says what that suite checks).

## Docs

- **`docs/WALKTHROUGH.md`** — a week with fa as a story: one small project from `mkdir` to production, from the director's chair (start here)
- **`docs/SETUP.md`** — install, where each agent hides its credentials, full file layout
- **`docs/dev/PARADIGMS.md`** — multi-agent workflow paradigms: Graph/Loop/Harness framework, fa's coverage, gaps, and prioritized roadmap
- **`docs/dev/ALIGNMENT.md`** — the design and every finding
- **`docs/dev/SESSION.md`** — current state, invariants, bugs

## Pitfalls

- **Commit what a worker must see.** A run works in a copy made from your last commit, so a file that is only in your working directory - new, or changed and not committed - does not exist for its workers. A `read` path that is not committed refuses the plan; anything else is simply missing.
- **Stay on the branch a run started from.** It lands there when it ends; if you switched branch, or have an uncommitted change in a file the run changed, it does not land: the work waits on its branch, and `fa status` says why and gives the `git merge`.
- **Declare every file a task writes.** Under the read-only list, a new file a worker creates in a protected path (a test it wasn't told to write) is removed, and in a worktree any change outside the declared files is dropped at merge - reported in `fa status` and kept as a patch, but not applied. A project created before read-only files existed has no `readonly:` line in `.orch/config.yaml`: add one (see a new project's config for the default).
- These CLIs **exit 0 on hard failures** (hermes returns 0 on HTTP 404 and on a billing refusal). Classify on output, never on exit code.
- **Containment differs per agent**: `opencode --dir`, `kilo --dir`, and hermes via `HOME`.
- A route is `(agent, model, **provider**)`. `hermes -m X` resolves against its *active* provider only.
- A model can still write to an absolute path regardless of any flag. **Verify the files.**
- **The `free` field in adapter output must be literal `true` or `false`** — the parser in `buckets.sh` checks `(.[4]==\"true\")`, not a freeform label like `"free"`.
- **Keep TSV format strict**: 7 tab-separated fields for models (`agent provider model_arg upstream free context max_output`), 6 for identities (`agent provider wallet ident source extra`). Any literal newline in the `extra` field breaks the registry builder.
- **A `when.dep` must also be listed in that task's own `deps`.** `when` only decides whether to run once its dependency has already finished; without the matching `deps` entry the task could become eligible before that dependency ever runs. `fa plan`/`check_graph_integrity` reject a plan that gets this wrong, but a hand-edited `tasks.json` will not be caught until dispatch.
- **`fa dispatch`/`fa go` with no goal reads the `tasks.json` already on disk** — it never re-plans if one exists. Pass a goal explicitly (`fa dispatch "goal"`) when you want a fresh plan instead of evaluating what is already there.
