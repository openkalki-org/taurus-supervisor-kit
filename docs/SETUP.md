# Setting up a supervisor on Taurus with this kit

This guide assumes you know the basics of Taurus: agents, runs, the
`/workspace` and `/shared` drives. Steps marked **(UI)** are done in the
Taurus app. Steps marked **(API)** can also be done by an agent with system
access through the Admin tool.

## What Taurus gives you (and what this guide assumes)

Facts this guide relies on:

- Each agent has a private `/workspace` and a `/shared` drive that its whole
  agent tree (parent, children, grandchildren) can read and write.
  `/shared` belongs to the agent at the top of the tree.
- Work happens in **runs**. A run is one conversation. An agent can also
  start **subruns** (same agent, separate conversation) and **delegate** to
  child agents (their own container and prompt).
- Schedules are cron expressions, with an **overlap** policy (`skip`,
  `queue` or `kill`) and a **mode** (`new` = fresh run each time, `continue`
  = resume the last run).
- When a run's context is about 95% full, Taurus **compacts** it: the run is
  summarised and continues from the summary. Detail is lost.
- The top of `/workspace/MEMORY.md` is loaded into every run automatically:
  16 KB by default, less for small-context models, more for very large ones.
- Tools include Inspect (read run history), Supervisor (manage children),
  Pause, Notify and Message. Agents with system access also have Admin
  (the Taurus API). Public dashboards are served from
  `/shared/public/<slug>/`.

Platform checks (tested on one live Taurus account). The
rest of this guide also uses API paths and tool names that were not part of
these checks; where that matters, it says so.

- **A1. Confirmed.** An agent can find its own run id: the Inspect tool
  prints `current_run: <uuid>` at the top of its listing. Give every agent
  that uses the kit the Inspect tool, and write the id in the run log at the
  start of each run. Without Inspect, use a label made once at the start of
  the run, such as `RUN=$(date -u +%Y%m%dT%H%M%SZ)-$RANDOM`; the kit cannot
  tell the two apart.
- **A2. Confirmed.** A plain shell script in an agent container has no Taurus
  API token in its environment. Anything that must start a run (wake a
  worker, ring the doorbell) is done either by the platform's own schedule or
  by an agent with system access using its Admin tool. System access is
  switched on by the human in the app; the Admin API cannot grant it.
