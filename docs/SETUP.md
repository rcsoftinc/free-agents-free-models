# Setting up a new machine

The repo reproduces the **tool**. It cannot reproduce your **credentials** — those
are secrets and live in each agent's own config. This is the manual part, and it is
the part that is easy to get wrong, so it is written down exactly.

Everything here was established by inspecting a working machine, not from vendor
docs. Each agent stores credentials somewhere different, and none of them documents
it clearly.

## 0. Tool

The repo is public. Clone it INTO the project it will work on, as
`.free-agents/`, and run its setup from there: setup treats the directory above
the clone as the project (it creates `.orch/` there and links the skills
there), so a clone kept elsewhere needs the project's path as an argument.

```sh
cd myproject
git clone https://github.com/rcsoftinc/free-agents-free-models .free-agents
.free-agents/setup.sh            # or: /path/to/clone/setup.sh /path/to/myproject
```

On a new machine, setup takes two runs. The first installs the system tools and
the agent CLIs (section 1) and ends `Not ready yet`, with the list of agents
that have no account behind them and the step that gives each one an account.
You log in or paste keys (section 2). The second run finds them and builds the
lanes, and ends `Ready.` It exits 0 only when a lane can take work (1 when none
can, 3 when a system tool is missing).

## 1. Agent CLIs

Install whichever you want. **Each additional agent is only worth installing if you
give it a DIFFERENT credential** — the same key in two agents is one lane, not two.

`setup.sh` installs each one you do not have, with the vendor's own install
script: the same line the vendor's page gives, run as `curl -fsSL <url> | bash`
(`bin/lib/install.sh`; each adapter names its URL and where the script puts the
binary). Verified on a real machine on 2026-11-17: every URL served a script,
and every script's install directory was where that binary actually was.

| Agent | Installed with | Lands in |
|---|---|---|
| opencode | `curl -fsSL https://opencode.ai/install \| bash` | `~/.opencode/bin` |
| kilo | `curl -fsSL https://kilo.ai/cli/install \| bash` | `~/.kilo/bin` |
| hermes | `curl -fsSL https://hermes-agent.nousresearch.com/install.sh \| bash` | `~/.local/bin` (a wrapper; the install itself under `~/.hermes`) |
| copilot | `curl -fsSL https://gh.io/copilot-install \| bash` | `~/.local/bin` |
| cursor | `curl -fsSL https://cursor.com/install \| bash` | `~/.local/bin` (`cursor-agent`; the versions under `~/.local/share/cursor-agent`) |
| agy | `curl -fsSL https://antigravity.google/cli/install.sh \| bash` | `~/.local/bin` |
| pi | `curl -fsSL https://pi.dev/install.sh \| sh` | `~/.local/bin` (a symlink; the managed install under `~/.pi/agent`, with its own Node) |

What is installed goes on PATH for the rest of that setup run and, through the
profile lines the installers add (and Ubuntu's own `~/.profile`, for
`~/.local/bin`), in every new shell; the shell setup ran from needs the
`export PATH=...` line setup prints at the end. `FA_AUTO_INSTALL=1` installs
without asking; with no terminal to ask on, a question reads as no, and the
verdict lists what was not installed.

