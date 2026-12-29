# SESSION STATE — read this first on resume

**Last updated:** 2026-12-25

---

## Where we are

**Complete, working, and proven on a real project.** Published (public) at
`github.com/rcsoftinc/free-agents-free-models`. Full suite green:
**1620 assertions, 54 suites, offline** - and CI runs it on every push to master and
every pull request (GitHub Actions, Ubuntu 24.04 + 26.04).

**It has built real software unattended.** All independently verified against what
the code does rather than what the agents reported:

| Project | Shape | Tasks | Peak lanes | Time | Result |
|---|---|---|---|---|---|
| [mdsite](https://github.com/noonelifecoach/mdsite) | chain | 6 | 3 | 7m38s | 419 lines, 29 tests |
| [fmtkit](https://github.com/noonelifecoach/fmtkit) | wide | 8 | **5** | 5m09s | 503 lines, 8 modules |
| [coldrun](https://github.com/noonelifecoach/coldrun) | starved | 5 | **1** | — | 5 modules, 9 requeues, 0 failures |



## Documentation map

| Where | What |
|---|---|
| **[Route map](https://claude.ai/code/artifact/68bc7de1-6a06-4242-86f0-957904c09e1f)** | Visual: every route the tool can take — discovery, the gate, the dispatch loop, the taxonomy, and what is deliberately absent |
| **[One run, end to end](https://claude.ai/code/artifact/727f0341-8a96-4e91-99fd-47ec5cdb7076)** | Visual: a real recorded build, with the wide and starved runs compared |
| `docs/dev/ALIGNMENT.md` | The design and every finding — **the source of truth** |
| `docs/SETUP.md` | Where each agent keeps its credentials (the non-reproducible part) |
| `docs/WALKTHROUGH.md` | A week with fa, as a story: what the user types, decides and checks |
| `docs/dev/PARADIGMS.md` | Graph, Loop and Harness: what fa covers, and why workers do not talk to each other |
| `README.md` | User-facing: install, use, invariants |

## The core idea

**A bucket is one wallet: `(provider, credential)`. It is the unit of rate
limiting, so it is the unit of scheduling — never the agent.** Two agents sharing
one API key are ONE lane. Bucket ids derive from the credential, so a shared key
collapses automatically.

**Give each agent a DIFFERENT free key** — that is what multiplies lanes.

## How it is used

```sh
cd myproject
gh repo clone rcsoftinc/free-agents-free-models .free-agents
.free-agents/setup.sh
opencode                                    # or kilo / hermes / cursor-agent / copilot
> paste .free-agents/prompts/coordinator.md # one prompt; it routes on intent
```

`setup.sh` bootstraps by itself when the machine has no registry — it announces
the ~2 min network step first, and `--no-bootstrap` skips it. On a machine that
has already run it, setup just reports the registry's state and there is nothing
to do. The tool lives in `.free-agents/`, this project's run journal in `.orch/`,
and the registry + leases are **machine-wide** at
`~/.local/state/free-agents` (override with `FREE_AGENTS_STATE`).

**Refreshing is event-driven AND self-maintained.** `setup.sh` and `fa doctor`
both report `current` / `STALE` / `aged:<days>` / `MISSING`, and `fa refresh`
(alias for `bootstrap`) is the fix. `bootstrap` also installs a **daily cron**
(`fa schedule` / `fa unschedule`, idempotent, `FA_NO_SCHEDULE=1` opts out) so a
fresh clone + `setup.sh` needs no manual refresh step and a spent copilot budget
drops off on its own. The cron line carries the `PATH` it was scheduled from -
cron's own finds no agent CLI, which kept it from ever working until 2026-10-03
(see that entry below) - and `fa doctor`'s **daily refresh** section says
whether it can actually work. Staleness is measured by **credential fingerprint**,
because that is what actually invalidates a registry:

| Cause | Detected |
|---|---|
| credential added or swapped | exactly — live fingerprints vs `identified` |
| agent installed | exactly — installed but absent from `examined_agents` |
| provider changed its free-model list | only a soft age note (default 14 days) |
| health, cooldowns, rankings | never stale; self-correcting at runtime |

`mtime` was the obvious implementation and is wrong: the nous OAuth token rotates
hourly and kilo rewrites its db every run, so both configs read as "changed"
constantly. Fingerprints do not move — the nous one is the token's `sub` claim.

## What the real run showed

- **Handoffs work, provably.** `template.py` implemented dotted paths
  (`{{ user.name }}`) that the spec never asked for, reported it in its handoff,
  and `build.py` matched it with `key.split(".")`. Without the handoff that
  capability would have been silently lost — a worker receives a string, not a
  repository.
- **Zero incidents**, against four in the previous run. Two things changed:
  suitability filtering removed 10 drawable-but-useless models, and the specs were
  far more precise.
- **The ceiling is spec quality, not model capability.** The earlier run went 1/4,
  then 4/4 once specs named the exact failure modes; this went 6/6 first time.
  Do not read the 6/6 as free models becoming reliable.
- **The gate is about THROUGHPUT, not correctness.** coldrun orchestrated on one
  lane — which the gate forbids — and produced identical working output, merely
  serialized. Orchestrating below 2 lanes buys nothing; it does not break.
- **Parallelism was limited by the GRAPH, not the lanes.** Only two tasks had no
  dependencies, so `build` waited 294s on `parser` while three lanes sat idle. A
  wider graph would use the lanes better; a chain-shaped one cannot.

## Layout

```
bin/fa            entry point: bootstrap doctor lanes run plan dispatch/go rank profile quota orch status resume jobs findings
bin/buckets.sh    credential registry      lanes | discover | probe | show | profile | quota
bin/run.sh        dispatch engine          fallback chain, bucket lease, breaker, agent/harness ranking, exclusion trace
bin/plan.sh       goal -> task graph       planning itself has fallback, rejects malformed graphs locally
bin/orch.sh       per-project task graph   run | status | resume (journal replay), "when" conditional edges
bin/lib/          common.sh, deps.sh, adapters.sh, classify.sh, quota.sh, schedule.sh, jobs.sh, herdr.sh + adapters/ (one file per harness)
data/model-seed.json      OPTIONAL cold-start opinion per model/category - hand-edit or delete, nothing breaks
data/provider-notes.json  OPTIONAL ToS/evidence note per provider - same rules as model-seed.json
prompts/          coordinator.md - the single pasted prompt
skills/           skill cards, linked into the project by bootstrap
test/             47 suites, a stub for every agent (and herdr), fixture registry - fully offline
```

## Lanes on this machine

As of the 2026-10-04 refresh (the first scheduled one that ever worked):

| Lane | Agent | Usable free models |
|---|---|---:|
| `kilo:anon` | kilo | 23 |
| `antigravity:e08c2f2bdf11` | agy | 14 |
| `nous:9162a7f63a81` | hermes | 9 |
| `opencode:zen` | opencode | 9 - `[TOS:avoid]`, see `data/provider-notes.json` |
| `openrouter:016cd6da3edd` | pi | 90 listed, health `unknown` - the three it probed were `:batch` models, all `dead` (see the 2026-10-03 entry) |
| `copilot:*` / `cursor:*` | copilot / cursor | METERED - opt-in, tried last |

Metered wallets are auto-included once detected with a token and credits remain;
`FA_METERED=0/1` forces them off/on (`--no-metered` / `--allow-metered`). They
cannot bill you (`overage_permitted: false`) and renew monthly; `fa lanes -v`
shows credits left, and a spent allowance drops off the lane list on its own.

## Invariants that must not regress

- **One task per credential at a time.** Two agents on one key do not go faster.
- **Attribution.** Wallet faults (rate limit / billing / auth) cool the WALLET;
  a model hang demotes the MODEL only; `local_network` is recorded NOWHERE.
- **Cooldowns escalate.** A first failure is short (15m) — a single transient 401
  once benched a healthy 21-model wallet for 24h.
- **Verify, do not trust.** A task's declared `files` must exist afterwards AND,
  on an existing codebase, must have **changed** — a file left byte-identical is
  as unverified as one never written. An agent reporting success is not evidence.
- **Findings are the feedback path**, and cover nine kinds: `unclassified`,
  `all_lanes_failed`, `unverified_repeat`, `missing_handoff`, `deadlock`,
  `orphan_abandoned`, `malformed_result`, `note`. The first seven are the tool
  noticing something about itself; **`note` is the manual channel** for what no
  heuristic reaches (an ambiguous spec, a plan that split the work wrong) —
  without it that class of failure dies with the terminal session. Never
  auto-filed; the coordinator reports, the user decides. Everything is
  redacted on the way in, and repeats collapse by fingerprint.
- **Containment differs per agent**: `opencode --dir`, `kilo --dir`, hermes via
  `HOME` (it honours neither `cwd` nor `--in`). There is no uniform flag.
- **These CLIs exit 0 on hard failures.** Classify on output, never on rc.
- **Staleness is measured against what discovery EXAMINED, not what it produced.**
  The registry records `identified` (every credential inspected) and
  `examined_agents` (every agent inspected, unauthenticated ones included).
  Comparing against buckets instead would report a key that reached no free
  model, or an agent with no login, as "new" forever.
- **Age never fails `doctor`.** It is advisory. Only credential and agent changes
  are hard staleness.
- **`skills/` at the repo root is the ONLY copy.** opencode reads
  `.opencode/skills/` relative to the directory it is started in, so a duplicate
  inside the clone silently outranks the real one. The repo tracked exactly that
  — the Aug-27 pre-cleanup coordinator playbook, with the superseded orchestrate
  gate — for five days. `.opencode/` and `.npm/` are now gitignored and a test
  asserts neither is tracked.

## Bugs the test suite found (all fixed)

1. **Shared keys did not collapse** — the design's core promise. opencode names
   the provider `openrouter`, kilo reports host `openrouter.ai`, so identical
   fingerprints made two buckets from one wallet.
2. **A transient `auth_error` benched a healthy wallet for 24h.**
3. **`plan.sh` wrote an empty plan and called it success** (`jq -e` exits 0 on
   empty input).
4. **`fa doctor` aborted mid-check** — `grep` exiting 1 under `set -e` skipped the
   registry check, the one people rely on.
5. Deadlocked runs left **no journal entry**, and `status` called permanently
   blocked tasks "pending".
6. Stub `curl` ignored `-o`, making downloads look like network failures.
7. `lanes -v` disagreed with `lanes` (twice — display and count now share a
   predicate).
8. **12.3 MB of npm cache and a broken symlink were committed** — found while
   recapping what a fresh clone gives you, before cloning on the second server.
   `.npm/_cacache` was 96% of the tracked tree, and
   `.opencode/skills/opencode-free-agents` pointed at a directory deleted in the
   Aug-28 cleanup, landing broken in every clone. History rewritten
   (`filter-branch`, force-pushed): 217 files / 12.8 MB → 52 files / 458 KB,
   `.git` 9.8 MB → 588 KB. Three hygiene assertions now guard it.
9. **`CLAUDE.md` pointed at six files that do not exist** — the entry point an
   agent reads automatically on landing in the repo. Four docs moved to
   `docs/dev/` in the Aug-28 cleanup and the links never followed; two named a
   `workflow-kit/` directory that was never shipped. Rewritten as the contributor
   entry point (distinct from `prompts/coordinator.md`, which is for an agent
   *using* the tool), with a test asserting every path it names resolves.
10. **The freshness check cried wolf twice while being built** — first by comparing
   live fingerprints to bucket keys (a credential that reached no model has no
   bucket, so it looked new on every run), then by treating an installed-but-
   unauthenticated agent as never examined. Both fixed by recording what the
   discovery pass *looked at*, which is a different set from what it *produced*.

## What is deliberately NOT tested

- **Real model behaviour.** The offline suite runs against stubs, and
  `test/e2e/` runs the real CLIs against a scripted model; whether a free model
  can follow a spec is not assertable either way.
- **Live provider failures.** The taxonomy is tested against captured error
  strings. **Real error text from the user is the only source of truth for this
  layer** — two of four messages they pasted were misclassified.

## Recent additions

**Validation gate (Phase 1 + 2, 2026-09-10):** optional post-build syntax check
with auto-fix loop. `fa run --validate` runs `node --check`, `python3 -m py_compile`,
`shellcheck` on changed files; on failure the same agent gets the errors and retries
(default 3 rounds). Exhaustion fails the task. `fa orch run --validate` applies this
per task. Flag `--validate-all` reserved for tests + lint (future phases).
Journal records `validation_failed` events for `fa analyze`.

**Agent/harness ranking + graph conditionals (2026-09-21)** — see the session
section below for the full build and the bugs it surfaced.

## This session: the ranking axis + graph conditionals

The user's original idea from before this project started — rank and switch
between model/agent/harness combinations per task type, defaulting to the
next-best on failure — was only half-built: model ranking existed per
category, but the *agent/harness* axis did not, and cold-start behaviour
gated on overall history instead of per-category history. Both are now built:

- **Per-category cold-start seed opinion.** `data/model-seed.json` can carry
  an optional per-category `tiers` override (context size + name heuristics
  otherwise), consulted only until real per-category evidence exists — the
  moment it does, the seed opinion stops competing with it. Deliberately
  **not** live-fetched from a leaderboard (evaluated and rejected — see
  ALIGNMENT-style reasoning: a hand-edited/generated static file is
  reproducible and auditable, a live fetch is neither).
- **Agent/harness ranking.** The same model reachable through two CLIs on one
  wallet is now ranked between them too (Beta-smoothed per-category success
  rate), with automatic fallback to the next-best harness on the *same*
  wallet and model before ever trying a different model or wallet. Exposed
  read-only via `fa profile` (per-agent/harness rate) and `fa rank <category>`
  (the full candidate chain) — no request spent to see either.
- **`fa dispatch`** — the orchestrate-vs-direct gate, previously prose in
  `AGENTS.md` that a coordinator had to compute correctly by hand, is now
  real code: it plans (if given a goal) or reads the existing `tasks.json`,
  checks for a genuinely disjoint task pair and `fa lanes ≥ 2`, prints a
  `SPLIT EVALUATION`, and dispatches `fa orch run` itself when it decides to.
  `AGENTS.md`'s gate section now points at it instead of restating the rule.
- **`when` conditional graph edges.** A task can declare
  `{"when": {"dep", "path", "equals"}}` to run only if a finished dependency's
  captured `result:` line matches — the first real branch in the task graph,
  distinct from a plain `deps` entry (wait for it vs. run only if it says so).
  Built on the existing handoff transport: `result: <one-line JSON>` is an
  optional extra line in the same `---HANDOFF---` block, requested only when
  some other task's `when` actually reads it. A new terminal journal event,
  `skipped`, is distinct from `done`/`failed` — nothing attempted, nothing
  wrong — and `deps_met()` treats it as resolved so downstream tasks are never
  stuck behind a skip.
- **Soft-injected handoff caution.** A dependency that leaves no handoff no
  longer produces a silent gap — its dependent's prompt gets a fixed caution
  line telling it to verify that dependency's output directly.
- **`fa dispatch`/`fa go` no-goal mode.** Evaluating an existing `tasks.json`
  no longer requires re-planning from scratch.

**Real bugs the work surfaced, all fixed and covered by new tests** (not an
exhaustive list — see `git log` for the full sequence):
- The `--validate` gate and `run_task()`'s worktree merge-back each crashed on
  their own success path — both were `set -e` plus a plain assignment of a
  function whose last statement can legitimately return non-zero on success.
  The merge-back bug additionally **silently reverted earlier tasks' work**
  on every successful worktree merge — the most serious bug found this
  session, caught only by an end-to-end test asserting file content survived
  a second task's merge, not by reading the code.
- `discover()` silently wiped all learned per-model and per-agent ranking
  evidence on every refresh — the exact data the whole ranking system exists
  to protect — fixed by forward-carrying `.stats`/`.cat_stats`/
  `.cooldown_until` and the new root-level `.agent_stats` across a refresh.
- `fa lanes` always counted a cooling-down bucket as live (jq compared a
  number to a string and the comparison silently never matched).
- Resume could dispatch a duplicate `run_task()` for an orphaned task whose
  previous process had died mid-run but left no terminal journal event —
  fixed with a new `orphan_abandoned` finding and liveness check via
  `$BASHPID` (not `$$`, which stays the parent shell's PID inside a
  backgrounded subshell).
- The auto-isolate heuristic guessed at file overlap instead of checking it;
  replaced with a real pairwise `comm -12` check.
- Three `classify.sh` regex patterns were over-broad enough to misclassify
  real provider text, and the cooldown escalation loop was capped at a fixed
  3 iterations instead of continuing to the real cap.

`until` (loop-until-converged, the third axis of the Graph/Loop/Harness
framework in `docs/dev/PARADIGMS.md`, alongside the now-built Graph
conditionals and the Harness ranking above) was discussed and **deliberately
deferred, not started** — it would be a genuine new primitive (not covered by
the existing per-task fallback chain, which retries a single task, not a
subgraph), but its value was judged narrow without a concrete real-project
need driving it. That discussion was not persisted to a file or commit; if
resuming this thread, re-evaluate fresh rather than hunting for it.

## Next, if resuming

The ranking system (the user's original idea) and the Graph/Harness halves of
the paradigm framework are now built and tested. Options, roughly in order of
value:

0. **A real provider failure mid-build — still unobserved.** Three projects,
   19 tasks, and not one genuine mid-flight failure. coldrun was built to force
   one by starving the scheduler to a single lane; it completed 5/5 anyway. The
   breaker, cooldown escalation and cross-wallet rerouting remain verified only by
   the test suite. **Do not force this by hammering providers** — it will close by
   itself during a genuinely large build.
1. **`until` (loop-until-converged)** — the deferred Loop axis. Evaluated and
   set aside this session; worth re-evaluating if a real project surfaces a
   concrete convergence-style need (e.g. "retry until tests pass" across a
   whole subgraph, not just one task's fallback chain).
2. **BATCH mode for trivial tasks.** `fa dispatch` already surfaces when every
   task in a batch is `"complexity": "trivial"` but does not yet group them
   onto one lane — noted as roadmap, not built, in the README's Workers
   section. Named from outside too: the checklist in
   `references/harness-loop-graph-2026-11-11.md` puts a fast path for small
   tasks first among its cost levers.
3. ~~Project modes (strict/push/local) do not yet change dispatch behavior.~~
   - closed: push mode (2026-10-06) takes a run to a branch, a pull request
   and CI; strict and local build on the run's own branch and land
   (2026-12-24).
4. **Token accounting** was assessed and deliberately not built: worth it only
   for the two lanes that publish a budget (`nous` tph, `copilot` credits).
   A general ledger for the five lanes with no budget changes no decision.
5. Smaller should-do items raised but not built this session: ~~a known-bad
   demotion band (distinct from cold-start)~~ (settled by item 13 on
   2026-11-11: cold start is less than one attempt of evidence as it stands
   today, fading included; anything above that is known, good or bad), and
   deciding whether to trust cached wallet health vs. re-probing before a
   large dispatch.
6. **Catch up missed scheduled refreshes.** Cron skips a 03:00 run while the
   machine is off or asleep and never makes it up - 2 runs in 13 days on the
   dev machine. `fa doctor` now says so and how to move the hour. The real fix
   is an hourly cron that refreshes only once the registry is ~20h old, but
   that moves refreshes into working hours, while builds run. ~~`discover`
   and `record_probe` write the registry WITHOUT `REGISTRY_LOCK`~~ - closed
   2026-11-11 (entry below): every registry write now takes the lock, so an
   hourly cron would no longer need to skip a run while a lease is held. The
   same checklist calls a schedule that fails without a sound its failure 14,
   and wants an alert on every failed run.
7. **Use director mode on a real project** (2026-10-04 entries below - all
   five steps are built). What the suite cannot tell: whether a coordinator
   on a free model judges "slower than a reply" sensibly, writes specs good
   enough for a cold worker, keeps its hands off a running job's files,
   answers a worker's question itself when the answer is already decided and
   brings the rest to the user, and actually runs `fa jobs --news` every turn. Record what it gets wrong with
   `fa findings --note` - that is the evidence the next change needs.
8. ~~Protected files, and a report of undeclared changes~~ - built
   2026-10-04 (entry below).
9. ~~Run push mode against a real GitHub repository~~ - done 2026-10-06
   (entry below): it worked end to end, and found one flaw, fixed. Still
   unseen: a repository whose rules refuse every merge method, required
   reviews, a fork's upstream as the base.
10. ~~Dependencies in fresh worktrees.~~ - built 2026-11-11 (entry below):
   `setup:` in `.orch/config.yaml`, run once per new worktree (a pool slot
   when it is created, push mode's run worktree) and again when the line
   changes; what it installs stays between tasks. Symlinking the project's
   own install was not done: one install shared by parallel tasks is the
   drift the checklist's failure 05 warns about.

Added 2026-11-11, from checking the tool against an outside checklist
(`references/harness-loop-graph-2026-11-11.md`; each item was verified in the
code first):

11. ~~A retried task learns nothing from the attempt before it.~~ - built
   2026-11-11 (entry below): `retry_context()` in orch.sh.
12. ~~Lane-minutes per verified task.~~ - built 2026-11-11 (entry below):
   `fa profile` shows min/ok per harness and per model. Whether it joins the
   ranking score is still a separate decision, not taken.
13. ~~The registry never forgets.~~ - built 2026-11-11 (entry below): counts
   fade with a half-life (`FA_HALF_LIFE_DAYS`, 30), read and written, so a
   demotion heals to a cold start. The exploratory attempt was not built: a
   model that has faded to cold is reconsidered the way a new one is, which
   is the same path a new model gets; a deliberate attempt would spend a lane
   on purpose and can be added if healing proves too slow in practice.
14. **A harness eval the tool ships with.** The suite is offline by design and
   real agent behaviour is listed as untested on purpose. The three proof
   builds (mdsite, fmtkit, coldrun) are an eval set in embryo: made rerunnable
   as an opt-in, lane-spending command that reports pass rate and
   lane-minutes over three runs each, they would give a prompt, adapter or
   ranking change a number instead of an opinion. Run it before a change to
   any of those lands; the offline suite stays as it is.

15. **A paid model met with a free key is retried every cooldown.** The
   findings showed kilo's gateway models (`kilo-auto/*`, `openrouter/auto*`,
   `pareto-code`) answering "Add credits to continue, or switch to a free
   model" and "You need to sign in to use this model" while the registry had
   them as free. Since 2026-11-11 the taxonomy names these (model-scope,
   `dead`), so they park for the dead cooldown and fade back like any
   demotion - one wasted attempt per cycle. The durable fix is a `not_free`
   outcome that marks the model `free: false` for that credential, a
   `discover` that keeps the mark, and a look at why the kilo adapter lists
   them as free at all.

**Do not** add: token budgets on unmetered lanes, live leaderboard fetching (see
ALIGNMENT for why gateway metadata beats it), a summariser-based handoff, an LLM
evaluator per task (a lane spent on an opinion the verify command does not give;
the coordinator reviews), or a stall detector on fix rounds (three check rounds
leave at most one to save) — each was evaluated and rejected with reasons
recorded (the last two in `references/harness-loop-graph-2026-11-11.md`).

## This session: the adapter list

The harness roster was copied in six places ("opencode kilo hermes copilot cursor"
was open-coded in buckets.sh, common.sh, run.sh and fa), so copilot and cursor were
never version-checked and a machine with claude/aider/goose installed was reported
healthy while those harnesses could never run.

Fixed by making `bin/lib/adapters.sh` the single source: one list, one loader that
sources one file per harness in `bin/lib/adapters/`, one dispatcher
(`adapter_invoke`) shared by run and probe. The presence broom in `fa doctor` now
surfaces installed-but-unadapted harnesses. Two more gaps closed in passing:

- `setup.sh` swallowed a missing `jq` and declared "Ready." with a silent
  half-install; it now fails loudly (`exit 3`) with the apt line. `missing_deps()`
  in `bin/lib/deps.sh` is consulted by setup, `fa bootstrap` and `fa doctor`.
- `kilo-add-openrouter.sh` was removed — it was a setup helper, not part of the tool flow.

`fa doctor` checks all five harnesses against their pins (opencode 1.17.20,
kilo 7.5.5, hermes 0.20.5, copilot 1.0.83, cursor 2026.09.02); metered lanes are
marked. New `test/test_adapters.sh` pins the single-source invariant and the
broom; full suite is 16 suites / 269 assertions, offline.

## This session: fresh-machine credential setup (`keys.env` + guided logins)

Prompted by a user question about simplifying setup on a brand-new Ubuntu/
Debian box with nothing but git installed: the seven agents split cleanly
into two tiers, and only one of them was actually automatable.

- **Tier A — opencode, kilo, pi.** Each needs nothing but a raw API key
  dropped into its own JSON/JSONC config file. New `bin/lib/keys.sh` reads
  an optional, gitignored `keys.env` (template: `keys.env.example`, tracked)
  and calls a new `<agent>_provision_key` function per adapter, which writes
  the key via a new shared `json_merge_file()` helper in `common.sh` —
  atomic read-modify-write, refuses (never corrupts) a target that isn't
  plain JSON, chmod 600 after writing. `setup.sh` runs this automatically;
  absent `keys.env` it's a silent no-op.
- **Tier B — copilot, cursor, agy, hermes.** Real OAuth/account login, which
  nothing here will ever auto-consent to on the user's behalf. New
  `adapter_logged_in()` in `adapters.sh` reuses each agent's own
  `_identify()` (no second detection path) to answer "is this one already
  logged in", and `guided_logins()` in `keys.sh` offers each still-missing
  agent's login step interactively, then — the part that used to be
  silent — prints a final summary of every account still not logged in,
  with the exact command for each.

**Real bug caught by the test suite before it shipped (fresh-machine setup)**: `kilo_provision_key`
was first written with signature `(key, baseURL)`, but the generic
dispatcher in `keys.sh` calls every `*_provision_key` function uniformly as
`(provider, key)` — silently swapping the two, so the real key landed in
`baseURL` and the literal string `"openrouter"` landed in `apiKey`. Would
have produced a completely dead, unrecoverable "provisioned" credential that
looked fine at a glance. Caught only by writing the file and reading the
actual JSON back with `jq`, not by re-reading the code — the same lesson as
the worktree merge-back bug earlier this session. `test/test_provision.sh`
pins this shape directly (test 3) so it can't regress silently again.

**Honesty, not a guess presented as fact**: `gh auth login` (copilot) and
`hermes login` (hermes) are verified commands, already documented in
`docs/SETUP.md` before this session. `cursor-agent login` and `agy login`
are educated guesses at each CLI's own subcommand name, never confirmed
against a real machine — their hint text says so explicitly, and falls back
to "run the agent once and follow its own prompt" if wrong. Worth
confirming on a real machine and tightening if resuming this thread.

Full suite: 24 suites / 426 assertions, offline.

## This session: ToS/evidence notes, live quota check, exclusion trace (2026-09-27)

Prompted by studying a third-party project (OmniRoute, an unrelated LLM-API
gateway) for ideas worth borrowing. Three landed, each scoped down from the
original idea to what this tool's actual architecture supports:

- **`data/provider-notes.json`** - hand-maintained ToS/evidence notes per
  provider, same spirit as `data/model-seed.json` (optional, never fetched
  at runtime, deleting it breaks nothing). Matched case-insensitively against
  a bucket's `provider`/`local_providers` at discover time; attaches
  `tos`/`tos_evidence`/`tos_note` to the bucket. `fa show` prints a
  `** TOS CAUTION/AVOID: ... **` line and `fa lanes -v` a terse `[TOS:...]`
  tag - only for `caution`/`avoid`, never for `ok`/`unknown`, so the line
  stays meaningful instead of becoming wallpaper. Seeded from a third party's
  independent ToS catalog, cited as such, never asserted as this project's own
  legal read - including a caution on fa's own `opencode`/`agy` lanes,
  which the source catalog rates the same way it rates a third-party proxy
  reaching through those CLIs' own free gateways.
- **`fa quota` / `bin/buckets.sh quota`** (`bin/lib/quota.sh`) - the one place
  this tool ever asks a provider directly, ahead of time, how much of its own
  published budget is left, instead of inferring it from a failed attempt
  after the fact. One provider only: OpenRouter's real `GET /api/v1/auth/key`
  endpoint. Opt-in and separate from every hot path - `run.sh`'s `candidates()`
  and `cmd_lanes` stay offline-only, exactly as before; only `fa show` displays
  the last recorded check. Deliberately honest in its own label: OpenRouter's
  `usage`/`limit` are its DOLLAR-CREDIT ledger, not a free-tier token count,
  and the tool says so rather than implying more than the data supports. A
  second provider with an equally real endpoint is what would turn this into a
  per-adapter contract function; one case today is a flat, explicit function,
  same reasoning `keys.sh` gives for `FA_TIERA_KEYS` staying three hardcoded
  lines instead of a generic mechanism.
- **`explain_exclusions()` in `run.sh`** - when a bucket/model/route does not
  make the candidate chain, `--dry-run` now prints an `excluded:` section and
  the empty-chain guard prints `why:`, both grouped and counted by reason
  (`bucket cooling down`, `excluded via -x`, `model unsuitable: <reason>`,
  `<agent> lacks capability for <category>`, etc.). Every field it reads
  already existed (`unsuitable_reason`, `health.state`, `cooldown_until`) -
  this adds visibility, not a new signal, and never fires on an ordinary
  successful run.

**Real bug caught while building this, not by inspection**: the first version
of `explain_exclusions()`'s jq double-nested the per-model branch inside an
extra `[...]`, so the bucket-level branch produced flat objects while the
model-level branch produced an array of arrays. `group_by(.reason)` failed
with `Cannot index array with string "reason"` - but only on the `--dry-run`
call site, because that call site's `2>/dev/null` (correctly protecting
ordinary runs from a jq regression) also hid the error from the very testing
that was trying to find it. Diagnosed by temporarily removing the suppression
in a live repro rather than reading the jq harder - the same lesson this
project has hit before (the kilo `_provision_key` argument-order bug, the
worktree merge-back bug): read the actual output back, don't trust that the
code looks right.

Full suite: 27 suites / 456 assertions, offline.

## This session: `fa findings --issue --post` (2026-09-27, later same day)

Prompted by the user asking whether the tool had anything like a bug/issue
catcher that could feed back into maintaining it. It did, mostly: the
findings system already detected, redacted and deduplicated, and `--issue`
already formatted a ready-to-paste GitHub issue - it just stopped at the
clipboard. This closes that last step, without touching the "human decides"
invariant that already existed.

- `_finding_rows()` in `bin/lib/findings.sh` - the ONE place a grouped
  finding becomes a `{title, body}` pair, so the text a human reviews before
  saying yes can never drift from the text that actually gets filed.
  `findings_issue()` (the existing `--issue` display path) is now a thin
  formatter over it - refactor only, same output, all 22 pre-existing
  `test_findings.sh` assertions passed unchanged before a single new test
  was written.
- `findings_post()` - resolves this clone's own `origin` remote (never the
  project `fa` happens to be run from; `FINDINGS_REPO_SLUG` overrides it,
  which is also how a fork ends up filing against itself for free), lists
  every NEW finding's title, asks once (`read -rp`, so a non-interactive
  caller with closed stdin gets EOF -> declines by default, never files
  blind), then calls `gh issue create` per finding on an explicit yes.
- `_mark_filed()` - every entry sharing a fingerprint is marked once filed
  (same locked read-modify-write shape as the existing `findings_ack`), so a
  repeat occurrence of the same failure never opens a second issue. A `gh`
  failure is reported per-finding and does NOT mark it filed, so a retry
  picks it back up.
- `test/stubs/gh` (new) - offline stub, `GH_STUB_MODE=success|fail`, logs the
  title of every `issue create` call so a test can assert exactly what would
  have been filed without ever reaching the network.

Real fact surfaced while building this, not before: the repo is now
**public** (`gh repo view` confirms `PUBLIC`) - the "Published privately"
note earlier in this file is stale. Worth knowing since `--post` makes that
concretely actionable: anyone with a `gh` login can now open an issue
against it, from any machine running this tool, once they say yes.

Full suite: 28 suites / 479 assertions, offline.

## Fix: `hermes login` removed upstream (2026-09-27, same day)

Real-usage report from the user: cloning onto a second, unrelated project
(`Raimundo-Araujo-Avatar`) and running `setup.sh` there, `guided_logins()`'s
hermes case failed outright -

```
[fa] hermes: not logged in - hermes login   (starts Nous OAuth...)
  attempt that now? [y/N] y
The 'hermes login' command has been removed.
Use 'hermes auth' to manage credentials,
'hermes model' to select a provider, or 'hermes setup' for full setup.
[fa] hermes: still not logged in
```

Not a false alarm - `hermes login` really is gone upstream, sometime after
the pinned `FA_hermes_VERIFIED_VERSION="0.20.5"` (this machine's own hermes is
already on 0.21.3, so `fa doctor` had been showing `differs` on it for a
while without anyone chasing why). Confirmed the replacement directly against
a real v0.21.3 install rather than guessing: `hermes auth upgrade` ("Sign in
with a Nous account, keeping your connectors") is the exact same scope as the
old `login` - pure OAuth, no side effects. `hermes setup --portal` also signs
in, but additionally sets Nous as the default inference provider and picks a
model - out of scope for a login hint, so not used here.

Fixed in `hermes_login_hint()` (adapters/hermes.sh) and the actual attempted
command in `guided_logins()` (keys.sh); `docs/SETUP.md` and
`test_provision.sh`'s pinned hint text updated to match. Deliberately did
NOT bump `FA_hermes_VERIFIED_VERSION` - only the login subcommand was
verified, not the full `hermes_invoke()` call shape real dispatch depends on,
and CLAUDE.md's own caution applies here (a wrong shape reads as a dead
model). `fa doctor` should keep flagging hermes `differs` until someone
actually verifies invoke against 0.21.3, not just login.

This is exactly the class of thing `docs/dev/SESSION.md`'s own "what real
usage showed" sections exist to catch, and exactly what `fa findings --note`
+ `--issue --post` (built earlier today) is for on a report that isn't
already fixed by the time it's read - this one was fixed same-session, so
recorded here instead of filed as an issue against itself.

## Fix: `setup.sh`'s "Ready." banner silently missed agy and pi (2026-09-27, same day)

Same real-usage report, second bug in it: the user noticed `agy: already
logged in` printed one line above a final banner that only listed five of
the seven agents. `setup.sh:140` was a hand-typed string, never updated when
agy/pi were added to `FA_AGENTS` - the exact bug class `adapters.sh`'s own
header already warns about ("A new harness is exactly two things... a copy
of the agent list in any other file is a regression"), just in a spot
(plain print text) that earlier cleanup didn't reach because nothing
functional exercises it. Now built from `FA_AGENTS` at runtime. Checked
`docs/dev/ALIGNMENT.md`'s similar-looking `opencode | kilo | hermes` -
that one's an illustrative example inside a notation diagram, not a claim to
be exhaustive, left alone. New assertion in `test_bootstrap.sh` pins all
seven names in the real banner output.

## Fix: hermes's real nous credential lives in `.providers.nous`, not `.credential_pool.nous` (2026-09-27, same day)

Re-running `setup.sh` on the same second machine after the `hermes auth
upgrade` fix above surfaced a THIRD, more interesting bug from the same
report: hermes itself replied **"Already signed in"** to the auth-upgrade
attempt, yet fa immediately reported `hermes: still not logged in`
afterward - hermes and fa disagreeing about the exact same credential.

Diagnosed without needing the second machine at all: hermes is a git
install (`Install directory: /home/rcsoft/.hermes/hermes-agent`), so its own
source was readable directly. `hermes_cli/auth_nous.py`'s
`persist_nous_credentials()` docstring says it outright: *"Nous credentials
are read from `providers.nous` (401 recovery, pool seeding) AND
`credential_pool.nous` (runtime `pool.select()`); a pool-only write broke
expiry recovery."* The singleton (`.providers.nous`, a flat object) is
written first and is what hermes's own login check trusts;
`credential_pool.nous` (an array - what `hermes_endpoints()` in
`bin/lib/adapters/hermes.sh` exclusively read) is a secondary mirror that
hermes's own maintainers have already found ways to leave stale. Confirmed
the singleton's real shape directly against this machine's own
`~/.hermes/auth.json` (`.providers.nous` keys: `client_id`,
`inference_base_url`, `last_auth_error`, `portal_base_url`, `scope`, `tls`,
`token_type` - `access_token`/`refresh_token` present only when actually
logged in) - this machine's own nous is CURRENTLY logged out too
(`credential_pool.nous` is `array(len=0)`, confirmed via `hermes auth status
nous`), which is a separate, likely-harmless staleness note in itself: this
machine's registry still shows a healthy `nous:9162a7f63a81` lane from a
past `fa discover`, and `registry_status()`'s freshness check only detects
a credential being ADDED, never one disappearing - deliberately not chased
further this session, since health/cooldowns are documented as
self-correcting at runtime (a real dispatch attempt would hit an auth error
and cool the bucket down the normal way) and nobody asked for this axis to
be hardened.

`hermes_endpoints()` now reads `.providers.nous` too, preferring it over
`credential_pool.nous` whenever it holds a real `access_token` - exactly
matching which one hermes's own login check trusts - and falls back to the
pool entry otherwise, so a pre-singleton hermes install (or any other
provider, e.g. kilocode gateway keys) is completely unaffected. New
`test/test_hermes_nous.sh` (13 assertions, fully offline, unsigned fake
JWTs) pins: singleton-only, both-empty, both-populated-singleton-wins,
pool-only-still-works, end-to-end `hermes_identify()`, and other-providers-
unaffected.

Three real bugs found from one user trying the tool on a second project, in
one afternoon - the found-by-actually-using-it kind of feedback this whole
findings system exists for, arriving faster than any of it could have been
guessed at a desk.

Full suite: 29 suites / 493 assertions, offline.

## Not a bug: hermes's own "Already signed in" can lie (2026-09-27, same day)

The same second machine hit the exact same symptom again *after* the
`.providers.nous` fix above, which briefly looked like the fix hadn't
landed. It had (confirmed: `git log -1` showed `c6ed2bf`). The real
diagnosis, this time entirely from hermes's own source, without needing
anything from the second machine beyond two safe, secret-free commands:
`hermes auth status nous` (hermes's own authoritative check) agreed with fa
exactly - both said logged out, no token anywhere, on both machines. The
`Already signed in.` from `hermes auth upgrade` was hermes's OWN
inconsistency: `anon_sign_in.py`'s precondition check
(`state and not is_guest_state(state)`) calls something "already signed in"
based only on whether `.providers.nous.auth_method` is missing the
anonymous-tier marker - it never checks whether a token actually exists.
Both machines have a leftover `.providers.nous` "shell" (host/scope/client_id
config with no token, presumably from an interrupted `hermes setup`) that
happens to trip exactly this gap.

**No fa code changed** - its detection was already correct, and loosening it
to agree with the misleading message would mean trusting a credential that
provably doesn't work. Documented as a known hermes quirk in `docs/SETUP.md`.

Better remedy surfaced right after, straight from hermes itself: starting
plain `hermes` in this state prints its own diagnosis - "No access token
found for Nous Portal login. Run `hermes model` to re-authenticate." -
`hermes model --help` confirms it carries its own Nous OAuth login flags, so
it logs in inline while picking a model/provider, bypassing the buggy
precondition the same way `auth add nous --type oauth` does. Led with this
in SETUP.md (hermes's own first-party suggestion, printed at the point of
failure) and kept `auth add` as the fallback.

**Confirmed working end to end**: the same second machine ran `hermes
model`, completed the browser OAuth, and its very next `setup.sh` reported
`hermes: already logged in` - closing the loop on a real account. Four
messages, one real machine, one afternoon: a removed CLI subcommand, a
hand-typed roster that drifted, a credential fa was reading from the wrong
field, and a hermes-side false positive correctly told apart from an fa bug
- each one found from evidence (real output, real installed source, a real
second machine), not guessed, and the last one ends with independent
confirmation that the fix actually works.

## Fix: the banner's fix for the LAST bug introduced a fifth (2026-09-27, same day)

Same real-usage thread, one more: running `cursor` (the banner's own literal
suggestion, from the agy/pi fix earlier today) on the second machine failed
outright - `Error: No Cursor IDE installation found. Use 'cursor agent' or
'agent' to run the agent.` The adapter name "cursor" (fa's own internal key,
`FA_AGENTS`) and the actual command a human types are the same string for
six of the seven agents, but NOT for cursor: `FA_cursor_VERSION_BIN` has
always been `cursor-agent`, with bare `cursor` listed in
`FA_cursor_BINARY="cursor-agent,cursor"` only as an alternate presence-
detection signal - `cursor_identify`/`cursor_invoke` have only ever shelled
out to `cursor-agent`, never bare `cursor`. This exact wrong suggestion
existed in the OLD hand-typed banner string too (it also said plain
`cursor`) - today's fix just made all seven agents visible, which is what
finally got a real human to try the wrong one.

`setup.sh`'s banner now joins `adapter_field "$agent" VERSION_BIN` per
agent instead of the bare `FA_AGENTS` name - identical output for six
agents, `cursor-agent` instead of `cursor` for the seventh. Same fix applied
to the one other place a literal invocation was suggested (this file's own
quick-start snippet, three sections up). `test_bootstrap.sh` now pins
`cursor-agent` in the banner and asserts the bare, non-working `cursor`
never appears there again.

## Feature: `setup.sh` refreshes right away when a login just succeeded (2026-09-27, same day)

Prompted by discussing the hermes/nous saga above: since the registry
correctly did NOT flag itself stale when a broken-then-fixed credential kept
the same fingerprint, the user asked whether `setup.sh` could refresh
proactively, and what the real drawbacks would be beyond wait time. Landed
on a deliberately narrow answer rather than "always refresh": the real cost
of an unconditional refresh is quota, not time (`fa refresh` PROBES every
bucket with a real API call, and state is machine-wide, so N project
folders would mean N redundant probe rounds against the same credentials
for no benefit) - and the tool already self-heals within 24h for free via
the existing daily cron. The one genuine gap was "I just watched a login
succeed, right now, in this exact run" - a signal only `setup.sh` itself
has, that the cron and a later manual `fa refresh` both miss until the next
tick.

- `guided_logins()` (`bin/lib/keys.sh`) now sets a GLOBAL `NEWLY_LOGGED_IN`
  array (reset every call) naming exactly which agent(s) went from
  not-logged-in to logged-in during THIS run.
- `setup.sh` reads it right after the `registry_status()` case block's
  status is computed (not after, so the case block's own report reflects
  the refresh) and calls `fa refresh` when it is non-empty - skipped when
  there is no registry yet (the `missing` branch already bootstraps
  unconditionally; refreshing twice would double-probe for nothing) or under
  `--no-bootstrap`.

**Real bug caught while testing this, not by inspection**: the obvious way
to simulate "hermes was logged out, then a login attempt succeeded" in an
offline test is a counter variable incremented inside a stubbed
`hermes_identify()`. It silently never worked - `adapter_logged_in()` calls
`*_identify()` through a pipe (`"$fn" | awk ...`), and bash forks a subshell
for each stage of a pipeline, so the increment happened in a subshell copy
and was lost the instant it exited; every call saw the same starting value.
Fixed by using a marker FILE instead of a shell variable - filesystem state
survives across subshells the same way the registry itself does. New tests
in `test_provision.sh` (#12: a login that succeeds populates
`NEWLY_LOGGED_IN`; #13: nothing to attempt leaves it empty).

Full suite: 29 suites / 497 assertions, offline.

## Policy: no external project names in runtime output (2026-09-27, same day)

`fa refresh`'s own printed output surfaced the earlier ToS-notes feature's
`note` text naming the outside project its ratings were seeded from
directly in `fa show`'s `** TOS AVOID/CAUTION: ... **` line. The user's
policy, stated plainly: adapt ideas from other projects freely, never large
chunks of code, no runtime credit is ever needed for that, and if
provenance is worth keeping at all it belongs in dev docs/comments -
never in what the tool actually says to whoever is running it.

Rewrote every `note` field in `data/provider-notes.json` to drop the name
while keeping the same facts and caution level ("external research flags
this as risky" instead of naming who). The specific provenance (which
project, what date, methodology) now lives in exactly one place structurally
guaranteed to never print: the file's own `_README` key, already filtered
out (`startswith("_")`) before anything loads into the registry. This
session's own build-history mention above (search "OmniRoute") is left
alone on purpose - this is a dev log, never something `fa` runs or prints.

## `agent-coordinator/SKILL.md` gets frontmatter (2026-09-28)

The user asked about surveying the wider "Claude Skills" ecosystem
(anthropics/skills, and vercel-labs/skills - which turned out to actually
BE the `npx skills` install CLI itself, not a skills collection; the real
content repo is vercel-labs/agent-skills). That CLI's own source
(`src/skills.ts:100`) confirmed a real, latent gap: `free-agents-free-
models/SKILL.md` has always had proper `name`/`description` frontmatter,
but `agent-coordinator/SKILL.md` never did - a plain markdown file with no
`---` block at all. The CLI gates on both fields and silently skips (with
a warning) any SKILL.md missing them, so installing fa's skills through it
would install one and silently drop the other.

Fixed with frontmatter that states plainly what this skill already says in
its own first paragraph - load manually, after AGENTS.md's gate, never by
auto-triggering on the description:
```yaml
---
name: agent-coordinator
description: The free-agents-free-models coordinator playbook, loaded ONLY after AGENTS.md's own gate (>=2 disjoint tasks AND `bin/buckets.sh lanes` >=2) has already passed - never load this speculatively or to decide whether to orchestrate; that decision is AGENTS.md's, made before this file is ever opened.
---
```
Checked both other references to this file (`docs/dev/ALIGNMENT.md`'s
historical mention, `test_bootstrap.sh`'s directory-existence check) -
neither depends on the file's content, so nothing else needed to change.

## `--isolate` worktrees are now a persistent POOL, not create-then-destroy (2026-09-28)

Same survey turned up a second, unrelated repo doing something genuinely
relevant: a git worktree pool manager that reuses a clean, already-warmed
worktree instead of paying full checkout/teardown cost per task. `run_task()`
was doing exactly that per-task cost every time under `--isolate` - create
a worktree from `$PROJECT`'s HEAD, use it once, destroy it and its
throwaway branch. Adapted the IDEA (never the code, never named in
anything fa prints - see the no-runtime-attribution policy above): a
git worktree pool.

- **`wt_pool_claim`/`wt_pool_prepare`** (orch.sh) replace the old per-task
  `wt_dir="${ORCH_DIR}/worktrees/${id}"`. One slot per possible lane
  (`pool-1..pool-$width`), flock-guarded (mirroring `run.sh`'s own bucket
  `lease_acquire`/`lease_release` idiom, not shared code - different
  resources in different files). A returned slot is `reset --hard` +
  `clean -fdx` to the CURRENT project HEAD before reuse, never destroyed;
  branches are `fa-pool-N` (persistent, per-slot) instead of `fa-task-<id>`
  (throwaway, per-task) - nothing to delete after a task anymore, just a
  lease to release. Slots persist across SEPARATE `orch.sh run`
  invocations too, not just within one, since nothing ever tears them down;
  a manual `rm -rf .orch/worktrees/` is the escape hatch if anyone wants
  the disk space back.

**Two real bugs caught while building this, neither by inspection:**

1. `wt_slot="$(wt_pool_get ...)"` - the first version acquired the flock
   lease and returned the slot number from the SAME function, called via
   command substitution. Command substitution forks a subshell to run the
   command and collect its output; the instant that subshell exits (as
   soon as the command finishes), every FD it opened - including the
   flock'd lease FD - closes, releasing the lock. Two concurrent tasks
   both "successfully" claimed slot 1, because the first task's lock was
   already gone by the time the second even asked. Fixed by splitting
   `wt_pool_claim` (acquires the lease - MUST be called directly, never via
   `$(...)`) from `wt_pool_prepare` (reuses or creates the actual worktree
   content - safe to substitute, holds no state that needs to outlive its
   own return). Caught by making a test suite assertion ("two independent
   concurrent tasks land on two distinct slots") actually force real
   overlap via `STUB_CONC_DIR`/`STUB_HOLD` (see test_concurrency.sh's own
   established pattern) instead of hoping instant stub commands happened
   to race - the bug was invisible without forcing genuine concurrency.
2. `git worktree add`'s own stdout ("Preparing worktree...", "HEAD is now
   at ...") was leaking into the captured return value (only stderr was
   redirected), corrupting `$wt_slot` with multi-line git status noise on
   every fresh slot creation.

**A third thing, not a bug, discovered while writing the corruption-
recovery test**: `git worktree remove --force` refuses outright
("validation failed... is not a .git file") when a worktree's own `.git`
pointer file is corrupted - `--force` overrides a dirty or locked
worktree, not a broken one. Confirmed directly before trusting it. The
actual recovery is `rm -rf` the directory first, then `git worktree
prune`, which clears git's now-dangling admin record for a path that no
longer exists - only then does a fresh `add` succeed.

New `test/test_worktree_pool.sh` (14 assertions): cross-invocation reuse,
a stray file from a prior task actually gets cleaned before the next task
sees it, corrupted-slot recovery, and slot count staying flat across four
separate runs. Existing `test_worktree_merge.sh` updated in place for the
new persistent-pool reality (a sequential dependency pair reuses one slot;
two genuinely concurrent tasks claim two distinct ones, forced via the
same `STUB_CONC_DIR` mechanism).

Full suite: 31 suites / 516 assertions, offline.

## Fix: the daily refresh never ran, and the suite spent real requests (2026-10-03)

Commits `9f3856f` (tests), `fc96516` (schedule + timing), `32574b0` (pins).

Found while re-reading this machine's state at the start of a session, not from
a report: `fa doctor` called the registry 6 days old although a daily refresh
was installed. `refresh.log` held two runs in 13 days, each a lone `[fa]
discovering credentials...` line, and `buckets.json` had not changed since
2026-09-27. The daily refresh (`ab78b31`, 2026-09-05) had never once succeeded.

**Two stacked causes, reproduced exactly before anything changed** (`env -i`,
cron's PATH, a scratch `FREE_AGENTS_STATE`):

1. **Cron's PATH finds no agent.** A cron job gets system directories only (here
   `/etc/environment` via `pam_env`; Debian's cron runs `-P`), while all seven
   agent CLIs live in per-user ones (`~/.local/bin`, `~/.opencode/bin`,
   `~/.kilo/bin`). Every `<agent>_identify` stops at `command -v`.
   `schedule.sh`'s own header said the absolute path "survives PATH changes" -
   true of `fa`, not of anything `fa` runs.
2. **The failure was silent.** `cmd_discover` opened with
   `_ident="$(cmd_identify 2>/dev/null || true)"`. `cmd_identify` dies - `exit`,
   not `return` - which ends the substitution's subshell before the inner
   `|| true` runs; the failed assignment then killed discover under `set -e`,
   its only error message already in `/dev/null`. Swept every
   `$(... || true)` in `bin/`: no other instance.

Nothing would ever have said so: `schedule_status()` existed and was never
called. It also quietly undercut `ae1bae4`'s reasoning (no unconditional
refresh in setup.sh *because* the cron self-heals within 24h).

**Fixed:**
- `fa schedule` saves the PATH it runs with (`<state>/schedule.path`), and the
  line is now `FREE_AGENTS_STATE='<state>' '<root>/bin/fa' refresh --scheduled
  >> '<state>/refresh.log' 2>&1` - the state dir pinned too, so an overridden
  location is the one refreshed and its saved PATH is the one found. `fa refresh
  --scheduled` restores the PATH, stamps `start` and `finished rc=N` in UTC, and
  never re-installs its own line (a re-install from there would write identical
  bytes, so the test checks the install message never appears).
- `|| true` moved outside the substitution, and `no_identities_reason()` says
  "no agent CLI found on PATH (looked for: ...; PATH=...)" or "found X but no
  credential any of them can use" - the line that would have named this bug on
  its first night.
- `fa doctor` gained a **daily refresh** section - advisory, never fails doctor,
  same rule as age: what the scheduled run will find on its saved PATH, the last
  run's outcome, a line installed the old way, a scheduled copy of the tool
  that is gone, stacked lines, and a registry 2+ days old despite the schedule.
- An old-shape line is replaced, not stacked beside (one `SCHEDULE_LINE_RE` for
  install/uninstall/status); a time set via `FA_SCHEDULE_HH/MIN` now survives
  re-installs (every `fa refresh` used to reset it to 03:00 - harmless only while
  the cron could not run); a failed crontab write no longer prints "scheduled".

**Second bug, found running the suite to verify the first: the tests spent real
requests.** `pi` was the only adapter without a stub, `sandbox_on` keeps the
real PATH behind `test/stubs/`, and `PI_AUTH` defaults to the real
`~/.pi/agent/auth.json` - so every `fa bootstrap` in `test_bootstrap.sh` probed
real models through the real `pi` with the real OpenRouter key. pi's own
session files (cwd = this checkout) show 9 per full run and ~600 since
2026-09-20. Nothing failed; the requests just went out. Fixed in layers: a `pi`
stub; `harness.sh` points every adapter credential override (read from the
adapters themselves) and `FA_CRONTAB_CMD` at nothing by default;
`test_adapters.sh` asserts every adapter's binary resolves to a stub and that
no adapter path - discovered by loading the adapters under a fake HOME, not by
the harness's own pattern - resolves under the real HOME. A full run now
creates zero pi sessions, and dropped from 4m19s to 2m42s.

**Third, found in the real run's own output: every recorded duration was
nonsense.** `date +%s%3N` is GNU-only; this machine's `date` is uutils coreutils
0.8.0 (Ubuntu 26.04), which ignores the `3` and prints nine nanosecond digits,
so a probe "took" `1611968496035662536ms`. Display-only (`.probe.ms`, logs - no
ranking reads it), but it is exactly what a person checking `refresh.log` sees.
`now_ms()` in `common.sh` uses bash 5's `EPOCHREALTIME` (digits only - its
decimal mark follows the locale); a source guard keeps `%N` out of `bin/`.

**Smaller, same session:** `test_adapters.sh` ran `setup.sh` with jq hidden and
setup asked "install them now? [y/N]" on stdin - from a terminal the suite sat
on a prompt it had captured into a file. `</dev/null` there and on every suite
in `run_all.sh`.

**Verified for real on this machine, not just in the suite:** `fa schedule`
replaced the old line (which pointed at the `~/Raimundo-Araujo-Avatar` clone -
whichever clone last ran setup owns the machine-wide cron), then the installed
line was run verbatim the way cron runs it (`env -i`, the PATH from
`/etc/environment`, `/bin/sh -c`): 7 identities, 739 model rows, registry
rewritten, `finished rc=0` in 3m37s. Its probes went through every adapter's
real invoke on the installed versions, which is what the version pins were
waiting for: opencode 1.18.33, kilo 7.6.2, hermes 0.21.3 (the invoke check
`hermes auth upgrade`'s fix deliberately left open), copilot 1.0.86, cursor
2026.09.18 and agy 1.2.16 all answered `ok`, and their pins moved (agy updates
itself - 1.2.12 to 1.2.16 within this session - so it was re-probed on 1.2.16
alone). `fa doctor` is clean: every harness `ok`, the daily refresh section
`ok` with the last run's `rc=0`.

**Seen, deliberately not acted on:**
- `pi_models` counts any `:batch` model as free. All three models the pi lane
  probed were `anthropic/claude-sonnet-*:batch`, all `dead` - here and on
  2026-09-27 - so that lane sits at health `unknown` with batch models first in
  its chain. Whether `:batch` ever means free is unverified; check pi's own
  model list before changing the rule.
- Catching up missed runs: see item 6 under "Next, if resuming".
- Other clones on the same machine still carry the old `schedule.sh` until
  updated, and their setup would install the old line again; `fa doctor` now
  flags an old-shape or stacked line, and `fa update` in that clone fixes it.
- `test_concurrency.sh`'s "width above lane count does not cause churn" sits ON
  its threshold: 12 standalone runs gave exactly 2 `no_lane` events every time
  (limit <= 2), with the old timing and the new alike, and one full-suite run
  got 3 and failed. A pre-existing flake, not this session's change; worth
  understanding why it is always exactly 2 before touching the limit.
  (Understood and fixed 2026-10-04: "Fix: tasks launched into lanes only on
  their way to being taken", below.)

Full suite: 32 suites / 564 assertions, offline.

## Feature: the coordinator stays free - workers never dispatch, work can detach (2026-10-04)

Commit `049d4ce` (code + tests).

The user's ask, as a software director: while the coordinator implements
something they are stuck waiting - no questions, no checking anything else -
so could the coordinator always hand implementation to an agent, "even if
it's himself", and stay available? And would that make orchestrators create
orchestrators?

Reframed before building: the need is not "always delegate" but "the
coordinator never blocks". Splitting for SPEED is the existing gate's call and
did not change; running in the BACKGROUND (for availability) is a separate
decision. And yes, as a rule in AGENTS.md it would have recursed: every agent
reads AGENTS.md, workers included, and nothing in fa stopped a worker from
calling `fa run` (checked - no guard existed). Steps 1-2 of a 5-step plan are
built; 3-5 are item 7 under "Next, if resuming".

**1. Workers never dispatch.** `adapter_invoke` - the one place any agent is
launched - exports `FA_DEPTH` one deeper than its caller (`local` + `export`:
the agent and its children see it, the caller's own value is back on return).
`refuse_if_worker` (common.sh) exits 6 inside a worker, called at every entry
point that launches agents: `run.sh` (not `--dry-run`, which `fa rank`
uses), `plan.sh` (its own check, since planning retries a failed call on
another candidate and would read a refusal as a bad model), `orch.sh run|resume`
(before its option loop, which copies a positional over tasks.json),
`buckets.sh discover|probe` (so `bootstrap`/`refresh` too) and `fa dispatch`.
Exit 6 is new: run.sh's 5 means requeue and 2 means failed, and a refusal must
not be mistaken for either. Workers are also told in the prompt
(`worker_preamble`, worded so plan.sh's planner is not told to stop planning),
and AGENTS.md now opens with "If fa launched you, you are a worker".

**2. `--detach` (bin/lib/jobs.sh).** `fa run --detach` / `fa dispatch --detach`
start the same command as a job in `.orch/jobs/<id>/` (j1, j2, ... -
sequential so a person can type them) and return at once. Detaching has to
survive the CALLER, an agent CLI's shell tool: `setsid` (own session, so a
tool that kills its process group on return does not take the job), stdio to
the job's log with stdin from /dev/null (a job holding the tool's stdout makes
the tool wait anyway), and a double fork. The runner records its own pid and,
on exit, `rc` + `finished_at`; `job_state` tells running from DIED by the
runner's command line, never `kill -0` alone (pids get reused). A detached
dispatch exports `FA_JOB`, and inside a job `fa dispatch` runs the plan
through orch whatever the gate says - in the background there is nobody to
"work directly"; a chain just runs serially. Cheap mistakes (no plan, a stdin
prompt) fail in the foreground, before anything detaches. `fa jobs [id |
--clean]`; `fa status` lists jobs at the end.

**A project run lock came with it.** Two `orch.sh run`s replaying one journal
would each dispatch the same pending tasks; in the foreground that took two
people, with `--detach` it is one stray command. `cmd_run` now holds
`.orch/.run.lock` (flock, `exec {RUN_LOCK_FD}>` - the codebase's own lease
idiom) for the run's whole life, and `run_task` closes it in each task
subshell, so a worker still running after its orchestrator died never blocks
the resume meant to recover it. `.orch/.gitignore` gains `jobs/`, repaired in
older projects the way `handoffs/` already was.

**Tested, and mutation-tested against each failure it exists to prevent:**
`test_worker_guard.sh` (36) - including end to end, a fake agent that runs
`fa run` itself: refused (6), its own run completes, exactly one agent ever
started; removing the marker shows the nested run really dispatching to
another lane. `test_detach.sh` (33) - "returns at once" is measured through
`$(...)`, which waits on a leaked stdout exactly like a shell tool would;
without `setsid`, a job dies with its caller's killed process group; without
the lock a second dispatch and a resume both get through; without the FA_JOB
branch a detached chain "works directly" and does nothing.

**Verified for real, not only against stubs:** a detached job has NO
controlling terminal at all (orch's task subshells still sit under the
coordinator's), and some CLIs misbehave without one. Two real detached runs,
side by side from a scratch project, on the anonymous lanes: kilo and opencode
both finished `done`, exit 0, in 29s, reparented and tty-less (`?` in ps).
The same run showed two prompt problems, both fixed and pinned:
- Every section of a worker's prompt ran into the next ("...absolute
  paths.Reply with..."): `$(...)` strips each preamble's trailing newlines.
  Pre-existing for the workdir and isolation preambles; the new worker
  preamble inherited it. Now joined with explicit blank lines.
- The first worker preamble named fa, run.sh, orch.sh and plan.sh. The opencode
  worker then spent its first turns listing `.orch/`, reading the job files and
  running `ps` before answering (the kilo one did not) - one sample, so not
  proof, but naming tools to a weak model invites it to go look. The preamble
  now names none; FA_DEPTH enforces the rule regardless.

**Also, in passing:** `run.sh --help` printed a fixed line range that had
already stopped short of the exit codes (now the whole header comment); the
README's "In tmux/herdr you'll see worker windows appear" was never true -
workers run headless - and now says so, with herdr panes as planned work; the
README layout listed `analyze.sh` under `bin/` (it is in `bin/lib/`).

Full suite: 34 suites / 636 assertions, offline, zero real pi sessions.

## Feature: workers leave the coordinator's own wallet alone (2026-10-04)

Commit `b4c84d8` (code + tests).

Step 3 of the director plan. Since `--detach`, the coordinator keeps talking to
the director while a build runs - on its own wallet. A worker landing on that
same wallet races it into one rate limit, and the director's conversation
starts failing exactly while work is in flight. (Before `--detach` the
coordinator sat blocked and silent during a build, so this rarely bit.)

**Finding the coordinator** (`coordinator_agent`, common.sh): walk up fa's own
process tree to the first agent CLI. Checked against this machine's real
processes before writing any of it: opencode, kilo and agy are native
executables (process name = agent); hermes names its process `hermes` though it
runs as `python -m hermes_cli.main`; copilot and pi are node scripts, so the
name is the script argument (`node .../bin/pi`); cursor-agent's wrapper can
leave only `node .../cursor-agent/.../index.js`, matched by directory - for
names of 4+ characters only, so `pi` never matches a stray `/pi/`. A shebang
script's own process is named `bash`; only its argument says what it is. The
nearest agent wins, and an agent fa has no adapter for (claude - this was
built from inside one) stops the search: it is on none of fa's lanes. Linux
/proc only; elsewhere nothing is detected and nothing held.

**Holding it back** (`coordinator_buckets`): every bucket that agent reaches -
which one its TUI is using right now is out of reach, so all of them, costing
a lane when one agent reaches two wallets. Applied in run.sh's chain (its own
line in the exclusion report; `-b` still wins), `buckets.sh lanes --workers`
(the dispatch gate's count - the plain count stays the inventory, so doctor
and setup never call a working machine laneless), orch's width and free-lane
check (counting the held lane as free would launch tasks into exit 5 and
straight back into the queue), and `fa doctor` names what is held and why.
Never every lane: with no other bucket holding a free model nothing is held,
and when everything else is cooling down run.sh shares the lane rather than
fail. A detached job is reparented, so its ancestry no longer leads to the
coordinator: job_start reads it at detach time and hands it down as
`FA_COORDINATOR` (also kept in the job dir). `FA_COORDINATOR=none` turns the
reservation off - and the test harness sets that by default, so a suite run
from inside an opencode session cannot quietly lose a lane.

Verified on the real registry: as opencode, `fa rank coding` drops all 9 of
opencode:zen's candidates and says why; lanes is 7 as inventory, 6 for
workers; doctor names the held wallet. From this session (claude): nothing
held, 7 and 7.

`test_coordinator_lane.sh` (32), mutation-tested seven ways: without the
directory rule cursor-agent goes unseen; without claude stopping the search an
outer opencode is held for nothing; without the hand-down a detached run loses
the reservation; and the chain, orch width, never-every-lane and sharing rules
are each caught by their own assertion.

Full suite: 35 suites / 668 assertions, offline, zero real pi sessions.

## Feature: inside herdr, every background job gets a pane (2026-10-04)

Commit `183455c` (code + tests).

Step 4 of the director plan. The user runs everything inside herdr, a
terminal multiplexer for coding agents whose sidebar shows each pane's agent
as working / blocked / done / idle. Inside herdr (`HERDR_ENV=1`, the herdr CLI
on PATH), a detached job now opens a pane of its own beside the coordinator's
that follows it (`fa jobs --follow`, new, and useful outside herdr too:
`tail -f --pid` on the runner, then the job's verdict), reports its state to
the sidebar (`pane report-agent --source fa`: working, then idle - which
herdr shows as `done` until someone looks), and ends with a `notification
show` - herdr's `done` sound, or its `request` (attention) sound on a failure.

Built from herdr's own agent reference (`herdr --skill`) and the 0.9.1 CLI on
this machine, not from memory: split the CALLER's pane (`--current`), wide to
the right and tall downward (a cell is about twice as tall as wide), with
`--no-focus` and the caller's cwd; read the new pane's id from the split's
JSON; close only panes fa opened (herdr's own rule - `fa jobs --clean` closes
finished jobs' panes, never a running one's). The pane is a window and nothing
more: the job runs exactly as it does outside herdr, so closing its pane stops
nothing, and every herdr call is best-effort and time-boxed
(`FA_HERDR_TIMEOUT`, 5s) - a dead or hung herdr server costs a detach seconds,
never the job or the coordinator. `FA_HERDR=0` turns it all off. One branch
in jobs.sh, nothing per adapter.

**Safety first, then code:** this session itself runs inside the user's
herdr, and every test process inherits `HERDR_ENV` and the live socket - the
moment jobs.sh could open panes, every suite that detaches a job would have
opened them in the user's real session. `harness.sh` now unsets every
`HERDR_*` variable before any suite runs, and `test/stubs/herdr` (logs each
call; fail and hang modes) shadows the real CLI; `test_herdr.sh` opts in
against the stub. Its mutation run showed the risk was real: without the
harness line, a suite inside herdr did call herdr (the stub, here).

**Verified in the live herdr session:** a real detached job (anonymous kilo
lane) returned in 1s, opened pane wD:p6 beside the coordinator's, herdr
reported it as agent `fa`, status `working`, then `done` after the run (rc 0,
1m47s); the pane showed the worker's output live, then `job j3: done after
1m47s`, then its shell prompt. `fa jobs --clean` closed it (`pane_not_found`
afterwards); the user's own panes (this session, an idle opencode) were never
touched.

Seen, not acted on: the kilo worker, given a near-empty scratch dir, spent its
first turns reading `.orch/jobs/*` - even with the worker preamble no longer
naming any tools, so workers explore whatever directory they are given; in a
real project there is real work there to look at instead.

`test_herdr.sh` (27), mutation-tested six ways: the harness no longer hiding
herdr, the split taking focus, the split ignoring the pane's shape, the
runner never reporting its end, herdr calls without a time box (a hung herdr
then held the detach for 121s), and `--clean` closing a running job's pane.

Full suite: 36 suites / 695 assertions, offline, zero real pi sessions.

## Feature: director mode - the coordinator stays available (2026-10-04)

Commits `04746e0` (fa jobs --news) and the prompt commit after it.

Step 5, which completes the plan. The coordinator prompt (`prompts/
coordinator.md`) gains "How we work: I direct, you stay available", placed
right after `fa doctor` since it governs how every request is handled:
implementation slower than a reply goes to the background (`fa run --detach`
for one piece, a task graph plus `fa dispatch --detach` for several), the
coordinator says in one line what it started and what it owns, and comes
straight back; quick work it still does itself (AGENTS.md's "keep the small
work"); it keeps off a running job's files; and "work in the foreground"
from the director turns it off.

**One mechanism, so the habit does not depend on memory:** `fa jobs --news`,
run at the start of every reply, prints each job that ended since the last
call - exactly once, with what to review (its log, `fa status` for a
dispatch, the diff and tests) - then what is still running, and nothing at
all when nothing happened. A turn-by-turn check is only kept if it costs no
attention when there is no news.

**The prompt had drifted, and now cannot quietly drift again:** it still had
the coordinator count `fa lanes` by hand and run `fa plan` + `fa orch run`
long after `fa dispatch` took that decision over (and now counts only lanes a
worker may take). Its gate section became "Writing the task graph" - write
`.orch/tasks.json` in your own loaded context, then `fa dispatch --detach`,
which decides the width. test_bootstrap.sh now fails if the prompt names an
fa command fa does not have, if `--detach`/`--news` disappear from fa, or if
the per-reply `--news` check is dropped from the prompt. AGENTS.md and the
coordinator skill card point at the same flow; the READMEs (EN + ES) describe
director mode under "Work normally".

Not verifiable here, and the reason item 7 under "Next" exists: whether a
real coordinator - especially one on a free model - follows it well.

Mutation-tested: `--news` that never marks an ending reported repeats it
forever and is never silent (2 failures); a prompt naming a command fa lacks
fails the guard (2 failures).

Full suite: 36 suites / 706 assertions, offline, zero real pi sessions.

## Feature: a task's verify command decides "done" (2026-10-04)

Commit `777a584` (code + tests).

Asked how they would use fa as a director across very different kinds of
software (this machine has the Android SDK, Gradle, JDK 21, .NET and SQL
Server tools on PATH), the honest answer was: fa fits work a machine can
check - and its own idea of "done" was thin. A task counted as done when its
declared files existed and had changed, plus an optional syntax check for JS,
Python and shell only. No project's own tests ever ran, and nothing at all
was checked for Kotlin, Java, C# or SQL.

**`run.sh --verify CMD`, or a task's `"verify"` in tasks.json** (orch passes it
through): a shell command run in the task's workdir - its worktree under
`--isolate`, so before anything merges - once the agent reports success. Only
exit 0 counts. Time-boxed (`FA_VERIFY_TIMEOUT`, 600s). On failure the SAME
agent, on the SAME lease, gets the whole task again with the command and the
tail of its output, for up to `--validate-rounds` checks (shared with
`--validate`); then it gives up with exit 1 and a `---VERIFY-FAILED---`
marker that orch journals as `verify_failed` (command, rounds, tail). `fa
status` marks finished tasks `(verified)` and shows a failed one's command so
it can be run by hand; RUN-META gains `verify` and `fix_rounds`.

**The ranking learns the verified outcome.** `record()` now runs AFTER the
gates, with a new state, `unverified`: a failure in stats, cat_stats and
agent_stats - so per-category ranking learns which models produce work that
passes its checks - but it never touches the model's probe (liveness: it
answered), never parks it (`cooldown_for` gives an unknown state 0) and never
touches the wallet's health.

**Three bugs in the existing `--validate` gate, fixed because verify shares it:**
1. The lane's lease was released BEFORE the fix rounds, so a fix round ran on
   a wallet another task was free to take - breaking one-task-per-credential.
   The gates now run under the attempt's own lease; the suite's fake agent
   checks the lease is held during its fix round.
2. The model was credited `ok` before the gates ran, so one whose work then
   failed validation still looked good to the ranking.
3. A fix round is a new, cold agent session, yet its prompt was only
   "VALIDATION FAILED. Fix these errors: ... Re-output the corrected file(s)."
   - no task, no workdir, no worker preamble, and a literal "\n" (bash does
   not expand it inside double quotes). `fix_prompt` now re-sends the
   preambles and the whole task, plus "do not weaken, skip or delete the
   checks or tests to get there".

Docs: the coordinator prompt (director mode's one-piece form is now `fa run
--detach --verify`; the task graph section explains scoping, with Gradle,
.NET and npm examples - a whole-suite run in one parallel task's worktree can
fail on a sibling's unfinished work), AGENTS.md, both READMEs, the skill card,
and CLAUDE.md's "Verify, do not trust" invariant.

Left as it was: `--validate-all` is still a flag nothing reads (the
"tests + lint" phase it reserved is largely what a task's verify now does -
wire it to that or remove it), and plan.sh's planner does not write verify
commands: the coordinator, who can see the project's real test setup, does.

`test_verify_command.sh` (36), mutation-tested seven ways: verify ignored,
the lease released before the fix rounds, a fix round without the task, an
unverified attempt credited ok, unverified marking the model dead, orch
dropping the task's verify, and no time limit - each caught by its own
assertion.

Full suite: 37 suites / 742 assertions, offline, zero real pi sessions.

## Docs: a director's walkthrough, and the gap it exposed (2026-10-04)

`docs/WALKTHROUGH.md`: a week with fa told as a story - one small project
(Linkbox, intranet short links) from `mkdir` to production, from the
director's chair, with every prompt, decision and check, including what goes
wrong (a rate limit, a fix round, a worker editing a test to pass, a page that
passes and looks wrong, a security hole no scanner sees, an invented
dependency). Every command and printed line was checked against the code; its
own Appendix D says what is real and what is story. Linked from both READMEs
as the place to start.

Writing it exposed item 8 under "Next": nothing stops or reports a worker's
changes outside its declared files, so a worker can pass its own verify by
editing the tests. Documented now as a README pitfall (EN + ES), and the
coordinator prompt now says to tell workers the tests are read-only and to
check every finished task's diff for undeclared changes. Also: both READMEs
still listed `docs/dev/RUN-*.md` run records, deleted back in `5615d50`.

## Feature: read-only files - a worker cannot pass by editing the check (2026-10-04)

Item 8, found writing the walkthrough: a worker could make its own verify pass
by editing the test, and nothing stopped or reported a change outside a
task's declared files. Under `--isolate` the edited test stayed behind but the
code it hid landed `(verified)`; in place it landed outright - and since
verified outcomes feed the ranking, the model that cheated got ranked UP.

**Read-only files** (`run.sh --readonly GLOB`, exempt with `--writable FILE`;
`readonly:` in `.orch/config.yaml`, which a new project now gets for its test
folders and CI files; a task's own `"readonly"` in tasks.json).
The default covers the usual layouts - pytest, RSpec, Maven/Gradle, Go,
Jest/Vitest, .NET test projects, GitHub workflows - and a test pins each one,
next to code whose names merely contain "test" (`src/latest/`, `contest.py`)
that must stay writable. The first default list missed Jest's `__tests__/` and
.NET's `*.Tests/` projects; that test is how it showed. Snapshotted
before the first agent call, and after every call - any outcome, initial
attempt or fix round - each changed or deleted protected file is put back and
each new one removed, BEFORE any gate looks at the work. So verify always runs
against the real tests. Restored from the snapshot, never from git: a
director's own uncommitted edit to a test survives. The fix round is told what
was undone and why; RUN-META lists it; a `---PROTECTED-RESTORED---` marker
lets orch journal it; a new finding kind, `protected_edit` (the ninth), names
the model. The snapshot is refreshed after every verify run: the verify
command is the director's own, and test runners write into test folders (a
first Playwright baseline, a new Jest snapshot) - without the refresh the next
restore deleted those as if a worker had made them. A task may still write
any file it declares (orch passes them as `--writable`); `fa run` applies the
project's list too.

**Undeclared changes, reported** (orch): before and after each task, git's view
of modified/deleted/untracked files with their hashes; whatever changed that
the task did not declare is journaled `undeclared` with its fate - "dropped,
not merged" from a worktree (and saved as `.orch/results/<id>.undeclared.patch`,
in case it was a line the task really needed) or "kept, in the project" in
place. git-backed only. `fa status` shows both kinds of note.

**A real bug, caught by the full suite, not the new one.** The protected-file
listing ended its loop on `[[ $f == $g ]] && ...`: when the LAST file listed
matched no pattern, the loop's status was 1, and under set -e + pipefail that
killed run.sh before the agent ever ran - every `fa run` in a project with a
`readonly:` list, which every new project now has. test_readonly.sh's own
fixtures happened to end on a matching file; the detach and herdr suites'
projects (whose .orch/config.yaml now carries the default) did not, and 15
assertions failed. Fixed with `if`, and orch's two new helpers end with an
explicit `return 0`. Pinned: a project whose file list ends on a non-match -
fails on the old loop.

`docs/WALKTHROUGH.md`'s cheating-worker scene now shows the new behavior: the
worker tries, fa puts the test back, the fix round is told, the worker fixes
the code, and `fa status` notes both the put-back and an undeclared change
kept as a patch. README (EN + ES) gains a "Tests stay the tests" bullet; its
pitfall is now "declare every file a task writes" (and add `readonly:` to a
project created before this); AGENTS.md, the coordinator prompt (review the
`fa status` notes) and CLAUDE.md (the invariant, nine finding kinds) follow.

`test_readonly.sh` (36), mutation-tested ten ways: no restore after a call,
no snapshot refresh after verify, writable exemptions ignored, new protected
files kept, orch dropping the list, no undeclared report, fa run ignoring the
project list, the fix round not told, the old loop that killed run.sh - and
the first default list.

Full suite: 38 suites / 778 assertions, offline, zero real pi sessions.

## Fix: tasks launched into lanes only on their way to being taken (2026-10-04)

Found while committing read-only files: that commit, run alone in a worktree,
failed test_concurrency's "width above lane count does not cause churn" (got
3, limit 2). Not new - the 2026-10-03 entry above saw it sit at exactly 2 and
asked why before anyone touched the limit - but read-only files made it fail
4 runs in 6, against 1 in 6 for the commit before (alternating runs, same
machine).

Why: orch's free-lane check counted only leases already HELD. A task launched
a moment ago has not taken its lane yet - run_task does its own setup, then
run.sh starts and picks one - so its lane still looked free, and the loop
launched another task into it; that one found every lane busy, exited 5 and
requeued (LANE_WAIT, 5s, escalating). The window is everything between
`run_task &` and the lease, so anything added to a task's start widens it:
the read-only lookups added a few milliseconds, and the check began failing.

Fix: run.sh touches `FA_LEASED_SIGNAL` once it holds a lane; orch points it
at `.orch/results/<id>.leased` (cleared before each launch and after each
reap) and counts a live task without one as holding a lane
(`unleased_running`). The two counts are taken in the order that errs safe:
tasks on their way first, held leases second. A task that takes its lane in
between is then counted twice - one launch too few, made up on the next pass;
the other order counted it not at all, which showed up as a churn of 1. That
order is argued in the code, not pinned: no test can make a lease land
between the two counts on purpose (the swapped order passed 3 runs of 3).

The over-wide check now demands 0 - 18 runs of 18 gave 0 after the fix, ten
of them while other test runs competed for the CPU. New in test_concurrency:
a fan-out whose every start takes a second (a copy of bin/ with run.sh behind
a `sleep 1`) - the old check launched the whole width and 5 tasks requeued;
now none do - and both halves of the handshake: orch gives every task a
signal path, run.sh writes it. Mutation-checked: the old check (churn 3 and
5), run.sh never signalling, orch never passing the path.

Full suite: 38 suites / 782 assertions, offline, zero real pi sessions.

## CI: the suite on every push and pull request (2026-10-05)

`.github/workflows/tests.yml` runs `test/run_all.sh` on every push to master,
every pull request, and by hand (`workflow_dispatch`): on ubuntu-24.04, what
most machines run, and ubuntu-26.04 (a public-preview image), the release fa
is developed on - side by side, neither cancelling the other. A read-only
token, kept nowhere (`persist-credentials: false`); the checkout action pinned
to a commit (v7.0.1); a 30-minute cap. A "Show the toolchain" step prints the
bash, coreutils, flock, jq, python3 and git versions, for when only one OS
fails. A newer push to a pull request cancels its older run; on master every
commit keeps its own result, so a break points at the commit that made it.

Before the first push the suite ran the way a runner sees it - a fresh empty
HOME and a system-only PATH (the command is in test/README.md) - and two suites
failed that pass on this machine: test_adapters's presence-broom check needed
the real `claude` CLI installed, and test_hermes_nous's `hermes_identify`
section the real `hermes` (the suite never called `sandbox_on`, so
`command -v hermes` found the installed one). Fixed: a fake `claude` on PATH
for that doctor run, and `sandbox_on` in test_hermes_nous. Nothing else leaned
on the machine: no test needed the git identity, and none wrote into HOME.

## Feature: the project check - the whole project, once a run lands (2026-10-05)

Option 2 of the CI/CD discussion. Each task's `verify` proves that task in its
own workdir; two tasks can each pass theirs and still break each other once
both land, and nothing ran the project's own suite after a run - the
walkthrough had the director run it by hand.

`verify:` in `.orch/config.yaml` (orch init writes it empty, with examples) is
run with `bash -c` in $WORK - where the run's work landed - once the dispatch
loop ends, but only when a `done` came after the last `project_check` in the
journal: a resume after a crash that came before the check still gets it, a
run that landed nothing does not. Time-boxed (FA_PROJECT_VERIFY_TIMEOUT,
1800s). On failure ONE worker is sent (`send_fixer`): run.sh in $WORK with the
check's output, what landed (each task with its files), the project's
read-only globs, and the check itself as its `--verify` - so run.sh's own fix
rounds apply and "fixed" means the check passed. What it changed is git's view
(dirty_state before/after), like the undeclared report; when the run commits
its work (--isolate, push mode) the fix is committed as "fa: fix the project
check", or a later worktree would start without it. FA_PROJECT_FIX=0 reports
only. `fa status`: check passed / fixed (what the worker changed) / CHECK
FAILED with the log path; a check nobody fixed makes the run exit 1.
YAML quotes around the command are dropped.

test_project_check.sh (29): none configured, passes, the pair each passing its
own check (the motivating case: caught, one worker fixes it, its prompt has
the check, the output, what landed and the read-only rule), cannot be fixed,
fixer edits the test (put back, still fails), FA_PROJECT_FIX=0, resume with
nothing new, quoted command, isolated fix committed, the init line.

## Feature: push mode - a branch, a pull request, and what CI says (2026-10-05)

Option 3. `mode: push` was only ever logged, `automerge` read by a function
nothing called, and the config template promised "can push and create PRs" -
the README carried an honesty note saying so. Now it does what it says.

Design. The run builds on a new branch, `fa/<UTC time>` (a `-N` suffix if
taken), in its own worktree, `.orch/worktrees/run` - the director's working
directory is never switched or touched, and their uncommitted work never
mixes in. A new global, $WORK, is where a run's work lands: $PROJECT except in
push mode; run_task's in-place workdir, snapshot_files, the pool slots' source
HEAD and the merge-back target all read it now. Every task's DECLARED files are
committed there - isolated ones by the existing merge-back, in-place ones by a
new commit_work (same fa identity, same merge lock) - and nothing else: a file
a task wrote outside its declared ones is "not committed, so not pushed".
After the project check: push (plain, never forced, GIT_TERMINAL_PROMPT=0 so a
background job cannot hang on a credential prompt), then `gh pr create`
(--body-file: each task, its files, model and lane, the project check's
outcome) - a DRAFT if the project check failed, which then also stops the run
from waiting on CI or merging. Then ci_wait: the commit's check runs and
commit statuses through `gh api` - gh 2.46, what Ubuntu ships, has no JSON
for `pr checks` - polled every FA_CI_POLL (15s); "all finished" counts only
when two looks in a row agree, since checks register late and not all at once;
no check at all within FA_CI_APPEAR (120s) is "none"; FA_CI_TIMEOUT (3600s)
bounds the rest. A failing check goes to one worker with its job's
`gh run view --job N --log-failed` tail (read-only files held, the project
check as its verify when there is one), its change committed as "fa: fix CI
(<checks>)" and pushed, up to FA_CI_FIX_ROUNDS (2); a fixer that changes
nothing ends it at once. `automerge: true` merges only work something checked
- CI passed, or no CI and the project check passed - trying merge, squash,
rebase in turn, from a neutral cwd so gh never touches local branches.
Setup refuses (exit 3) before any work without git, at least one commit, an
`origin`, gh, or a logged-in gh; GH_REPO is set from a GitHub origin URL so a
second remote (a fork's upstream) cannot leave gh asking which one.
A plan keeps its branch: the journal belongs to one plan (see the fix
below), so its latest `branch` is this plan's, continued - by `fa resume` or
by the same plan run again, later pushes updating the same pull request -
while that pull request is open; merged (by fa, or on GitHub - one `gh pr
view`) or closed, the next run starts a new branch, as does a new plan. The
same plan with nothing new pushes nothing and repeats CI's last verdict; a
branch whose worktree is gone is not continued, with a warning instead of a
quiet restart. `fa status` shows
branch -> base, pushed sha, the PR, CI (with fix rounds), merged / not merged
and why / the last push error.

The gh stub (test/stubs/gh) now scripts all of it - PRs, merges with
refusable methods, check runs per pushed commit from GH_STUB_CI ("fail pass":
the first commit fails, the fix's commit passes; each commit's first look is
in_progress), a failing job log - and applies -q/--jq with real jq. Origin is a
bare repository in a temp dir; `pushInsteadOf` lets origin claim a GitHub URL
(for GH_REPO) while pushes still land locally.

test_push_mode.sh (56; 59 after the real trial below). Mutation-checked with
the project check's and the new plan's: 27 mutations on the final code, all
caught (28 with the trial's) - after one first escaped:
the GH_REPO assertion's `[...]` was a grep character class matching nearly
any line (the second time in this session; escaped now, and every other
needle in the three suites audited for the same trap).

## Fix: a new plan starts a new run record (2026-10-05)

Found while writing push mode: completed_tasks() read every `done` the journal
ever held, and nothing reset the journal between plans. plan.sh names tasks
with short slugs ("api", "tests"), so a second `fa dispatch` whose planner
reused one had that task skipped as already done - silently; in push mode the
new branch simply lacked its work. Now cmd_run journals `plan md5=<tasks.json>`
and, on `orch run` meeting a different plan, moves the journal to
`.orch/history/journal-<time>.ndjson` first (gitignored; write_orch_gitignore
repairs old .gitignore files). `resume` never does (an edited plan - an
unblocked task - continues), `run` on the same plan keeps it (done stays done),
a dry run changes nothing. A journal from before plans were recorded counts as
another plan's only when it names a task this plan lacks. test_new_plan.sh
(12).

The full suite stayed green through all three: nothing relied on the old
behaviour.

## Push mode against real GitHub - and the flaw it found (2026-10-06)

The trial the stub could not be: a private throwaway repository,
rcsoftinc/fa-push-trial (safe to delete - the gh token here has no
delete_repo scope, so it is the web UI or `gh auth refresh -s delete_repo`),
one task ("write src/greet.sh with a greet function", its own verify the unit
test), `verify:` the same test, `automerge: true`, and a CI workflow on
pull_request that also enforces a rule the task never mentions: scripts must
be executable. `fa orch run`, 170 seconds, exit 0:

- branch fa/20261006-141909 in .orch/worktrees/run; the working directory
  stayed on its commit with no src/ - only orch's own .orch/.gitignore appeared;
- the task on kilo:anon (a free kilo model) wrote correct code, its verify and
  the project check passed; committed as free-agents, pushed over HTTPS
  through gh's credential helper; PR #1 opened with the generated body;
- the repository's FIRST workflow run was created 55s after the PR, its check
  run ~60s after - then failed: "src/greet.sh must be executable - run: chmod
  +x src/greet.sh" (mode 100644);
- the CI fixer, on another lane (opencode:zen), got that line through
  `gh run view --job N --log-failed`, ran chmod +x; dirty_state saw the mode
  change, commit_work committed it ("fa: fix CI (test)", +0 -0), pushed;
- the second run started within seconds and passed; `gh pr merge --merge`
  merged PR #1; main has src/greet.sh at 100755; fa status showed every line.

The flaw: a check run that took 60s to register was half of FA_CI_APPEAR
(120s), after which ci_wait called it "none" - and none plus a passing
project check is automerge's green light. A slower day would have merged
work CI never saw. Now a branch with a workflow mentioning `pull_request` is
waited for until FA_CI_TIMEOUT, and a timeout never merges; "none" is left for
repositories with no such workflow. test_push_mode (59) has the case: a PR
workflow whose checks never show up - timeout, no merge, exit 1; without the
fix it merged.

## Fix: a frozen probe, paid models counted as free, a dead wallet counted as a lane (2026-11-03)

All three surfaced on one fresh VPS install (Ubuntu 26.04), in one `setup.sh` run.

**Agents froze with their timeout.** `setup.sh` sat on "probing wallets" for 25
minutes with `timeout 90 agy` and `agy` both in state `T`. `timeout` puts its
command in a background process group, so a command touching the terminal gets
the group stopped - and this machine's `timeout` is uutils coreutils 0.8.0, which
does not ignore those signals as GNU's does, so the limit freezes too. Reproduced
with a stub (`stty sane </dev/tty`): a 4s limit still frozen at 9s. Fixed with
`timeout_no_tty` (common.sh), which runs agents and verify commands under
`setsid -w`, so opening `/dev/tty` just fails. `test_no_tty.sh` drives all seven
adapters inside a real pty and fails on any bare `timeout` at those call sites.

Not known: what real `agy` did to trigger it. It always opens `/dev/tty`, but
strace of a healthy run under a pty showed no terminal ioctl and no stop, so the
trigger is intermittent. The fix does not depend on it. Also ruled out: its log's
`You are not logged into Antigravity` lines are startup noise, present in runs
that answer `ok`. `hcall` (herdr) keeps its plain 5s timeout.

**`:batch` counted as free.** Resolves the question left open in the 2026-10-03
entry: OpenRouter's public `/api/v1/models` prices `:batch` at half rate, not zero
(`claude-opus-5.5:batch`: $2/$10 per Mtok). `pi_models` counted all 40 as free and
they came first in the wallet's chain; only their `dead` answers kept real tasks
off them. Now `:free` only. That wallet went from `unknown` to `ok`, 53 listed
free models to 13. `test_pi_free.sh`.

**New health state: `unresponsive`.** A timeout or dead model blames only that
model, so a wallet with nothing else stayed `unknown` and counted as a lane.
`opencode:zen` did, after its free tier ended here. `cmd_probe` now sets the state
when every model tried was `timeout` or `dead`. `rate_limited`, `provider_error`
and `local_network` never set it: they mean the provider answered, or the fault
was ours. `wallet_answered_pred` (common.sh) is the one definition, used by `fa
lanes` and dispatch alike. `test_probe_unresponsive.sh`.

Deliberate trade-off: it has no expiry, because a cooldown would put it back in the
lane count. An answer from `fa probe --bucket ID`, `fa refresh` or the daily run
restores it, so a provider outage across all tries at 03:00 can bench a healthy
wallet for up to a day. `fa lanes -v` shows the state and the recheck command.

**Seen, deliberately not acted on:** `setup.sh` runs `chmod +x` over `bin/lib/*.sh`,
so `jobs.sh`, `keys.sh` and `quota.sh` show as mode changes after every install.

## Fix: lanes that answered probes but could not work (2026-11-04)

A probe only asks for text and sets no `FA_WORKDIR`. A real task sets it and runs
commands, so a lane can pass every probe and fail every task. One harmless shell
task through each free adapter's own invoke, checked by the file it had to create
rather than by its reply:

| Agent | Result |
|---|---|
| opencode 1.19.5, kilo, hermes | acted |
| pi 1.4.0 | `Unknown option: --add-dir`, so **every real task failed**. Now started in the workdir, re-tested for real, pin moved to 1.4.0, and the stub refuses the flag as the real one does |
| agy 1.4.12 | `no output produced ... headless mode cannot prompt ... auto-denied`, exit 0, and classify scored it **`ok`**. Now scored `dead` |
| copilot, cursor | not run: a test spends their metered allowance. Their flags still appear in `--help` |

`test_worker_unattended.sh` covers the launch shape of all seven.

**agy gets `--dangerously-skip-permissions` on real tasks only**, on the user's
decision, over an allow-list in `settings.json` that would also apply to its TUI. A
probe has no workdir and only asks for text, so it gets no grant, and neither does
the daily refresh. Proven on 1.4.12 by a real task the user ran, because Claude Code's permission
check refuses to launch agy with this flag. Its pin moved with that run. That same run
started agy's updater, so the machine was on 1.5.0 six seconds later and `fa doctor` read
`differs`, as it should. The user then ran a real task on 1.5.0 the same day (first attempt,
`--verify` passed, still 1.5.0 afterwards), and the pin moved to 1.5.0.

**agy is metered now**, on the user's decision. Antigravity's pricing page (checked
2026-11-04) lists a $0 tier with weekly rate limits and AI credits only on paid plans, so
it is an allowance like copilot and cursor rather than an unlimited pool. Two declarations
had to change: `FA_agy_METERED` for `fa doctor`, and `{"metered":true}` on the identity line
for the registry and the scheduler. `test_metered.sh` now fails if they disagree. Still open:
`agy models` reports no prices, so "free" remains an assumption; the page does not promise
that the free tier stops rather than bills, as GitHub does for copilot. The account on this
machine is a regular free Google account (the user's word, 2026-11-04), and a real task reached
`claude-opus-4-6-thinking` on it, so Opus is available on that tier even though the page does
not say so.

**A wallet that is out now gets reported.** `unresponsive` has no expiry, so `fa
doctor` names the wallet and the recheck command, and `prompts/coordinator.md` tells
the coordinator to pass that on and offer the recheck. Documented in `docs/SETUP.md`
and both READMEs, along with a new Permissions section: do not run as root, and allow
exact commands in sudoers instead.

**Free-only audit.** Every model marked free was priced against OpenRouter's public
list: none of those it lists is paid, and pi's 13 are all there at zero. The rest are
not on that list and rest on each CLI's own data: `cost` zero for opencode and kilo,
`isFree` or zero pricing for hermes, and agy's are assumed free by its adapter.
Copilot and cursor are monthly allowances, not free. Each `fa refresh` spends about
one copilot credit (200 to 198 over two), so the daily run costs about 30 a month.

**Next, if resuming:** a probe that makes one real tool call would have caught both
of these lanes on day one. Not built, because it costs more than a text probe on
every wallet.

**CI race, not a regression.** The first push of this work failed `test_herdr.sh` on
26.04 ("FA_HERDR=0 keeps herdr out of it entirely"). A job writes its rc before its
last herdr calls, so the suite could clear the log and then catch those late calls.
Forcing that delay fails the same way on `d75dff5`, from before this work. The suite
now waits for the job to exit (`wait_gone`) instead of sleeping and hoping. The rc
order stays, so a hung herdr still cannot hold up a job's result.

## Feature: workers cannot use `sudo` (2026-11-05)

A user gave their coordinator a short sudoers list with no password. Workers run as
the same user with approvals off, so every worker got that list too. `timeout_no_tty`
now starts its command with `setpriv --no-new-privs`. All agents and both kinds of
check already go through it, and `test_no_tty.sh` fails on anything that goes around
it. Checks get the flag because they run code a worker just edited. Where `setpriv` is
missing or fails, the work still runs without the flag. The coordinator prompt says to
read `sudo -n -l` and to hand anything else to the user as a script.

**Real tasks found what the stubs could not.** One task per free agent wrote
`grep NoNewPrivs /proc/self/status` to a file:

| Agent | Flag | |
|---|---|---|
| kilo, opencode, pi | 1 | |
| hermes | **0** | its commands ran in `hermes-gateway.service`, with the gateway as parent |
| copilot, cursor | not run | a test spends their metered allowance |
| agy | not run | Claude Code's permission check refuses to launch it with this flag |

`hermes -z` always goes through the gateway for its home (`gateway_chat.py`), and
there is no switch to run it in-process. A service that is already running is outside
the worker's process tree, so nothing fa sets on the worker reaches those commands.
fa can't fix that, so `docs/SETUP.md` gives the service a `NoNewPrivileges=yes`
drop-in. **Confirmed after a reboot:** the same real task on this machine reported
`NoNewPrivs: 1`, still in that service's cgroup, and `sudo` refused a command on the
coordinator's list with its "no new privileges" error. Telegram reconnected as usual.

**Not checked:** a gateway hermes starts for itself when no service is running; and
whether fa's timeout stops a hermes command, or `HOME` contains it, since both also
rest on the process tree. Recorded with `fa findings --note`.

**Not a boundary.** `systemd-run --user` starts a process without the flag (tested),
and a worker can edit `~/.bashrc`. Only a separate Linux user would stop those.

## Feature: a job's pane shows its agent as it works (2026-11-05)

The herdr section above says a pane showed the worker's output live. On this code it
did not: each adapter captures the output because fa classifies it, so a fake agent
printing a line every 3s reached fa all at once at the end. A pane showed fa's own
lines, then the whole reply.

`timeout_no_tty` now also copies each line to the job's log as it arrives, when the job
set `FA_LIVE_LOG` and the caller set `_FA_LIVE_TAG`. The tag is a plain variable, not
exported, and only `adapter_invoke`, `run_verify` and `project_check` set it, so a
caller that discards stderr keeps doing so. What fa captures is unchanged, byte for
byte. The log is now opened with `>>`, or fa's own writes would land on top of the
copied lines. `fa run` drops its final print inside a job, or the reply would show
twice; a dispatch and `fa plan` read their result from stdout, so they keep it.

**Real agents, each given three steps of `sleep; echo`, then timed line by line:**

| Agent | What the pane shows |
|---|---|
| kilo, opencode | Each command as it finishes, and their colour codes (they send them even into a pipe, which is why whole sequences are stripped) |
| pi, hermes | Nothing until the end: `pi --print` and `hermes -z` print only the final answer |
| copilot, cursor, agy | Not run, for the same reasons as above |

So fa adds its own line every `FA_LIVE_STEP` seconds (15): the files changed since last
time, or after four quiet steps, that work continues. This works for any agent, and it
skips dot folders and `node_modules`, so a dependency install cannot drown it.

**Verified in the live herdr session:** two real detached jobs started from Claude Code,
so `--detach` is not refused by its permission check. Kilo's pane showed its steps. Pi's
showed `(fa: 0m30s in, changed: a.txt)` and `(fa: 1m0s in, changed: b.txt)`, then its
reply. Neither log held an escape code.

`test_live_output.sh`, mutation-tested twelve ways: log opened without append, result
repeated, stderr not copied, escape codes kept, agent not tagged, no live log, task check
not tagged, project check not tagged, progress joining the captured output, progress
never stopped, colour-only lines kept, and dot folders not skipped.

**Next, if resuming:** cursor's `--output-format stream-json` might show real steps, but
it changes what classification reads, so it was not tried.

## Feature: a tab for each job and each dispatched task (2026-11-05)

The user watched the panes above and asked for what they had meant: each agent in its
own window, named by herdr, not a split of the pane they were reading. Replaces the
split from 2026-10-04, along with its layout rule.

Herdr recognizes an agent only in the foreground of its own terminal. Workers run in the
background with no terminal, on purpose (`timeout_no_tty`), so real recognition would
mean driving interactive agents through `herdr agent start` and reading their screens to
classify them. The user chose not to: fa names the agent itself instead, and the tabs
look the same. Nobody can type to an agent, which is the visible cost.

All of fa's herdr code now lives in `bin/lib/herdr.sh`, because run.sh, orch.sh and the
job runner all need it.

- **A tab per job:** `tab create --no-focus`. Closing a tab's only pane closes the tab, so
  `--clean` still closes panes.
- **A tab per task:** `run_task` opens one when it runs inside a job, and a requeued task
  keeps it. It runs `fa jobs --follow <job> <task>`, which filters the job's log down to
  that task's lines, so there is still one log with one writer. The plan keeps a tab too,
  for the overview.
- **The agent's name:** `adapter_invoke` reports it to the sidebar and renames the tab on
  every attempt, so a fallback shows. It also logs `(fa: starting, model ...)`, so a silent
  CLI's tab is not blank for its first 15 seconds.
- **Report numbers:** real herdr ignores a report numbered lower than the last, so they are
  milliseconds now, not 1 and 2.

**Found by the suite:** `bin/fa` runs under `set -e`, so reading a missing `herdr_agent`
aborted the end-of-job report for any job where no agent had started, and its failure
notification with it. Mutation testing also caught a test that passed because its fake
view had no pane; it has one now.

**Verified in the live herdr session:** a real two-task `fa dispatch --detach`, the first
real dispatch from Claude Code. Three tabs opened (`fa j1`, `alpha opencode`, `beta
opencode`) with focus kept. Both tasks verified, in 49s. Each task tab held only its own
lines and ended on `done`. A real `fa run --detach` opened `j1 kilo`, `working` then `done`.

**Seen, not fixed:**
- That plan's own tab showed no agent in the sidebar after it ended, though a probe shows
  herdr accepts `fa` as a name. Not investigated; the notification still fired.
- In a project that is not a git repo, tasks share one folder, so a task's `changed:` line
  can name a sibling's file (`alpha.txt beta.txt` above). In a git repo, parallel tasks get
  their own worktrees, so this should not arise; that case was not run for real.

`test_herdr.sh` now has 56 assertions, mutation-tested nine ways: agent not named, no task
tab, task end not reported, task falling back on the job's view, fixed report numbers, tab
taking focus, task view showing everything, `--clean` leaving task tabs, and a task marking
the job's view ended.

## Docs: what the machine and the project must provide (2026-11-05)

Setting up a real project (a pnpm monorepo on a fresh Ubuntu VPS, with Claude Code as
coordinator) turned up four requirements that no doc named. All four are now in
`docs/SETUP.md` section 4b:

- **`PATH`:** workers and checks inherit the coordinator's. Here `~/.local/bin/node`
  pointed at the agents' Node 22, so `nvm use 24` had no effect, and the project's
  Node 24 had to come in through a `pnpm` wrapper script.
- **Worktrees:** a parallel task's copy holds tracked files only, so `verify` must
  install dependencies. Read from `wt_pool_acquire` and `git worktree add` in orch.sh;
  not yet seen in a real parallel run on this project.
- **Push mode:** `GIT_TERMINAL_PROMPT=0 git push` fails with "could not read
  Username" when git has no credential helper, even with `gh` logged in. GitHub also
  refused a branch that added `.github/workflows/ci.yml` until the token had the
  `workflow` scope. The 2026-10-06 trial passed because that machine already used gh's
  credential helper.
- **herdr:** not a service, so after a reboot the coordinator has to be started inside
  it again, or jobs run without tabs.

## Contributors: fa commits as the project, and no co-authors (2026-11-07)

GitHub lists every commit author as a contributor, so fa's `free-agents@localhost`
identity showed up in projects it built, next to `root@<host>` commits and
`Co-Authored-By` trailers. The owner asked for a single contributor:

- **`fa_commit` (orch.sh)** commits with the project's own `user.name` and `user.email`;
  the `fa: ` subject is what marks fa's commits. Only a repository with no identity at all
  (a CI machine) gets `free-agents@localhost`, because git refuses to commit without one.
  `test_worktree_merge.sh` asserts the project's identity.
- **No co-author trailers** in this repo's commits (CLAUDE.md, working agreements).
- History of this repo and of the NovoBanca project was rewritten on 2026-11-07 to drop
  the trailers and map `free-agents@localhost`, `root@…` and the work email to
  `rcsoft <rcsoft@gmail.com>`. Trees are byte-identical; commit ids changed, so an older
  clone needs `git fetch && git reset origin/master`.

**Later the same day: `Assisted-by`.** For statistics on which tool wrote what, each fa commit
now ends with `Assisted-by: <agent>:<model>`. fa takes it from the RUN-META footer of the
attempt that succeeded (`assisted_by` in orch.sh), so it is what fa launched, not what a
model claims. It covers task merges, push-mode commits and both fixers (`_check`, `_ci<N>`),
and never includes the bucket. `git blame` plus `%(trailers:key=Assisted-by)` attributes
each line through its commit. A commit holding both a worker's output and the
coordinator's edits would need both names, so fa keeps one commit per task.
`test_worktree_merge.sh` (against the journal) and `test_push_mode.sh` (the CI fixer)
assert it, and removing the trailer line fails both.

## Reference: the tool against an outside checklist (2026-11-11)

An article on agent engineering ("Harness, Loop and Graph", published 2026-11-05) was
read against the tool; `references/harness-loop-graph-2026-11-11.md` keeps the
comparison. Its three layers are the ones `PARADIGMS.md` already uses, and against its
checklist the tool holds: a verify step the actor cannot edit, classification on output,
policy outside the model, typed edges, a replayable journal, an idempotent pull request,
an explicit join, budget exits, redacted findings. Four things it exposed went into "Next,
if resuming" as items 11-14 (a retried task gets no feedback, lane-minutes per verified
task, counters that never forget, an eval the tool ships with), and three existing items
(2, 6, 10) got outside confirmation. Declined, with reasons in the note: an LLM evaluator
per task, token accounting, a stall detector on fix rounds, model-written workflows.

## Feature: a retried task is told what its previous attempt did (2026-11-11)

Item 11 above. A task that fails for real is dispatched again (`TASK_RETRIES`, 2 by
default), and until now the retry got the prompt `build_prompt()` produced the first time:
it did not know an earlier attempt existed, which check it failed or how, nor whether that
attempt's edits were still in the directory. `retry_context()` (orch.sh) reads the task's
last `verify_failed`, `validation_failed` or `unverified` event from the journal and puts
in front of the retry's prompt what failed and how - the command and its tail, the
validation errors, or the missing files - then whether the earlier attempt's changes are
still in the directory (in place) or gone (an isolated slot is reset before reuse), the
same "do not weaken the checks" line a fix round gets, and the whole task. No model call,
no lane spent. A first attempt gets nothing, and so does a retry after `attempt_failed`
(no agent answered: there is nothing to tell). The journal records `retry_informed` with
the event it drew on. `test_verify_command.sh` covers the in-place verify case, the
isolated case and missing files, and a first attempt being told nothing; removing the
prepend in `run_task` fails them.

## Feature: lane minutes per pass in `fa profile` (2026-11-11)

Item 12 above. The registry counted ok and fail per model, per category and per harness,
and nothing counted time: two models with the same pass rate looked the same when one of
them took three fix rounds to get there. `record()` (run.sh) now adds each scored attempt's
lane time as `.ms` next to the counts, in `.stats`, `.cat_stats` and `.agent_stats`, under
the same fault gating (a wallet fault books nothing). The time is `lane_ms`, the span the
lease was held for that attempt - the agent call, then the validation or verify command
and its fix rounds - because that is the time no other task could have the lane for;
RUN-META carries it beside `ms`, which stays the last agent call alone. `fa profile`
divides it by passes: `min/ok` beside every rate, the failed attempts' time included, and
`n/a` until a pass has been recorded with timing (a registry from before this has counts
and no `ms`; `discover` carries the field over like the counts). It also gained a per-model
section, since the number exists to compare models and nothing showed per-model stats at
all: one block per wallet and model that has been dispatched. The score in `candidates()`
does not read it; that is item 12's second decision and is not taken here.

Tests: `test_agent_ranking.sh` (ms booked on the agent, its category and the model after
a stub run; nothing booked on a wallet fault; the profile text for 4.2, 3.1 and 2.5 min/ok,
n/a for no passes and for a record without timing, a never-dispatched model absent) and
`test_verify_command.sh` section 7 (a verify command that sleeps: `lane_ms` exceeds `ms`
by that much and the model's record grows by the whole span). Removing the `.ms`
accumulation fails five of them, booking `ms` instead of `lane_ms` fails two, dropping
the column fails five. Two test fixes found on the way: Test 3's "wallet fault" run never
faulted (kilo's route to the same model, ranked first by then, served it), so both stubs
are now rate-limited and the before/after tallies compared; and `clear_modes` in
harness.sh unset `KILO_STUB_MODE` while `mode_for` exports `kilo_STUB_MODE`, so a mode
leaked for the rest of a suite - it now unsets both spellings.

## Feature: evidence fades with a half-life (2026-11-11)

Item 13 above. `.stats`, `.cat_stats` and `.agent_stats` were lifetime counters: nothing
was dated, a failure weighed twice a success in `candidates()`, and a model demoted months
ago ran again only once everything above it had failed on the same task - while free
models change under the same name. Now every count the ranking reads is halved for every
`FA_HALF_LIFE_DAYS` (30; 0 turns it off) since the record's date, in two places. `record()`
fades what is there before adding this attempt and dates the record (`at`, epoch seconds;
lane time `ms` fades with the counts, so min/ok stays a recent average; counts kept to
four decimals). `candidates()` fades what it reads, so a record nobody writes to any more
fades too. The gate that lets the cold-start prior speak - "no evidence in this category" -
is now less than one attempt of evidence as it stands, so a demotion heals to a cold start:
the model is reconsidered the way a new one is, its faded failures still counting for the
little they are worth. A decay, never a reset; nothing is zeroed. Undated records (every
registry from before this) count at face value until written; `discover` dates them once
when it carries them over, so from the next refresh they fade like the rest. `fa profile`
shows the faded counts, to one decimal, and says so in its header. Agent evidence (the
Beta posterior) fades the same way. Item 5's known-bad band falls out of this: known is at
least one attempt of evidence as it stands today, cold is less.

Tests: `test_ranking.sh` (a record one half-life old counts half before this attempt is
added, lane time with it, dated today; four failures from five half-lives ago rank above
three from today, and below them with `FA_HALF_LIFE_DAYS=0` or re-dated today),
`test_agent_ranking.sh` (ten harness successes dated ten half-lives ago rank below two
from today, above them undated; the profile shows a record one half-life old at half its
counts, same rate and min/ok, and lifetime counts at 0), `test_discover.sh` (undated
carried stats and agent_stats are dated by that discover; a dated record keeps its date).
Each of four mutations - reading at face value, writing without fading, the profile
without fading, discover without dating - fails only the assertions written for it.

## Feature: `setup:` for fresh checkouts (2026-11-11)

Item 10 above. An isolated task's pool slot and push mode's run worktree start from a
clean checkout - no `node_modules`, no `.venv` - so a verify command that needed them failed
for a reason that was not the code, and the config could only tell you to install first.
`setup:` in `.orch/config.yaml` is one command (bash -c) run in a checkout when it is new:
`wt_pool_prepare` runs it on a slot it just created, and on a reused slot when it never ran
there or the line has changed since (a marker beside the slot, `.pool-N.setup`, remembers
the command's md5; not written after a failure, so the next task tries again); `push_setup`
runs it in the run's worktree once it exists. What it installs stays between tasks: a slot
with a setup is reset to HEAD with `git clean -fd`, keeping ignored files, where a slot
without one keeps `clean -fdx` as before. Output goes to `.orch/results/_setup-<where>.log`,
the journal gets a `setup` event either way, and a failure is said, shown by `fa status`
(`SETUP FAILED`) and does not stop the tasks there: a docs task may not need the install,
and the verify of one that does will say so. `FA_SETUP_TIMEOUT` (1800s) bounds it. `git
worktree prune` now runs before a slot is created, so a slot directory removed by hand no
longer blocks the next run. The config template `fa init` writes documents it next to
`verify:`. Tests in `test_worktree_pool.sh` (once per slot, kept across resets, run again
on change, a failure reported, journaled and shown by `fa status` with the task still
running and the next one trying again, and without a setup a reset still removing ignored
files) and `test_push_mode.sh` (runs in the run's worktree before any task; a verify that
needs it passes, the project check too; nothing lands in your working directory).

## Fix: the taxonomy names what 25 findings showed (2026-11-11)

`fa findings` held 45 unseen entries from the NovoBanca runs of 2026-11-05..07; 25 were
`unclassified` - provider text no rule matched, classified dead by default and kept as
evidence, which is what findings are for. Three shapes, each one model on a working wallet:
kilo's gateway models wanting a Kilo sign-in ("You need to sign in to use this model"), an
endpoint the account's OpenRouter guardrail excludes ("0 endpoints out of 1 requested are
available matching your guardrail restrictions"), and paid models met with a free key ("Add
credits to continue, or switch to a free model", "This request requires more credits").
classify.sh now names them: `dead`, model-scope, in the model-scope block ahead of the
wallet rules - read as a credit or sign-in fault they would cool a working wallet over one
model it was never going to get. Two more were a gateway's own 500 ("Unexpected server
error", `UnknownError`) and "Provider finish_reason: error": transient, now
`provider_error` (a short park, not 72h). Six self-test cases carry the real messages, and
`test/test_classify.sh` runs the self-test as a suite, so CI fails on a taxonomy regression
(`fa doctor` ran it already, but only for whoever reads doctor's output). The other
findings are facts about those runs, not the tool: 14 `protected_edit` (workers writing
tests they were told not to - put back, as designed), 7 `all_lanes_failed` (a parser task
every lane failed), the rest notes; one note reported a successful run ending rc=141 when
more than 12 findings were printed through `head`, and the code now prints them with
`findings_brief`, which does not pipe. None acked: they are the user's to review. Item 15
above holds the durable fix this points at.

## Fix: every registry write takes the registry lock (2026-11-11)

Item 6's second half. `run.sh` records outcomes through `registry_txn`, a read-modify-write
under `$STATE/.registry.lock`; `discover`, `record_probe` and `quota` wrote the registry
without it, as `jq ... > tmp && mv`. A refresh (the daily cron, or `fa probe`) racing a
build could read the registry, let the build record a cooldown or a success, and then
write over it with what it had read. `discover` now holds the lock from its read of the old
registry (`--slurpfile prev`) to its `mv` - the slow part, asking every harness for its
models, stays outside - and `record_probe` and `quota` go through `registry_txn`.
`test_discover.sh` holds the lock for four seconds and checks that discover's and probe's
writes land only after it is released; without the lock they land in under two. The
hourly-refresh half of item 6 is still a schedule decision for the user.

## Feature: a probe keeps what the provider said; `opt_in_required` (2026-11-16)

The opencode wallet probed dead for ten days - three models, four seconds each, `fa lanes
-v` saying `unresponsive` - and the reason was only to be had by running the CLI by hand:
"Free models may train on request data. Turn on 'Allow free endpoints that train on
request data' at <console url> to use them." The user had turned that setting off for
privacy, on every account, not knowing it conditioned the free models, and found the
message the same way. The probe had that line and kept only the state it classified it
into. Now `probe_one` returns the provider's own line beside the state (`error_excerpt`,
classify.sh: the first line naming an error, else the first with text; colour codes
stripped, whitespace collapsed, 300 characters; passed through findings.sh's `redact`
before anything is written, since a provider can echo a key). `fa probe` prints it under
the model (`says: ...`), `record_probe` keeps it with the model's probe result and, for a
wallet fault, with the wallet (`health.reason`); `mark_unresponsive` keeps the last model's
words and drops an old line when there are none; `fa lanes -v` and `fa doctor` repeat it;
run.sh's `record()` keeps it the same way for a wallet fault met mid-build. An answer
drops it.

The taxonomy names the message: `opt_in_required`, a wallet fault (`is_bucket_fault`),
since every free model on the wallet is refused the same way - so run.sh skips the
wallet's other models for the run and scores nobody - held by state until a probe
answers (`wallet_answered_pred`, common.sh, the one definition `fa lanes` and dispatch
share) and never by a timer (`cooldown_for` gives it none): a setting nobody has turned on
does not wear off. The rule sits ahead of the model-scope block; OpenRouter's "No
endpoints found matching your data policy" is the same fault. The probe walks past it
where it stops early on a credit or auth fault: the refusal spends nothing, and a free
model the setting does not cover, if the wallet has one, proves the wallet. Doctor and
`lanes -v` say what kind of fault it is and quote the line, the exclusion trace names it,
and `prompts/coordinator.md` has the coordinator pass it on without advising either way:
turning the setting on means the user's prompts may be used for training, which is
theirs to decide.

Tests: `test_probe_reason.sh` (the line printed and kept, colour codes stripped; both
models asked; a model the setting does not cover restores the wallet; not a lane, with
lanes -v, doctor and the exclusion trace saying why; the breaker trips to no timer, and one
answer restores it; met mid-run it is the wallet's fault, skipped and unscored; an
unresponsive wallet keeps the last model's words; all timeouts leave none and clear an old
one; a key echoed back is redacted), and the self-test's two real messages and four
excerpt cases, run by `test_classify.sh`. Each of eleven mutations - the probe stopping
early, the strip, the shared predicate, the attribution, the cooldown, doctor's branch,
the redaction, a stale line kept, the run or the probe not keeping the line for the
wallet, lanes -v not repeating it - fails only its own assertions.

## Findings: the 45 from the NovoBanca runs, marked seen (2026-11-16)

The entry of 2026-11-11 above left the 45 findings unacked for the user to review. On
2026-11-16 the user asked how to manage everything waiting on them, and reading the 45
again showed none needs a person: 25 `unclassified` have had a rule and a self-test case
each since 2026-11-11; two more are an agent's file-read trace with no error text after
it (nothing to name: the default `dead` is right); 14 `protected_edit` were put back by
the tool as designed; the 7 `all_lanes_failed` tasks and the `unverified_repeat` /
`repeated_retries` pair (legal-override-tests) were all finished since, every file they
name existing in the project; and the three notes are closed (rc=141: `findings_brief`;
hermes escaping `no_new_privs` through its gateway: `docs/SETUP.md`; a job's pane not
live: the 2026-11-05 entry). Marked seen with `fa findings --ack` - nothing is deleted,
`fa findings` still lists them - so doctor stops counting them. From here findings are the
maintainer's to triage into rules, backlog items or notes, and to ack; the user hears of
one only when it changes something they decide.

## Feature: setup.sh installs the agent CLIs, and the second run builds the lanes (2026-11-17)

The user asked what `setup.sh` would do on a new VPS with nothing on it but `gh`.
Reading it: the system tools get installed (apt), `.orch/` gets created, and then
every agent install ends in "install manually", because each adapter's install
function guessed a package name for npm, pip3 or cargo - none of which a bare
machine has, and none of which put any of the seven agents on this machine (all
seven came from their vendors' install scripts, into `~/.opencode/bin`,
`~/.kilo/bin` and `~/.local/bin`); bootstrap dies in discovery with "no agent CLI
found on PATH"; and the script prints "Ready." regardless. `docs/SETUP.md` also
still called the repo private and had it cloned under `~/.local/share`, where
setup would take `~/.local/share` for the project. The user asked for setup to
install everything it needs, with a second run - after the logins and keys that
only a person can do - building the lanes from what it finds.

Now each adapter names its vendor's install script and where that script puts
the binary (`FA_<agent>_INSTALL_URL`, `_INSTALL_SHELL` for pi's `sh` script,
`_BIN_DIR`), and `bin/lib/install.sh` (sourced by setup.sh, like keys.sh) runs
the one line the vendor's page gives, `curl -fsSL <url> | bash`, for each agent
not found - after a question per agent, or without one under `FA_AUTO_INSTALL=1`;
with no terminal a question reads as no, and the line a person would be asked
about is printed before it, since bash shows a `read -p` prompt only on a
terminal. All seven URLs were fetched and read on 2026-11-17: each serves a
script and each script's install directory is the one the binary is in here
(opencode `~/.opencode/bin`, kilo `~/.kilo/bin`, the rest `~/.local/bin`; pi's is
a `/bin/sh` script with a managed install under `~/.pi/agent`). What is
installed goes on PATH for the rest of the run - the installers edit profiles
for later shells, the running one has read its profile already - so the
credential checks, the bootstrap and the cron's saved PATH see it; and before
anything is installed, every adapter's directory that exists is put on PATH the
same way, or a second run in the same shell would report the CLIs the first run
installed as missing and offer them again. An installer that fails, or exits 0
having installed nothing, is said so, and the agent counted as not installed.
`git` joined the system dependencies: orch builds in worktrees and commits.

The verdict is the lane count, not the end of the script. "Ready." with the
agents to start only when `fa lanes` is at least one (exit 0); otherwise "Not
ready yet: no lane can take work" (exit 1), with what is not installed, whether
there is a registry, and - in both cases - every installed agent that has no
account behind it with the step that gives it one (`credential_summary`,
keys.sh: each adapter's login hint; opencode, kilo and pi gained one, pointing at
`keys.env`), the agents whose only wallet is an anonymous gateway (opencode's
zen models, kilo's own gateway) listed as such, since an account there is
another wallet. The anonymous gateways mean a first run can already be Ready;
the second run is then for more lanes. A registry that has gone stale - a key
pasted, a login done, a CLI installed since - is refreshed by setup itself,
where it used to print "run: fa refresh" and end Ready without the new lane:
that is exactly the second run on a new machine, the one meant to build the
lanes. The export line for the shell setup ran from is printed when something
was installed. `docs/SETUP.md` section 0 now says the repo is public and has it
cloned into the project (or given the project's path), and section 1 carries
the seven install lines and where each lands.

Tests: `test_setup_install.sh`, on a bare PATH with the stub curl playing the
installers from a table read off the adapters (every URL, landing directory and
shell; pi's script under sh; an installer that fails or leaves nothing; nothing
installed when no question is answered), the first run ending Not ready with
every agent's step when the anonymous gateways refuse, and Ready when they
answer, with the PATH line and the cron's saved PATH; the second run installing
nothing, finding the CLIs off PATH, refreshing the stale registry and ending
Ready with the account's wallet and no key in the registry; `git` as a
dependency; the docs carrying the seven lines. `test_bootstrap.sh` asserts the
verdict with no registry (1, Not ready) and with a lane (0, Ready);
`test_adapters.sh`'s dependency list includes git. The big-haystack form
`assert_contains "$(cat file)"` ends in a broken pipe under pipefail when the
match is early and the rest of the file exceeds the pipe, so the docs checks
grep the files. Each of twelve mutations - no PATH extension before or after an
install, no refresh on stale, Ready regardless of lanes, git dropped, a failed
or empty install counted as installed, curl without -f, a Tier B anonymous row
read as a wallet, pi's shell, the not-installed and the credential lists left
out of the verdict - fails only its own assertions.

## Feature: setup offers herdr, as optional (2026-11-17)

The user asked whether herdr is part of the installation. It was not, and fa does
not need it: the integration in `bin/lib/herdr.sh` switches on only inside a herdr
session with the CLI on PATH, and jobs run the same without it, with no tabs. They
asked for it to be offered. Now `bin/lib/herdr.sh` says where herdr comes from
(`FA_OPTIONAL_TOOLS=(herdr)`, with the vendor's script
`curl -fsSL https://herdr.dev/install.sh | sh`, a `/bin/sh` script read on
2026-11-17 that puts the binary in `~/.local/bin` - what put herdr 0.9.5 on this
machine), `install_optional_tools` (install.sh) offers it after the agents through
the same path, and `fa doctor` has an "optional" section that notes it as present
with its version, or absent with the line that installs it - a note, never a
failure. `FA_AUTO_INSTALL=1` installs what fa needs and leaves herdr out unless
`FA_INSTALL_HERDR=1` is set as well, since a terminal workspace is a preference and
nothing here installs one unasked; it is never counted as a lane, so never in the
verdict's "not installed" list. Tests in `test_setup_install.sh`: the fields; the
offer and the flag's name under auto-install, nothing landing, doctor's absent
line; installed with both flags, under sh, doctor's ok line; offered and skipped
with no answer, and still offered on a second run. Three mutations - auto-install
installing it without the flag, doctor's loop emptied, setup never offering it -
each fail only their own assertions.

## Feature: a task names what its worker reads first - `read` (2026-12-24)

The coordinator prompt said "A worker receives a string, not a repository. It
cannot read the rest of the project", and told the coordinator to quote the code
a worker needs into its spec. That was true of the proof builds, which started
from empty directories, and false on every existing codebase: a worker runs in
the project itself, or in a worktree of it, and opens files on its own - the
findings from the first real runs show one reading the module and the test it
was about to change before it was told anything about them. The false premise
was the expensive part: a spec that has to carry the code costs the coordinator
about what writing the code costs, so the prompt's own rule ("if writing the spec
would take about as long as doing the work, do the work") kept every
context-heavy task off the lanes.

Now a task can say `"read": ["docs/spec.md", "src/util.js"]`. `build_prompt`
(orch.sh) puts the list before the task text - read these first, yourself, they
are in your working directory and the task builds on them without repeating them
- and quotes nothing. `read_problems` (common.sh, one definition for both
callers) holds each path to being there when the task starts: inside the project
(not absolute, not `..`, not `~`), and either present where the workers start or
in `files` of a task it depends on, directly or through another (a folder counts
when such a task writes inside it); `read` itself must be a list of non-empty
strings. A path that is neither is a spec error, so `orch.sh run` refuses before
any agent starts (exit 3, every bad path named, a dry run too),
`fa dispatch --detach` refuses in the foreground before a job exists, and
`plan.sh` rejects such a graph and lets the next candidate try, like a boundary
violation. The planner's prompt now says a worker can open any file in the
project and what `read` is for. The coordinator prompt's "Working in an existing
codebase" is rewritten around "point, do not paste", including which copy a
worker sees (in place: the tree as it is; in a worktree: the last commit plus
what the run landed).

Not done: `read` files are not made read-only. Reading is not a promise not to
change; a task that must also edit one declares it in `files`, and an edit to
one it did not declare is already reported (and, in a worktree, dropped) as an
undeclared change.

Tests: `test_read_first.sh`, 54 assertions, and a `STUB_PROMPT_DIR` in the
opencode/kilo/hermes stub (still one file, byte-identical in three places) that
keeps each call's prompt. Ten mutations - the list never added to the prompt,
every path treated as written, only direct dependencies counted, folders not
counted, the inside-the-project rule dropped, the type check dropped, the
orch/dispatch/plan checks each removed, the planner's wording changed - each
fail their own assertions.

## Feature: a lost lane is said, not just recorded (2026-12-24)

What the machine this tool runs on showed: both kilo wallets failed their sign-in
on every nightly refresh from 2026-11-26 ("Your authentication token is invalid.
Please sign in again."), and the hermes/nous wallet stopped being discovered
after 2026-12-03. Nothing said so. The refresh ended rc=0 every night, doctor said
READY with "6 healthy lanes" - and three of the six were metered allowances.

- **`health.since`.** Every write of a wallet's health (`record_probe`,
  `mark_unresponsive`, run.sh's breaker) goes through `with_since($was)`, one jq
  definition in `REGISTRY_JQ_DEFS` that `registry_txn` prepends: a changed state
  gets the moment, a repeated one keeps its first date.
- **`gone`.** discover keeps a wallet that disappears under `.gone` with its
  provider, agents, the day it went and whether the credential is still found
  (`found`: present but reaches no free model; `missing`). It is dropped when the
  wallet comes back, or `FA_GONE_DAYS` (14) after it went.
- **`buckets.sh lanes --trouble` / `--report`.** One predicate (`live_pred`)
  decides what is a lane. `--trouble` is one line per wallet that needs a person
  (auth_error, no_credits, unresponsive, opt_in_required, gone), with the date,
  the provider's words and the fix; `--report` is the TSV for scripts.
- **doctor** prints the split ("N healthy lane(s) (F free, M metered)", also on a
  stale or aged registry), `WARN` when no free lane works, and the `--trouble`
  lines as `LOST`, replacing the old unresponsive/opt-in note loop.
- **refresh** prints the split and the same lines as `[fa] LOST ...`, so
  refresh.log - the scheduled run's only reader - has them.
- **`fa jobs --news`** compares `--trouble` with what it last told this project
  (kept under `$STATE_DIR/news/`, so nothing is written into a project) and says
  `lane out:` once, again if the state changes, and `lane back:` once.
- **A died job's clock** stops at its log's last write. `fa jobs` had shown one
  killed job as running for 67806 minutes.
- The stubs gain an `authfail` mode with kilo's real message, and the taxonomy
  self-test has that message as `auth_error`.

`test_loud_lanes.sh` (39 assertions) and new sections in test_discover.sh (gone)
and test_bootstrap.sh (the refresh log). Mutations, each caught: the trouble
states narrowed, `since` refreshed on a repeat, `since` never set, the breaker's
`since` dropped, news repeating itself, `lane back` silenced, metered counted as
free, the no-free warning dropped, the died-job clock reverted, the trouble
filter emptied, a gone wallet's date reset, gone never expiring.

## Feature: a run builds in its own copy, and lands (2026-12-24)

Outside push mode a run worked in the directory the coordinator was in:
workers wrote beside its uncommitted changes, saw them, and pool merges
committed onto its branch while it was on it. So the coordinator could not
keep working while a job ran - the point of detaching one - and what a worker
saw depended on what happened to be uncommitted.

- **run_setup** (was push_setup, now for every mode): in a git project with a
  commit, at the top of its repository, and without `FA_IN_PLACE=1`, a run
  builds on `fa/<time>` in `.orch/worktrees/run` from HEAD. The worktree is
  reused - reset, cleaned (`-fd` with a setup), a new branch - and its setup
  runs once per setup line (`.run.setup` marker). `PUSH_BRANCH/BASE/FROM` are
  `RUN_*`; the branch event records its mode. Otherwise: in place, said.
- **land_run** at the end (not push mode): fast-forward when the base has not
  moved; else `git merge-tree --write-tree` first and a `--no-ff` merge
  `fa: land <branch>` under the project's identity only when it is clean.
  Skipped - work left on its branch, journaled `land_skipped`, exit 1, with
  `git merge <branch>` - when the check failed (or, on a resume that checked
  nothing, last failed), the base was a detached HEAD, the directory is on
  another branch, a merge/rebase/cherry-pick is in progress, or git refuses
  over an uncommitted change. Landed: journaled, the worktree detached, the
  branch deleted. Under `.land.lock`. A resume continues an unlanded branch; a
  new plan says the old one never landed.
- An undeclared change on the run's branch is saved as a patch and **put
  back** (`revert_paths`), except a file another task of the plan declares.
- **dirty_note**: the run says how many uncommitted changes you have, that the
  workers do not see them, and names any a task writes or reads.
- **read_problems** takes `git:<repo>` (checks `HEAD:path`) and your working
  copy, to say "in your working directory but not committed". orch.sh checks
  the run's worktree; `fa dispatch --detach` and `fa plan` check HEAD.
  `in_place_reason` moved to common.sh for all three.
- **`fa run`** (no `-w`, no `--dry-run`) goes through `orch.sh solo`: a slot
  `.orch/worktrees/solo-N` (flock, up to `FA_SOLO_SLOTS`=8) detached at HEAD,
  run.sh there with stderr tee'd, then everything it changed (but `.orch/`) as
  one commit `fa: <prompt's first line>` with the worker's Assisted-by, landed
  the same way, outside any plan's journal. A failed run lands nothing and is
  kept as `.orch/results/run-<stamp>.patch`.
- `fa status` says `landed  N commit(s) on <base> (<how>)` or `NOT LANDED`
  with the reason; push mode's lines are unchanged.

The cost: a worktree has only what git carries. `node_modules`, `.venv` and
an ignored `.env` must come from `setup:` (`ln -sf ../../../.env .env`), and a
run's project check needs that setup where it used to find the coordinator's.

`test_land.sh` (85 assertions); test_project_check, test_readonly,
test_worktree_merge and test_worktree_pool now expect the run's branch.
Fourteen mutations, each caught: no run setup, no merge-tree gate, a switched
branch ignored, a failed check ignored, revert never run, no worktree reuse,
the named-file note gone, the branch never deleted, a failed `fa run` landed,
`fa run` in place, the uncommitted hint gone, the new-plan note gone,
`fa dispatch` checking the working copy, another task's file reverted.

## Feature: each run leaves a review - `fa review` (2026-12-24)

Reviewing a job meant `fa status` for the tasks, then finding each task's
commit by hand in `git log`, and nothing said which diff to read. Now:

- run_task's commits record their sha under the merge lock
  (`.orch/results/<id>.sha`, also `sha=` on the `done` event) - after the
  lock, HEAD may already be another task's.
- `write_review`, at the end of every run (after landing or the push), writes
  `.orch/results/_review.txt`: the branch, the commit count and shortstat,
  `git diff FROM..TIP`, landed / NOT LANDED with the reason and `git merge`,
  the project check, and per task: done (verified or not, agent:model,
  attempts - a start with no lane does not count), its commit with
  `git show`, `--stat`, what was dropped or put back; FAILED with why (its
  check, unverified files, did not parse, the agent's exit) and its .err;
  skipped; waiting on you and for what; not run yet. In place it says the
  work is uncommitted. It ends by saying it is not the review.
- `fa review` (orch.sh review) prints it. The run's last line points to it.
- `fa run` ends with `review: <sha> <shortstat>, landed on <base> - git show
  <sha>` and its files.
- `fa jobs --news` tells a dispatch's reviewer `fa review`, a `fa run` job's
  its log. The coordinator prompt's check-in step starts from `fa review`.

`test_review.sh` (24 assertions). Mutations, each caught: the sha not
journaled, the sha not captured, no review written, the dropped-files line
gone, attempts always 1, `fa run`'s review lines gone, `--news` not pointing
at `fa review`.
- `orch.sh init`'s config template now says what strict mode does since the
  run builds on its own branch, that `verify:` runs on what will land, and how
  `setup:` can link an ignored `.env` (`ln -sf ../../../.env .env`).

## Feature: workers share context through the coordinator - the decision log and questions (2026-12-25)

Asked whether every lane could talk to every other, as a swarm with one
context. Not built that way, on purpose: these CLIs are one-shot and cannot
listen mid-run, one confident wrong message would reach every worker that read
it, broadcasting costs every worker's rate limit, and nobody would decide. The
context travels through the coordinator instead, in two directions:

- **The decision log** (`.orch/decisions.md`, or `decisions:` in config.yaml):
  `run.sh --decisions FILE` pastes it ahead of the task in every prompt - each
  attempt and each fix round. orch.sh passes it to every task, `fa run` to its
  worker, plan.sh to the planner. Read from the project, not the run's copy, so
  an uncommitted line reaches the next task even mid-run. Pasted rather than
  named in `read`: it is short and binding, and the worker's copy may be older.
  The run log names it and warns past ~1500 tokens.
- **Questions** (`run.sh --ask`; `ask: no` in config.yaml turns it off): the
  worker is told it may stop instead of guessing, ending its reply with a
  `---QUESTION---` line and its question. `question_of` (common.sh) takes what
  follows the last such line up to a handoff; "None." after the work is not a
  question, and no line of the instruction starts with the marker, so an echoed
  prompt is not one either. run.sh exits 7 with the question in RUN-META: no
  gates, nothing recorded against the model or wallet. orch.sh journals
  `asked`, keeps what it changed as `<id>.asked.patch` and puts it back on the
  run's branch (`REVERT_FOR` lets revert_paths take the task's own files), and
  the task waits with its dependents (`task_waiting`, used by `is_halted`). No
  retry is spent. `fa answer <task> "<answer>" [--all]` (refused inside a
  worker, for an unknown task, or one with no question waiting) journals
  `answered`; build_prompt gives the next attempt every Q and A. A run still
  going picks it up; otherwise `fa resume`. `--all` appends the answer to the
  decision log, creating it with a header. `fa status` (`ASKED`, `answered`),
  `fa review`, the end-of-run report and `fa jobs --news` show it. `fa run`
  exits 7, lands nothing and keeps the change as a patch.

`test_questions.sh` (68 assertions). Twenty-two mutations, each caught: detection
off, decisions missing from the first call / the fix round / the planner, the
"None." guard, the marker anywhere on a line, questions not halting, no Q and A
in the next prompt, nothing put back, the task's own files not put back,
`--all` not writing, no `--ask`, `ask: no` ignored, a worker allowed to answer,
`fa run` landing past a question, `--news` silent, `ASKED` missing from status,
a question recorded as a failure, the answer not journaled, the scheduler
treating 7 as a failure, and the decisions block run into the task with no
blank line - in the first call and in the fix round (a `$(...)` strips the
trailing newlines; it is joined through a variable now). Multi-line checks use
a local `has`: assert_contains greps, and grep reads a needle with newlines as
one pattern per line, any of which matches.

A flake seen only with five mutated suites in parallel: the planner check
sometimes found only another step's prompt. Not reproduced serially or with
five clean suites; each step that reads prompts now has its own folder.

## Docs: everything a user reads, brought up to #16-#20 (2026-12-25)

The features of the last two days had been documented where they were built,
not where a user meets them. One pass over every document a user or a
coordinator reads:

- **AGENTS.md**: a worker is told about the decision log and how to ask; Phase 1
  no longer says the worker never sees the repo (it works in a copy of the last
  commit: name its files in `read`, put what holds for every task in the
  log); Phase 2 has `fa review` and `fa answer`, and a detached run works in its
  own copy; Phase 3 starts from `fa review`; project modes say strict lands, with
  `setup:`, `decisions:` and `ask:`; "Parallel isolation" became "Isolation".
- **WALKTHROUGH.md**: the cast's workers ask instead of guessing; Chapter 5
  writes a decision log; the task graph uses `read`; the dispatch shows the run's
  branch and the log's size; Chapter 8 has the ui worker ask about expired links
  and Chapter 9 answer it (`fa answer --all`, then a second job for ui) and start
  from `fa review` and the landing; the cli task declares `package.json`, which
  Chapter 12's dependency needed all along (an undeclared one would have been
  dropped); appendices A and D list what is new.
- **Both READMEs**: "Hold context" no longer contradicts "Point, don't paste";
  workers no longer "can't ask questions"; the project check runs before a run
  lands; four rows in the features table (`read`, the decision log, questions,
  `fa review`) and one for landing; `decisions.md` in the state table; two
  pitfalls (commit what a worker must see, stay on the run's branch). The
  Spanish pitfall list had lost a bullet. `learnings.md` was listed as
  gitignored; it is not.
- **Both skill cards**: the commands, a run's own branch, questions, and the
  exit codes (`run.sh` 1, 6 and 7; `orch.sh` 0 with tasks waiting). The
  free-agents card's install pointed at `workflow-kit/install.sh`, which no
  longer exists.
- **PARADIGMS.md**: every run is in a worktree, not only parallel tasks, and a
  new paradigm, shared context through one brain, with why the swarm was not
  built and how the log and questions avoid being a worker-to-worker channel.
- **coordinator.md**: a worker's question costs a round trip, not "it cannot
  ask"; after an answer, a finished run continues with `fa dispatch --detach`.
- **orch.sh** comments only: its exit codes (a task waiting is not a failure, a
  run that did not land is), and `decisions.md` among what is committed.

ALIGNMENT.md was left as it is: it is the design history up to 2026-08-30, and
this file is where the current state lives.

## Feature: a question shows as blocked, and requirements travel verbatim (2026-12-26)

Two ideas taken from reading the Gentleman-Programming repositories, one of them
because it exposed a bug of #20:

- **herdr's `blocked` state for a question** (gentle-agent-state uses working /
  blocked / idle for the same thing). #20 taught workers to ask, but herdr was
  never told: `herdr_task_ended 7` fell through to `FAILED rc=7`, a detached `fa
  run` whose worker asked was `FAILED rc=7` in `fa jobs` and in herdr, and a
  dispatch that ended with questions waiting said "done" with the done sound -
  each while the work waited on the user. Now a task that asked reports
  `--state blocked` ("asked a question - waiting on you"); a job whose worker
  asked ends `ASKED - waiting on your answer`, and a plan that left questions
  ends `done - N question(s) waiting on you`, both blocked and with the
  attention sound. `job_state` has `asked` (rc 7), `job_label` prints `ASKED`,
  `--news` and `--clean` treat it as ended, and `job_waiting` reads the count -
  1 for rc 7, else the "N question(s) waiting on you" line orch.sh logs.
  `herdr_view_idle` became `herdr_view_ended`, taking the state.
- **Requirements travel verbatim** (gentle-shell#1718: a 73-line paraphrased
  spec left 13 of 26 hidden checks failing; handing it over by reference fixed
  it). The coordinator prompt, AGENTS.md Phase 1, the skill card and the
  planner prompt now say: the user's exact strings, messages, formats and
  examples go word for word and in their own language into a committed file
  named in `read`, never reworded, shortened or translated into a prompt. A
  translation matters here as much as a paraphrase: it changes text a user
  will see. Both READMEs have it as a principle next to "Point, don't paste".

The opencode/kilo/hermes stub has an `ask` mode. `test_herdr.sh` (72) covers the
task's state for every rc, a detached run that asked end to end (blocked, the
request sound, never FAILED, `ASKED` in `fa jobs` and `--news`, removed by
`--clean`), a dispatch that left one, and `job_waiting`; `test_read_first.sh`
and `test_bootstrap.sh` pin the rule in the planner and coordinator prompts.
Ten mutations, each caught: rc 7 not blocked in a task, a job that asked shown
FAILED, a plan's waiting count dropped, `asked` missing from `job_state`, the
count not passed, `--news` or `--clean` skipping `asked`, `job_waiting`
ignoring rc 7, the planner rule cut, and `ASKED` missing from `job_label`.

## Feature: the real CLIs against a scripted model, and what they showed (2026-12-26)

The third idea from the Gentleman-Programming repositories (gentle-ai's E2E runs
a real runtime against a scripted model). The offline suite stubs every CLI, so
it proves fa and nothing about the CLIs; pi 1.4.0's flag broke every real task
while it stayed green. `test/e2e/real_clis.sh` runs the real opencode, kilo and
pi through `run.sh` and `orch.sh`, with only the model replaced:
`test/e2e/model_fixture.py`, the OpenAI chat protocol on 127.0.0.1, answering
by markers in the task. Each CLI gets a throwaway HOME whose only provider is
the fixture, with its hosted provider off and every other connection sent to a
closed port; `NETCHECK_URL` points fa's network check at the fixture. 57
assertions, about three minutes. Not in `run_all.sh`; CI runs it
(`.github/workflows/real-clis.yml`) when `bin/` or `test/e2e/` changes, at each
adapter's `FA_<agent>_VERIFIED_VERSION`, or by hand with `latest` before a pin
is raised. hermes is left out: its `HERMES_HOME` is also its runtime, so a
throwaway one reinstalls it from the network, and the real one is the user's
Hermes, gateway included.

Its first runs found four things, all fixed:

- **opencode and kilo changed every prompt.** `run` quotes an argument that
  holds a space and escapes its quotes: the model read `"...say \"sí\"..."`.
  Exact strings - what #22 makes travel verbatim - reached the model altered.
  Both adapters now pipe the prompt on stdin, which arrives byte for byte (and
  has no 128 KiB per-argument limit). The shared stub and the nine test fakes
  that read their arguments take a piped prompt as one.
- **A colour code was read as a retry window.** `retry_after_secs` took the
  first `<n>m` in the output, and opencode and kilo colour theirs even with no
  terminal. An error that opens in red - opencode's for a model it does not
  know, `\e[91m\e[1mError:` - rested the model 91 minutes in place of fa's
  window, every time: a provider blip (10 minutes) waited nine times too long,
  and a vanished model never backed off toward 72 hours. A leading reset,
  `\e[0m`, read as 0 and was ignored, which is why a 429 never showed it.
  `strip_ansi` (classify.sh) now runs before classify_ex and retry_after_secs
  read anything, and error_excerpt uses it instead of its own copy.
- **The harness's guard broke kilo.** It exports every adapter path variable
  as `/nonexistent`, and kilo reads `KILO_DB` itself as its database. fa never
  exports it, so only tests were affected; the e2e suite unsets these for the
  CLI.
- **kilo 7.6.2, the pinned version, never gave up on a 429.** Locally (7.8.18)
  everything passed; CI, at the pins, did not: 7.6.2 retried for as long as it
  was let - 334 requests in 40 s with `Retry-After: 0`, and still retrying after
  150 s with no header - so fa saw a timeout, not the rate limit, the wallet
  stayed in and each of its models would hang for the attempt timeout. 7.8.18
  retries five times and prints the provider's words (13 s, or 84 s with no
  header). The pin is now 7.8.18 (it only feeds `fa doctor`'s "differs"), and
  the suite asserts a rate limit comes back from the CLI, not from fa's timeout.
  The fixture's `FX_429_BARE` is the 429 with no header. The storm also pushed
  the fixture past 999 requests, which the suite's three-digit file names
  could not count; it reads any length now.

Left as it is, on evidence: opencode prints only the provider's message for a
401, not the status, so a provider whose message lacks words like "invalid api
key" or "unauthorized" is read as `dead` (the model's fault) rather than
`auth_error` (the wallet's). OpenRouter's wording for a missing or unknown key
would be one. fa's own state on this machine has never met it, so classify is
unchanged; the fixture's 401 says "Invalid API Key".

Mutations, each caught by the e2e suite: the prompt as an argument for opencode,
the same for kilo, `strip_ansi` removed from retry_after_secs (5460s, not fa's
600s), and kilo 7.6.2 on PATH (the rate limit came back from fa's timeout,
180s). The classify self-test has the red-first line and a coloured window
that must still count.

## Pins brought up to what runs, and cursor became Grok (2026-12-29)

The user signed in every agent that had been logged off and updated the CLIs.
`fa refresh` then built 8 lanes (5 free, 3 metered; doctor had counted 6
before it): kilo:anon answers again, and only opencode's own copy of the kilo
key (`kilo:88df938a80b8`) is still refused - a separate credential from the
kilo CLI's, signed in through `opencode auth login`.

Pins raised to the versions installed, each verified the way SETUP.md asks:
opencode 1.19.5 and pi 1.12.0 by `test/e2e/real_clis.sh` (57/57) and a probe;
hermes 1.1.2 (flags `-z`, `-m`, `--provider`, `--in`, `--yolo` all still there),
agy 1.6.5 and copilot 1.0.129 by a probe through their own invoke. The copilot,
agy and pi stubs report the new versions.

**cursor is out.** At 16:40:32 UTC, while that refresh ran, `cursor-agent`
2026.11.30 switched itself to the Grok CLI (`grok 2.0.31 ... [unified]`,
recorded in ~/.cursor/grok-switch.json, its home in ~/.grok). The registry
still holds the cursor account, probed ok; `cursor-agent status` now says "Not
logged in", so doctor calls the registry stale (`cursor:anon` is new to it).
The new CLI's help no longer lists `-f`, which cursor_invoke passes, `-p` is
now `--single`, and its sign-in is "Sign in to Grok". Its pin stays at
2026.09.18 so doctor keeps saying `differs`. Verifying the adapter against it
needs a sign-in and a real metered call: the user's decision.
