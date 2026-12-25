# Taurus Supervisor Kit (v0.2)

[![DOI](https://zenodo.org/badge/DOI/10.5281/zenodo.25629673.svg)](https://doi.org/10.5281/zenodo.25629673) · Technical note: [doi:10.5281/zenodo.25629675](https://doi.org/10.5281/zenodo.25629675)

A small, open starter kit for anyone who sets up a **supervisor agent** on the
Taurus multi-agent platform: one agent that runs a team of worker agents for
a human.

It is plain files, Python 3 (standard library only) and bash. No database, no
server, no extra packages.

> **Status: v0.2, untested in production.** The tools pass their own tests
> and a scripted demo. Nobody has yet run a real team on this exact kit. It
> is not a security boundary between agents of one tree. See
> [docs/WHITEPAPER.md](docs/WHITEPAPER.md), section "Limitations".

## Why it exists

It grew out of one real case (written up, anonymised, in
[docs/CASE-STUDY.md](docs/CASE-STUDY.md)). A person ran a supervisor agent
over a large team. The supervisor was capable but could not keep track of
itself. The causes were structural, not "a bad model". Each one has a
mechanical counter-measure. This kit packages them. Whether they work on a
real team is not yet tested.

## The 9 problems it targets

These nine group the thirteen causes (C1 to C13) in the white paper.

1. **Facts live in many places and none of them wins.** The same decision
   sits in five files, all slightly different. → One home per kind of
   record (`state/`), written through one tool.
2. **Long runs forget.** A conversation that runs for a day gets compressed
   and old decisions survive only as a fuzzy summary. → Short fresh runs that
   reload state from files every time (`kit-brief`).
3. **Runs that overlap talk past each other.** A chat run and a scheduled run
   give different answers, or ask the human the same thing twice. → One run
   at a time (`kit-lock`), a queue for messages that arrive meanwhile
   (`kit-pending`), and a check of the record before any question
   (`kit-check-asked`).
4. **Everything waits for the supervisor.** Workers finish in minutes, then
   sit idle for hours until the supervisor wakes them. → A job queue with
   dependencies; finished work makes the next job ready by itself, and
   workers pick it up (`kit-job`).
5. **"Done" is just a word.** Jobs are reported done with no output, and
   nobody can tell what is true. → `kit-job done` refuses unless a run
   with the id that claimed the job gives a proof that checks out (a new file, a URL, or
   a command's exit code), or the job's own check, set in advance, passes.
   A scorecard is computed from the records (`kit-scorecard`). A proof shows
   that something exists, not that it is good: spot-check by hand too.
6. **Dates are guesses and goals are never broken down.** Deadlines slide
   again and again. → Estimates from measured past jobs, with the basis
   shown (`kit-eta`); re-dates recorded and counted (`kit-job redate`);
   project cards with a done-test and a next deadline.
7. **The human's to-dos are scattered.** Questions get lost across channels,
   or arrive without the detail needed to answer. → One inbox
   (`kit-ask`): every question has options, a recommendation, impact, undo,
   and a default by a set time, at least 4 hours away. No silent default on
   irreversible things.
8. **Every mistake becomes another rule.** The prompt grows to tens of
   thousands of characters, contradicts itself, and the same mistakes come
   back. → A hard size budget (`kit-budget`); a mistake seen twice must
   become a script check (`kit-mistake`); rules for advisers
   ([docs/ADVISOR-RULES.md](docs/ADVISOR-RULES.md)).
9. **One agent holds every key.** Secrets end up printed in logs. → Least
   access (see [docs/SETUP.md](docs/SETUP.md)) and a tripwire scan
   (`kit-secrets-scan`).

## Quick start (15 minutes)

You need a Taurus account and an agent with the Bash and Inspect tools. Do
this inside the agent that will be the supervisor (create it first; see
[docs/SETUP.md](docs/SETUP.md), Step 2), so the kit lands in the `/shared`
of the tree that will use it. All paths below are inside that agent's
container.

```bash
# 1. Put the kit somewhere in /shared (the drive your whole agent tree sees)
#    and create a team folder.
cp -r supervisor-kit /shared/supervisor-kit        # or git clone, once published
/shared/supervisor-kit/bin/kit-init /shared/myteam
export KIT_HOME=/shared/myteam                     # add this to /workspace/.shell-init.sh

# 2. Check the kit works here (about 30 seconds; it starts a local web server
#    for one test; set KIT_TEST_NO_HTTP=1 to skip that).
/shared/supervisor-kit/tests/run-all.sh

# 3. Fill in the supervisor prompt (the agent can do it with its Edit tool:
#    replace every {{...}}). Replace /workspace/MEMORY.md with the filled
#    state/MEMORY-TEMPLATE.md (back up the old one). Then check the size.
$KIT_HOME/bin/kit-budget                           # must say BUDGET: OK, no WARNING

# 4. Record the first decision and the first jobs.
B=$KIT_HOME/bin
$B/kit-decide add --topic scope --by founder --source "setup call" --text "First goal: ..."
$B/kit-job add --title "First task" --owner worker-a --done-test "out/first.md exists" \
  --check "/shared/myteam/out/first.md"     # file proof; cmd: checks are off by default
$B/kit-brief                                       # what every run starts with
```

Then follow [docs/SETUP.md](docs/SETUP.md) to create the agents, set the
schedules, and wire up the doorbell. To see the whole flow without any
agents, run the demo: `examples/demo-team.sh` (output in
[examples/demo-output.txt](examples/demo-output.txt)).

## Map of the files

| Path | What it is | Problem |
|---|---|---|
| `bin/kit-init` | Creates a team folder (KIT_HOME) | setup |
| `bin/kit-brief` | Start-of-run brief from the records, max 6,000 chars | 1, 2 |
| `bin/kit-decide` | Append-only decision log, newest per topic wins | 1, 3 |
| `bin/kit-check-asked` | Search decisions + inbox before asking the human | 3, 7 |
| `bin/kit-ask` | The human inbox, with a gate and "silent = default by time" | 7 |
| `bin/kit-lock` | One-writer lock with stale timeout, renew, pending-message warning | 3 |
| `bin/kit-pending` | Queue for messages that arrive while a run is busy | 2, 3 |
| `bin/kit-job` | Job queue with dependencies, proof-gated `done`, preset checks, re-dates, worker poll | 4, 5, 6 |
| `bin/kit-eta` | Estimates from measured durations (median / p80) | 6 |
| `bin/kit-budget` | Counts prompt + auto-loaded text; fails over budget | 8 |
| `bin/kit-mistake` | Mistake log; seen twice needs a script check | 8 |
| `bin/kit-scorecard` | Daily report card from records; go/no-go gate | 5 |
| `bin/kit-secrets-scan` | Tripwire for keys and passwords in logs and state | 9 |
| `bin/kitlib.py` | Shared helpers | |
| `state/` | Templates for DECISIONS, HUMAN-INBOX, MISTAKES, project card | 1, 6, 7, 8 |
| `templates/` | Supervisor prompt (about 2,900 of a 4,000-char cap), worker prompt, memory pointer | 2, 8 |
| `config/` | `kit.json` (budgets, timeouts), `go-no-go.json`, secrets allow-list | 5, 8 |
| `docs/SETUP.md` | Step-by-step on Taurus: agents, schedules, doorbell, layout | 2, 3, 4 |
| `docs/ADVISOR-RULES.md` | Rules for humans or agents who advise a supervisor | 8 |
| `docs/CASE-STUDY.md` | The anonymised case: symptoms, causes, fixes | all |
| `docs/WHITEPAPER.md` | Technical note: taxonomy, design, limits, evaluation | all |
| `examples/` | Worked demo: 3 workers, 6 jobs with dependencies | |
| `tests/` | `run-all.sh` (end-to-end), `lint.sh` (ruff) | |

Every tool has `--help`. Every tool reads `KIT_HOME` (default: the folder
above `bin/`). `KIT_NOW` overrides the clock, for tests and demos only.

## Design in one paragraph

Records, not memory. Each kind of record has one home and one tool that
writes it. Every run is short and starts by reading the records. One run
writes at a time. Workers pull their own jobs. "Done" needs proof a script
can check, ideally one set before the work starts. Dates come from measured work. The human has one inbox, and every
question comes with a default. The prompt has a hard size cap, and a repeated
mistake becomes a check, not a sentence. Trust is measured from the records.

## Licence

- Code (`bin/`, `tests/`, `examples/*.sh`): **Apache-2.0**, see [LICENSE](LICENSE).
- Documentation and templates (`docs/`, `templates/`, `state/`, `*.md`):
  **CC-BY-4.0** (https://creativecommons.org/licenses/by/4.0/).

## Cite

- Kit: Dey, R. (2026). *Taurus Supervisor Kit* (v0.2.0). OpenKalki. https://doi.org/10.5281/zenodo.25629673
- Technical note: Dey, R. (2026). *Keeping a supervisor agent on track: a failure taxonomy and a small kit of mechanisms for agent teams on Taurus.* OpenKalki. https://doi.org/10.5281/zenodo.25629675

See also [CITATION.cff](CITATION.cff).