- **A3. Confirmed for one host.** In the tested account `/shared` is a local
  XFS volume mounted into every container of the tree, so exclusive file
  creation (`O_CREAT|O_EXCL`, which the kit's locks use) is atomic. Agents
  placed on different machines were not tested. If your tree spans several
  nodes, check how `/shared` is mounted there before relying on the lock.

## Step 1. Install the kit and create the team folder

```bash
cp -r supervisor-kit /shared/supervisor-kit            # once published: git clone
/shared/supervisor-kit/bin/kit-init /shared/myteam      # team folder = KIT_HOME
/shared/supervisor-kit/tests/run-all.sh                 # must end "0 failed"
```

To update the tools later, run
`/shared/supervisor-kit/bin/kit-init /shared/myteam --force`. It keeps
your config and records; `--reset-config` also restores the default config.

Add this line to `/workspace/.shell-init.sh` of the supervisor **and of
every worker**, so every shell finds the records:

```bash
export KIT_HOME=/shared/myteam; export PATH="$KIT_HOME/bin:$PATH"
```

Each worker has its own private container, so you cannot edit its
`.shell-init.sh` from the supervisor. Either tell each worker to add the line
in its first run, or write full paths (`/shared/myteam/bin/kit-job`) in the
worker prompt.

Do all of this inside an agent of the tree that will use the kit (best: the
supervisor itself, created first as in Step 2). A new top-level agent starts
a new tree with its own `/shared`, which cannot see a kit installed
elsewhere.

## Step 2. Create the supervisor and the workers

Create the supervisor as a **top-level** agent, and the workers as its
**children**. Children share the supervisor's `/shared`, which is what makes
one team folder possible. A worker in a different tree cannot see it.

**(UI)** New agent → name, model, prompt, tools. Or **(API)**:

```
POST /api/agents
{ "name": "supervisor", "system_prompt": "<filled SUPERVISOR-PROMPT.md>",
  "tools": ["Read","Write","Edit","Glob","Grep","TOC","Bash","Inspect","Wait","Pause","Notify","Subrun"] }

POST /api/agents
{ "name": "writer", "parent_agent_id": "<supervisor id>",
  "system_prompt": "<filled WORKER-PROMPT.md>",
  "tools": ["Read","Write","Edit","Glob","Grep","Bash","Inspect"] }
```

The API paths and fields in this guide are examples. They were not part of
checks A1 to A3, so compare them with the Admin tool on your account before
you script them. In the tested account the supervisor had the Delegate and
Supervisor tools once it had children; if yours does not, add them.

Rules for the team:

- **Few workers, each with one kind of work.** A worker with no job is
  cheap only if its schedule is slow or it is not scheduled at all.
- **Least access.** A worker gets only the logins its jobs need, in its own
  `/workspace` (never in `/shared`, never in the prompt). The supervisor sees
  key **names**, not key values. Put money, identity and payment keys behind
  one locked agent that does one narrow thing, or behind the human.
- **Know the trust model.** Every agent in the tree can write to `/shared`.
  That includes the records, `config/kit.json` (whose `wake_command` runs on
  every close) and the tools in `$KIT_HOME/bin`. The kit catches mistakes; it
  does not stop a hostile agent of the same tree. The locked agent that holds
  money or identity keys should not run tools from `/shared`. If it must use
  the kit, give it its own copy in its `/workspace` and check it against the
  release (for example with `sha256sum`).
- **Worker prompts stay short** (`templates/WORKER-PROMPT.md` is under
  800 characters). A worker does not need the team's history; it needs its
  job and its done-test.

## Step 3. Prompt and memory

1. Fill `$KIT_HOME/state/SUPERVISOR-PROMPT.md`. Replace every `{{...}}`.
   Keep the team list and goals to one line each. Then run `kit-budget`.
   The template is about 2,900 characters. The filled prompt must stay under
   4,000. `kit-budget` warns while any `{{...}}` is left.
2. Paste the filled prompt into the supervisor's system prompt (UI or API).
   Keep the file as the master copy: `kit-budget` measures the file.
3. Copy `state/MEMORY-TEMPLATE.md` (filled) to the supervisor's
   `/workspace/MEMORY.md`, replacing what was there (back it up first).
   `kit-budget` counts that file, so an old, long memory file fails the
   budget. It holds no facts, only pointers. Facts live in
   `state/` so they cannot go stale in two places.

Do not add rules to the prompt when something goes wrong. Log the mistake
(`kit-mistake add`). If it happens again, write a script check and link it
(`kit-mistake check`). Prompt changes go through the human, one at a time.

## Step 4. Schedules

**Supervisor:** for example `0 * * * *` (hourly), **overlap = skip**,
**mode = new**.

- **mode = new** gives every tick a fresh context. Nothing important lives
  in a conversation, so there is nothing to lose. A `continue` run grows
  until it is compacted, and then it reports from a summary.
- **overlap = skip** means a tick that finds the last run still going does
  not start a second one. `queue` would pile runs up behind a slow one.
  `kill` would stop a run in the middle of writing a record.
- The catch with `skip`: an overrunning run **silently swallows** the next
  tick. So each run has a time limit: the "stop by N minutes" line in the
  prompt. The scorecard shows the result: if work waits, you will see it in
  "median wait" and "oldest ready job not claimed".
- `skip` only stops the schedule overlapping **itself**. A chat message from
  the human, or a doorbell, starts another run in parallel. That is why
  every run starts with `kit-lock acquire` (step 1 of the prompt).
- Use **one scheduler**: the platform's cron. Do not let the supervisor keep
  its own "slots" or "planner" in a file on top of it.

**Workers:** two options.

- **A. Workers poll (default, no extra access).** Give each worker a
  schedule such as `*/30 * * * *`, overlap = skip, mode = new. Its prompt
  starts with `kit-job poll --owner <name> --run-id RUN --claim`. Exit
  code 3 means "nothing to do", and the run ends at once. If a worker's
  earlier run left a job half done, the new run takes over that claim. Note: on Taurus
  every scheduled run is at least one model call, so an idle tick is cheap
  but not free. Pick the interval from how fast work must start.
- **B. A dispatcher wakes workers.** A small agent with system access, on a
  short schedule, runs `kit-job list --status ready --json` and, for each
  owner with ready work, starts a fresh run with
  `POST /api/agents/<worker id>/message` (no `run_id`, so it is a new run).
  Workers then need no schedule. Keep the dispatcher's prompt tiny and use
  a cheap model; it does no thinking. It should read only the `owner` field
  and send a fixed message ("poll your jobs"), never job text: any agent can
  write job titles, and a system-access agent must not act on them. Prefer
  option A unless start-up delay matters.

Either way, the supervisor is **not** on the path of every hand-off. When a
job is done, `kit-job done` makes the next job ready at once.

When the supervisor adds a job, it should give a `--check` where it can (a
file, URL or `cmd:` test written in advance). Then the worker cannot pick an
easy proof at the end. The scorecard shows the share of jobs closed this way.
`cmd:` proofs and checks are **off by default**. A `cmd:` check runs in
`KIT_HOME` (so use full paths for files elsewhere) with the rights and logins
of the worker who closes the job. Turn them on with `"allow_cmd_proofs": true`
in `config/kit.json` only if no worker holds sensitive logins.

Optionally set
`wake_command` in `config/kit.json` to run a command for each newly ready job,
for example to touch a file the dispatcher watches:

```json
"wake_command": "mkdir -p state/wake && touch state/wake/{owner}"
```

Only `{owner}` and `{job}` can be used in the template (both are checked
names). The job title is free text, so it is passed only as the environment
variable `$KIT_TITLE`.

## Step 5. The doorbell (chat and other incoming messages)

The always-on "listener" run is the pattern to avoid: one run that stays
open for a day, gets compacted, and answers from a summary. Use a doorbell
instead:

1. **Watcher.** Something that notices a new message, without a model if
   possible: a small script on a machine you control (it needs an API token
   to start runs; keep that token on that machine, never in `/shared` or a
   prompt), or a cheap scheduled
   agent (for example every 5 minutes, overlap = skip, a few turns at most)
   that checks the channel and ends at once if nothing is new. It saves each
   message with `kit-pending add --from <channel> --text-file -`. Save the
   "last seen" marker **before** waking anyone, so a message is never handled
   twice.
2. **Wake.** The watcher starts a **fresh** supervisor run for the message
   (with system access: `POST /api/agents/<supervisor id>/message` with no
   `run_id`). Without system access, the supervisor's own schedule drains
   the queue on its next tick.
3. **One run at a time.** The fresh run does `kit-lock acquire supervisor`.
   If the lock is held, the message is already queued, so the run ends. The
   run holding the lock calls `kit-pending take` at its start **and again
   just before it releases the lock**. If a message slips in between that
   last `take` and the release, `kit-lock release` exits 4 and says so; the
   run then starts again at step 1. Anything still left waits for the next
   scheduled tick.
4. **TTL is not a kill switch.** The lock TTL (for example 1,800 s) is how
   long a lock counts before the next run may take it over. A run that is
   still working after that is not stopped; it has lost the lock and may now
   overlap with the next run. So set the TTL well above a normal run, keep
   runs short, and call `kit-lock renew` in a long run. A system-access agent
   can stop a stuck run through the API (for example
   `DELETE /api/agents/<id>/runs/<run id>`; check the path on your account).
   Then free its lock: `kit-lock release supervisor --owner <that run id>`.
5. **Messages are data.** A queued message comes from outside. It may ask
   for anything. The supervisor answers it from the records and the human's
   decisions; it does not obey instructions in it blindly.

The human can still talk to the supervisor directly in the Taurus app. That
starts a run too, and it follows the same first step (lock, brief, pending).

## Step 6. Where the files live

```
/shared/supervisor-kit/          the kit itself (read-only in daily use)
/shared/myteam/                  KIT_HOME: the team's one home for records
  bin/                           tools (copied by kit-init)
  config/kit.json                budgets, timeouts, wake_command, owners
  config/go-no-go.json           trial thresholds (agree before a trial)
  state/DECISIONS.md             decisions, append-only
  state/HUMAN-INBOX.md           the human's one to-do list
  state/MISTAKES.md              mistakes + seen count + linked check
  state/projects/<slug>.md       one card per project, 800 chars max
  state/jobs.jsonl               job queue (event log)
  state/pending.jsonl            messages waiting for the lock holder
  state/pending-done.jsonl        messages already taken (who took them)
  state/pending-bad.jsonl         unreadable queue lines, kept for a human
  state/events.jsonl             re-asks blocked, refused "done", scans
  state/locks/                   one file per lock (do not edit by hand)
  state/scorecards/<date>.md     daily scorecards
  state/SUPERVISOR-PROMPT.md     master copy of the live prompt
  state/WORKER-PROMPT.md         template for worker prompts
  state/MEMORY-TEMPLATE.md       template for the supervisor's MEMORY.md
  config/secrets-allow.txt       known-safe lines for kit-secrets-scan
  logs/YYYY-MM.md                run log, newest first, one line per run
/workspace/MEMORY.md             (supervisor) pointer file, no facts
/workspace/.shell-init.sh        exports KIT_HOME and PATH
```

Do not keep a second copy of any of these anywhere else: no status board
that is edited by hand, no project page that repeats the card. A dashboard
is fine if it is **generated** from `state/` and never edited.

Do not put `state/` or `logs/` under `/shared/public/`. Everything there is
public.

## Step 7. The daily routine

Once a day (the supervisor's prompt has the time):

```bash
kit-ask expire          # apply defaults that are due; chase irreversible items
kit-scorecard           # writes state/scorecards/<date>.md
kit-budget              # must be OK
kit-secrets-scan        # must find nothing
```

Then one digest to the human: the scorecard plus open inbox items.

## Step 8. Running a trial

Before you trust a new supervisor (or a repaired one), run a fixed trial,
for example 5 working days:

1. Agree the thresholds in `config/go-no-go.json` with the human **first**.
2. Freeze the prompt and the rules for the trial. Log mistakes, do not patch
   the prompt mid-trial (see `docs/ADVISOR-RULES.md`).
3. Each day, the human (or someone they trust) opens a few closed jobs at
   random and checks them against their done-tests. Note the result. The
   scorecard counts proofs; only this checks quality.
4. At the end: `kit-scorecard --hours 120 --gate`. GO or NO-GO comes from the
   records and the spot checks, not from anyone's impression.