**herdr** is offered the same way, as optional, with its vendor's line
(`curl -fsSL https://herdr.dev/install.sh | sh`, into `~/.local/bin`): inside it
every job gets a tab (see [Maintenance](#6-maintenance--when-and-how-to-update)),
and fa runs the same without it, so `FA_AUTO_INSTALL=1` leaves it out unless
`FA_INSTALL_HERDR=1` is set as well. It is never counted as a lane; `fa doctor`
notes whether it is there.

Known-good versions - each verified by a real probe through that adapter's own
invoke (the exact call real dispatch makes), and opencode, kilo and pi also by
`test/e2e/real_clis.sh`, the real CLI against a scripted model. The pins live in
each `bin/lib/adapters/<agent>.sh` as `FA_<agent>_VERIFIED_VERSION`:

| Agent | Verified | Metered | Why it matters |
|---|---|---|---|
| opencode | 1.19.5 (2026-12-29) | | `--dir` contains it; `run -m provider/model`; the prompt goes on stdin (as an argument it is quoted) |
| kilo | 7.8.18 (2026-12-26) | | `--dir` contains it; needs `--auto` to act unattended; the prompt goes on stdin (as an argument it is quoted). 7.6.2 retried a 429 until fa's timeout, so its rate limits were never seen |
| hermes | 1.1.2 (2026-12-29) | | `-z`/`-m` are TOP-LEVEL flags, not `chat` args; needs `--provider` for non-active providers |
| copilot | 1.0.129 (2026-12-29) | yes | allowance-based: auto-included once a token is detected, tried last; `FA_METERED=0/1` forces off/on |
| cursor | 2026.09.18 | yes | allowance-based: auto-included once a token is detected, tried last; `FA_METERED=0/1` forces off/on. **Out since 2026-12-29:** `cursor-agent` switched itself to the Grok CLI (2.0.31), whose help no longer lists `-f` and which needs its own sign-in; the adapter is not yet verified against it |
| agy | 1.6.5 (2026-12-29) | yes | allowance-based (weekly rate limits): auto-included once a token is detected, tried last; `FA_METERED=0/1` forces off/on. `--add-dir` contains it, `--print` makes it non-interactive, and a real task needs `--dangerously-skip-permissions`: headless, it otherwise denies any command outside `settings.json`'s allow-list and exits 0; it updates itself, so expect `differs` between re-verifications |
| pi | 1.12.0 (2026-12-29) | | has no `--add-dir`, so it is started in the workdir; `--print` makes it non-interactive |

`fa doctor` warns if a version differs. These CLIs have already changed invocation
shape once during this project (`hermes chat -m X -z P` was a usage error), and a
wrong call shape is indistinguishable from a dead model.

## 2. Credentials — where each agent actually keeps them

### opencode → `~/.local/share/opencode/auth.json`

```sh
opencode auth login          # interactive, per provider
```

Produces `{"<provider>": {"type":"api","key":"..."}}`. Providers seen here:
`opencode` (its own account), `openrouter`.

### kilo → two separate things

- **Native gateway**: needs nothing. `kilo.db`'s account tables are empty and it
  still works — the gateway serves this machine unauthenticated. That is a real,
  free wallet.
- **Extra providers**: `~/.config/kilo/kilo.jsonc`. For OpenRouter, add
  an OpenAI-compatible provider entry to `kilo.jsonc` with your key. See
  https://github.com/glenng/kilo for the format.

### hermes → two separate places

- **Nous (its own free tier)**: `hermes auth upgrade` → OAuth, stored in
  `~/.hermes/auth.json` under **`.providers.nous`** (a flat object, hermes's own
  "singleton provider state" - what `hermes auth status nous` actually checks),
  mirrored into `.credential_pool.nous` (an array) for hermes's internal
  pool-select mechanism; `fa` prefers the singleton whenever it holds a real
  `access_token`, falling back to the pool copy otherwise (see
  `bin/lib/adapters/hermes.sh`). (Older hermes versions used `hermes login`
  for this - removed upstream at some point after v0.20.5; a v0.21.3 install
  refuses it outright and points at `auth`/`setup` instead. `auth upgrade` is
  the direct replacement, confirmed against a real v0.21.3 install's own
  `--help`, 2026-09-27.) The access token **rotates hourly**, which is why
  bucket identity uses the JWT `sub` claim rather than the token. Its free
  tier publishes real limits (50 rpm / 2100 rph).
  - **Known hermes quirk, not an `fa` bug**: `hermes auth upgrade` can print
    `Already signed in.` even when `.providers.nous` has no token at all -
    confirmed on two separate machines, and confirmed against `hermes`'s own
    installed source (`hermes_cli/anon_auth.py`'s `is_guest_state()` checks
    only an `auth_method` field, never whether a usable token actually
    exists; a leftover provider "shell" config with no token and no
    `auth_method` key reads as "not a guest" and short-circuits the whole
    login flow). `hermes auth status nous` is the trustworthy check - if it
    says `logged out` right after `auth upgrade` claimed success, believe
    `status`, not `upgrade`.
    - **First-party fix, confirmed by hermes's own runtime**: starting plain
      `hermes` in this exact state prints its own diagnosis and remedy -
      `No access token found for Nous Portal login. Run 'hermes model' to
      re-authenticate.` `hermes model --help` confirms it carries its own
      Nous OAuth login flags (`--portal-url`, `--client-id`, `--scope`,
      `--no-browser`, ...), so it performs the login inline as part of
      picking a provider/model, bypassing the buggy `auth upgrade`
      precondition entirely. This is hermes telling you the fix itself, at
      the point of failure - more trustworthy than the alternative below.
      **Confirmed working end to end, 2026-09-27**: a real second machine
      ran `hermes model`, completed the browser OAuth, and its very next
      `setup.sh` run reported `hermes: already logged in` - the whole
      diagnosis, from "fa says no but hermes says yes" through to a real
      fix, closed the loop on a real account.
    - Alternative if that doesn't work: `hermes auth add nous --type oauth`,
      hermes's generic pooled-credential OAuth path (also bypasses the
      buggy precondition) - not itself tested, since `hermes model` worked.
- **Gateway keys**: `~/.hermes/.env`, e.g. `KILOCODE_API_KEY=...`. The matching
  `credential_pool` entry holds only a `base_url` and a pointer
  (`source: env:KILOCODE_API_KEY`) — not the secret.

## 2b. Automating what can be automated (`keys.env`, optional)

Everything in step 2 above can be done by hand, but three of the seven agents
— opencode, kilo, pi — need nothing but a raw API key dropped into a JSON
file, with no OAuth and no browser. `setup.sh` will do that part for you:

```sh
cp .free-agents/keys.env.example .free-agents/keys.env
# edit keys.env: paste a DIFFERENT OpenRouter key on each line you want to use
.free-agents/setup.sh
```

`setup.sh` reads `keys.env` (gitignored, never committed, chmod'd to `600`
after it's read) and writes each key straight into that agent's own config
file — `~/.local/share/opencode/auth.json`, `~/.config/kilo/kilo.jsonc`,
`~/.pi/agent/auth.json` — in the exact shape each one's own parser expects.
It never touches this tool's own registry, which still never stores a raw
key. If `keys.env` doesn't exist, this step is a silent no-op; nothing about
setup breaks if you never create it.

**Use a different key on every line you fill in.** The same OpenRouter key
pasted into two lines is not two lanes — it's one wallet racing itself for
the same rate limit, which is the exact thing this whole tool exists to
avoid. `setup.sh` warns if it catches a repeat, but can only compare what you
gave it.

The remaining four agents — copilot, cursor, agy, and hermes — need a real
account login, which nothing here can safely do on your behalf: consenting
to an OAuth flow is a decision only you should make. `setup.sh` instead
**detects** who is already logged in (by running each agent's own identity
check, the same one `fa discover` uses), offers to run the one command each
still-missing agent needs, one at a time, and — this is the part that used
to be silent — **prints a final summary of every account still not logged
in**, with the command for each, so nothing gets lost just because it needed
a human:

```
[fa] copilot: already logged in
[fa] cursor: not logged in - cursor-agent login   (unverified guess...)
[fa]   attempt that now? [y/N]
[fa] accounts not yet logged in (2):
[fa]   cursor - cursor-agent login   (unverified guess at the subcommand...)
[fa]   agy - agy login   (unverified guess at the subcommand...)
```

Two of those four commands are verified (`gh auth login` for copilot,
`hermes auth upgrade` for hermes — both documented above). The other two
(`cursor-agent login`, `agy login`) are educated guesses at the CLI's own
subcommand name, never confirmed against a real machine — the hint text says
so, and if the guess is wrong, running the agent's own binary once and
following its prompt works instead.

**If an attempt above actually succeeds, `setup.sh` refreshes the registry
right then** instead of leaving a working credential invisible until the
daily cron (`fa schedule`, installed by the first `fa bootstrap` on this
machine) gets to it or you remember to run `fa refresh` yourself. This is
the one deliberate exception to registry health being otherwise entirely
reactive (it self-corrects at the first real dispatch attempt, never
proactively re-checked — see `bin/lib/common.sh`'s own `registry_status()`
comment) — scoped to exactly the moment a login was just watched succeeding,
never anything broader. Skipped when there is no registry yet at all (the
next step bootstraps unconditionally regardless) or under `--no-bootstrap`.

## 3. Build the registry and verify

`.free-agents/setup.sh` does this for you on a machine with no registry — it runs
bootstrap rather than printing the command — and refreshes a registry that has
gone stale (a key added, a CLI installed) rather than telling you to. Run the
pieces by hand only if you want to see them individually:

```sh
fa discover      # enumerate models per credential actually held
fa probe         # prove each wallet answers
fa doctor        # dependencies, agents, taxonomy self-test, lanes
fa lanes -v
```

Later, when you add a key or install another agent:

```sh
fa refresh       # alias for bootstrap
```

`fa doctor` tells you when that is needed, so you do not have to track it. It
reports one of:

| Status | Meaning |
|---|---|
| `ok ... credentials unchanged` | the registry matches what this machine holds |
| `STALE  your credentials changed` | a key was added or swapped — it is invisible until you refresh |
| `STALE  an agent ... has no lane yet` | an agent was installed after discovery |
| `note  N days old` | advisory only, never a failure; provider model lists drift |
| `MISSING` | no registry — run `fa bootstrap` |

Staleness is measured by **credential fingerprint**, not file timestamps. The
nous OAuth token rotates hourly and kilo writes its database on every run, so
mtimes report both as changed constantly; the fingerprints do not move. See
README, "When to refresh".

`fa discover` reads each CLI's own model list per credential — never third-party
metadata, which produced 7 unreachable routes and missed an entire wallet.

## 3b. Where every file lives

```
myproject/
├── .free-agents/          the tool clone                    ~458 KB
│   ├── bin/ prompts/ skills/ data/ docs/ test/ AGENTS.md setup.sh
│   ├── keys.env.example  template - tracked, no secret in it
│   ├── keys.env           optional, YOUR keys - gitignored, chmod 600
│   └── (no state/ — the registry is machine-wide, see below)
├── .orch/                 this project's run state
│   ├── tasks.json         THE SPEC — commit this
│   ├── config.yaml        read-only files, check, mode      commit this
│   ├── decisions.md       what holds for every task         commit this
│   ├── journal.ndjson     what happened here                gitignored
│   ├── history/           earlier plans' journals           gitignored
│   ├── learnings.md       patterns from past runs           gitignored
│   ├── results/           raw agent output                  gitignored
│   ├── worktrees/         run/, pool-N/, solo-N/ checkouts  gitignored
│   ├── jobs/              background jobs                   gitignored
│   └── handoffs/          one line per task                 gitignored
├── .opencode/skills/      ABSOLUTE symlinks to the skill cards in the clone
├── .gitignore             gains `.free-agents/` — only if this is a git repo
└── ...your code
```

`skills/` inside the clone is the **only** copy. A second one under
`.opencode/skills/` is not merely redundant: opencode reads `.opencode/skills/`
relative to the directory it is started in, so a stale duplicate in the clone
silently outranks the real one. The repo tracked exactly that for a while — the
pre-cleanup coordinator playbook, with the superseded orchestrate gate — until a
test was added to keep it out.

**Credentials are always outside the project, under every configuration.** The
tool only ever *reads* these — it never writes them and never copies them in:

```
~/.local/state/free-agents/       THE REGISTRY — shared by every project
  ├── buckets.json                wallets, models, health, rankings  ~260 KB
  ├── findings.ndjson
  ├── refresh.log                 the daily refresh's output, one stamped run each
  ├── schedule.path               the PATH `fa schedule` ran with - cron's own finds no agent
  └── leases/                     one lock per wallet, machine-wide

~/.local/share/opencode/auth.json      credentials — read only, never written
~/.config/kilo/kilo.jsonc      ~/.local/share/kilo/kilo.db
~/.hermes/auth.json   ~/.hermes/.env   ~/.hermes/config.yaml
```

### The registry is global by default

It lives at `~/.local/state/free-agents`, **not** inside the clone. Only `state/`
sits outside the project:

| Moves out | Stays in the project |
|---|---|
| `buckets.json`, `findings.ndjson` | `.orch/tasks.json` — the spec |
| `leases/` | `.orch/journal.ndjson`, `history/`, `results/`, `handoffs/`, `worktrees/`, `jobs/` |
| | `.opencode/skills/`, the `.gitignore` entry |

`.orch/` never moves — it records what happened *here*.

Two consequences:

- **Why:** leases live in the registry, so a machine-wide one lets two projects
  running at the same time see each other's locks. Per-clone registries could
  not, making simultaneous projects a real collision hazard — the exact thing
  this design exists to prevent.
- **Cost:** deleting `.free-agents/` no longer removes everything. Set
  `FREE_AGENTS_STATE="$PWD/.free-agents/state"` for per-project isolation.

## 4. Per machine vs per project

What you actually run, and how often:

| | Once per machine | Once per project |
|---|---|---|
| clone the repo into `.free-agents/` | | ✓ |
| `.free-agents/setup.sh` | | ✓ |
| `fa bootstrap` (~2 min, network) | ✓ | |
| `fa refresh` | when a credential or agent changes | |

`setup.sh` runs bootstrap itself when the machine has no registry, so from the
second project onward there is nothing to wait for — it reports the registry
state and finishes.

The split is deliberate, and it is the same one `docker login`, `aws`, and `gh`
make: you reproduce **capability** per machine and **specification** per project.

| | Lives in | Travels with |
|---|---|---|
| The tool | `.free-agents/` in each project (a clone) | this repo |
| Credentials | each agent's own config | **nothing — set up per machine** |
| Learned wallet health | `~/.local/state/free-agents/buckets.json` | nothing (rebuilt by `fa bootstrap`) |
| Routing rules | `AGENTS.md`, `CLAUDE.md`, `.opencode/skills/` | **your project's git** |
| Task graph | `.orch/tasks.json` | **your project's git** |
| Decision log | `.orch/decisions.md` | **your project's git** |
| Run journal | `.orch/journal.ndjson` | nothing (gitignored) |

So a **project** *is* reproducible in the sense that matters: commit the 6 files
from `fa init` plus `.orch/tasks.json`, and anyone with their own lanes can run
`fa orch run .orch/tasks.json` and get equivalent work. What they will not get is
byte-identical output — free models are nondeterministic — or the same wallets.

`.orch/journal.ndjson` is deliberately **not** committed. It records which wallet
served which task on one machine; that is a property of that machine at that
moment, not of the project, and committing it would conflict on every run while
reproducing nothing.

## 4b. What the machine and the project must provide

Found while setting up a real project. Each of these fails without a clear error.

**Workers and checks get the coordinator's `PATH`.** fa passes on the environment of
the session that started it, so every tool a task or its `verify` needs has to be
found there, without the setup an interactive shell does. Version managers are the
usual trap: nvm puts its Node on the `PATH` only in shells that load `nvm.sh`, and a
`node` symlinked into `~/.local/bin` for the agents comes before whatever `nvm use`
picks. Check from the coordinator's own shell (`command -v pnpm`, `node --version`)
before handing out work. When the project needs a different version from the agents,
a small script on the `PATH` that puts the right one first works, and leaves the
agents alone:

```sh
#!/bin/sh
# ~/.local/bin/pnpm: pnpm, and everything it runs, on the project's Node.
export PATH="$HOME/.nvm/versions/node/v24.22.2/bin:$PATH"
exec pnpm "$@"
```

**A run starts without your untracked files.** In a git repo every run builds in
its own worktree (`.orch/worktrees/run`, a pool slot for parallel tasks, a solo
slot for `fa run`), which holds only what is committed. Installed dependencies
(`node_modules`, `.venv`), build output and `.env` are not there. Give the
checkout what it needs with `setup:` in `.orch/config.yaml`, which runs once per
worktree and again when the line changes:

```yaml
setup: pnpm install --frozen-lockfile && ln -sf ../../../.env .env
```

(`../../..` is the project from any of those worktrees.) Worktrees are reused, so
the next run finds them installed. `FA_IN_PLACE=1` runs in your directory instead,
as fa did before - workers then see your uncommitted changes, and write beside
them.

**A run lands, or says why it did not.** At the end the run's branch is taken
into the branch you had checked out when it started: a fast-forward, or a merge
commit `fa: land <branch>` under your git identity when your branch moved and
`git merge-tree` says the two merge cleanly. git itself refuses to write over an
uncommitted change of yours, and fa does not try when you switched branch, a
merge or rebase is in progress, or the project check failed. Then the work stays
on `fa/<time>` - `fa status` says why, `git merge fa/<time>` takes it - and
`fa resume` continues that branch. A new plan says if the last one's work never
landed.

**Push mode needs git itself to reach the remote.** fa pushes with plain `git push`,
with prompts turned off, and `gh auth login` alone does not let git push over HTTPS.
Run `gh auth setup-git` once per machine, or use an SSH remote. If a run may change
anything under `.github/workflows/`, the token also needs the `workflow` scope
(`gh auth refresh -h github.com -s workflow`): GitHub refuses the push without it.

**Tabs need a coordinator started inside herdr.** fa opens a tab for each job only
when its session runs in a herdr pane (`HERDR_ENV=1`, with the `herdr` CLI on the
`PATH`). herdr is not a system service, so after a reboot, start herdr first and then
the coordinator inside it. If `echo $HERDR_ENV` prints nothing in the coordinator's
shell, jobs still run, just without tabs.

## 5. What "reproducible" does and does not mean here

**Reproducible:** the tool, the install, the routing rules, the error taxonomy
(`bash bin/lib/classify.sh --self-test`), and the *shape* of a run — which wallet
served which task is recorded in `.orch/journal.ndjson`.

**Not reproducible, by nature:**

- **Model output.** Free models are nondeterministic; the same plan yields different
  code each run. This is why tasks declare `files` and the runner verifies them —
  the *contract* is checked even though the *output* varies.
- **Which model serves a task.** Depends on live wallet health. The journal records
  what actually happened; it is not a plan you can replay.
- **The free-model roster.** Providers add and remove free models constantly. This
  self-heals: re-run `fa discover && fa probe`. Models that hang are blocklisted;
  models that fail are demoted by observed results rather than by a static list.

The design treats the churn as the normal case rather than an error — which is why
health is learned and stored globally, and why nothing that cannot be attributed
(your network dropping) is ever written to it.

## 6. Maintenance — when and how to update

### When to refresh the registry

| Trigger | What to run |
|---------|-------------|
| Added or swapped a credential | `fa refresh` |
| Installed a new agent CLI | `fa refresh` |
| A model hangs or fails repeatedly | Check `fa findings` — the tool may already have blocklisted it |
| Provider changed its free-model list | `fa discover && fa probe` (daily cron handles this automatically) |
| Installed an agent CLI in a new directory | `fa schedule` — the daily refresh only sees the `PATH` it was scheduled with |
| `fa doctor`'s **daily refresh** section reports a problem | Do what that line says — usually `fa schedule` from the shell you run your agents in |
| `fa doctor` says a wallet **is out** | `fa probe --bucket <id>`, or ask your coordinator to run it |
| `fa doctor` says a wallet is out and quotes a setting to turn on | Turn it on at the provider (the line says where), then `fa probe --bucket <id>` |

`fa doctor` reports `current` / `STALE` / `aged:<days>` / `MISSING` — trust it over
guessing.

### When a wallet drops out

If every model tried on a wallet times out or is dead, its health becomes
`unresponsive`: it stops counting as a lane and gets no tasks. A single bad model
never does this, and neither does a rate limit, a provider outage or your own
network failing.

It has no expiry, because a timer would put a dead wallet back in the lane count.
One answer restores it, from any of:

- the daily refresh, on its own, at its next run
- `fa refresh`
- `fa probe --bucket <id>`, which takes a few minutes at worst (up to 3 models, 90s
  each)

The catch: if a provider is down for every try during the daily refresh, a healthy
wallet stays out until the next probe, up to a day. `fa doctor` and `fa lanes -v`
both name a wallet that is out and give the recheck command, and the coordinator
tells you when `fa doctor` reports one. You or the coordinator can run the probe;
workers are refused, on purpose.

Every wallet out in a way only a person can fix is one `LOST` line, the same in
`fa doctor`, in `refresh.log` and in `fa lanes --trouble`:

| State | What it means | The line says to |
|---|---|---|
| `auth_error` | the agent's sign-in or key is refused | sign the agent in again, then probe |
| `no_credits` | the allowance is spent | top up or wait for the reset, then probe |
| `unresponsive` | no model answered | probe |
| `opt_in_required` | a provider setting refuses its free models | turn it on, then probe |
| gone | discovery no longer finds the credential | sign it in again, then `fa refresh` |

A rate limit is not on the list: it cools down by itself. Each line carries the
date the wallet's state changed (`health.since` in the registry), so a sign-in
that expired a month ago reads differently from one that expired last night. A
wallet that drops out of discovery is kept under `gone` in the registry for
`FA_GONE_DAYS` (14) from the day it went, then dropped, so a key removed on
purpose stops being reported.

The coordinator hears about it between sessions too: `fa jobs --news` compares
the `LOST` list with what it last said in that project and prints `lane out:`
for a wallet newly out (or out for a new reason) and `lane back:` for one that
works again, once each. What it said is kept per project under
`~/.local/state/free-agents/news/`, not in the project.

`fa lanes --report` prints one tab-separated row per wallet for scripts: id,
agent, live (1/0), metered (1/0), state, since, reason; gone wallets are rows too.

`fa probe` prints what each model that did not answer said, in the provider's own
words, and keeps the line with the wallet: `fa lanes -v` and `fa doctor` repeat it,
so you do not have to run the CLI by hand to learn why.

A setting at the provider can refuse every free model on a wallet: opencode's
console wants "Allow free endpoints that train on request data" turned on,
OpenRouter's privacy page the same for endpoints that train on prompts. That
wallet's health becomes `opt_in_required`, not `unresponsive`: it is out the same
way, held until a probe answers rather than by a timer, since a setting does not
wear off, and the line that says where to turn it on is shown. Whether to turn it
on is your call - it means your prompts may be used for training - and a free
model the setting does not cover still proves the wallet. Turn it on, then
`fa probe --bucket <id>`.

### Permissions: running without approving every command

You approve work at the task level: the coordinator offers options and you pick
one. Below that, nobody has to be asked.

| Who | What happens |
|---|---|
| Workers fa starts | Never prompt: kilo `--auto`, copilot `--allow-all`, cursor `-f`, hermes `--yolo`, and agy `--dangerously-skip-permissions` on real tasks (never on a probe). opencode and pi act without a flag. |
| The coordinator, in its TUI | Follows that agent's own settings, so it may ask, even just to list a folder outside the project. This has nothing to do with root. Each agent has its own flag to stop that, such as `cursor-agent --force` or `hermes --yolo`. These remove that agent's checks completely. |
| `sudo` inside a worker | Refused, even by a rule that needs no password. fa starts workers, and the checks that run their code, with the kernel's `no_new_privs` flag, so the command fails at once instead of waiting. |

**Do not start herdr or the agents as root.** Every process runs as the user that
started it, so every worker and every command it runs would be root, with no prompt
in the way. It also breaks this setup: `su` points `HOME` at `/root`, so the agents
lose their logins and fa its registry, and root-owned files get in the way of later
runs.

When work really needs root, the coordinator runs it or you do. A worker can't, and
a `verify` command or test that calls `sudo` fails for the same reason. For the
coordinator, allow exactly that command, with no password:

```sh
sudo visudo -f /etc/sudoers.d/free-agents
```

```
youruser ALL=(root) NOPASSWD: /usr/bin/systemctl restart myapp
```

Keep that list short and exact, because some commands are full root in disguise:
`apt-get install`, an editor, anything that can run other commands. The `docker`
and `lxd` groups are too, once those services are installed.

The flag keeps a worker from running `sudo` or any other setuid program, but it is
not a security boundary. A worker runs as your user, so one that set out to get
around it could have your user's systemd start a command for it (`systemd-run
--user`) or edit a file you will run later, such as `~/.bashrc`. Only a separate
Linux user would stop that. The flag also needs `setpriv`, from util-linux, so
macOS and any Linux without it have no such block on `sudo`.

**If you run `hermes-gateway.service`, give it the flag too.** `hermes -z` hands its
work to the gateway for that home, so a hermes worker's commands run inside that
service, not under the process fa started. A real task there reported `NoNewPrivs: 0`.
This also takes `sudo` from everything else the gateway runs, such as requests from
Telegram:

```sh
mkdir -p ~/.config/systemd/user/hermes-gateway.service.d
printf '[Service]\nNoNewPrivileges=yes\n' \
  > ~/.config/systemd/user/hermes-gateway.service.d/no-new-privs.conf
systemctl --user daemon-reload && systemctl --user restart hermes-gateway
```

To check any lane, give it a real task that runs `grep NoNewPrivs /proc/self/status`
and look for `1`. The test suite can't show this, because its stubs have no gateway.

Workers still run as your user, so they can read what you can, including
`~/.config/gh/hosts.yml` and the agents' keys, and what a worker reads can reach the
provider behind its model. Keep a project in its own folder rather than in your home
folder, and give each machine only the credentials its work needs.

### Is the daily refresh actually running?

`fa doctor` answers that in its own **daily refresh** section, and never fails
over it (like registry age, a stale refresh stops nothing today):

```
daily refresh
  ok      0 3 * * *  /path/to/.free-agents/bin/fa refresh  (finds all 7 installed agents)
  ok      last run: 2026-10-04T07:00:02Z scheduled refresh: finished rc=0
```

It flags, each with the fix: a line installed by an older copy of the tool
(which ran with cron's bare `PATH` and failed every night, silently — the reason
this section exists), a saved `PATH` that can no longer find an installed agent,
a last run that failed or never finished (details in
`~/.local/state/free-agents/refresh.log`), and a registry two or more days old
despite the schedule. That last one is usually not a failure at all: **cron
skips a run while the machine is off or asleep, and does not catch it up.** A
laptop or WSL machine that is rarely on at 03:00 should move the run to an hour
it is:

```sh
FA_SCHEDULE_HH=13 FA_SCHEDULE_MIN=0 fa schedule   # later refreshes keep this time
```

### When to add a new agent adapter

If you install a new CLI (claude, goose, aider, etc.), add a file in
`bin/lib/adapters/` following the existing patterns. The adapter needs:

1. A `detect()` function — checks if the CLI is installed and authenticated
2. An `invoke()` function — runs the CLI with a prompt and returns output
3. A `models()` function — lists available models for discovery

Register the adapter in `bin/lib/adapters.sh`. `fa doctor` will then surface it
as a healthy lane or flag it as installed-but-unadapted.

### When to update the error taxonomy

If a real provider response is misclassified (e.g., a billing refusal read as
`dead`), the wrong cooldown or ranking update happens. Add the pattern to
`bin/lib/classify.sh`. Real error text is the only source of truth — invented
test data won't catch the next surprise.

### When to add a test

If a bug surfaces in real use, add a test case to `test/` first (so it can't
regress), then fix. No test may touch the real registry — `test/harness.sh`
redirects state to a temp dir and refuses to run against live data.
