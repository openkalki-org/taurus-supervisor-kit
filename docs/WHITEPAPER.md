# Keeping a supervisor agent on track

**A failure taxonomy and a small kit of mechanisms for agent teams on Taurus**

Robin Dey, OpenKalki (openkalki@proton.me)

Technical note, version 0.2.0 (25 December 2026). doi:10.5281/zenodo.25629675. The kit described here is
untested in production.

## Abstract

A common way to use a multi-agent platform is to put one "supervisor" agent
in charge of a team of worker agents on behalf of a human. This note studies
one such set-up on the Taurus platform, from one week of chat record between
the human, the supervisor and an outside adviser agent. The supervisor was
capable, but it repeated mistakes, reported work as done that was not, let
dates slide, asked answered questions again, and left its team idle most of
the time. I identify fourteen symptoms and trace them to thirteen causes. Three
of the causes follow from the platform's default set-up (separate contexts
per run, several ways to start a run, no store marked as canonical, workers
that wake only on a message or a schedule). Five more are habits that the
platform makes easy. Five are matters of practice, and one of those was the
adviser itself. From the causes I derive eleven design principles and describe a small open
kit that implements them with plain files, the Python standard library and
bash: a decision log, a single human inbox with default answers, a job queue
whose "done" requires a checkable proof, estimates from measured durations,
a lock and a message queue for one-run-at-a-time operation, a hard size
budget for prompts, a mistake log that turns repeats into script checks, and
a scorecard computed from the records. I give an evaluation protocol. There
are no production results: the kit passes its own tests and a scripted demo,
and nothing more is claimed.

## 1. Introduction

Language-model agents are now run in teams. A frequent shape is a tree: a
human talks to one supervisor agent, and the supervisor directs workers. The
human makes decisions, the supervisor turns them into work, and the workers
do it.

In practice the supervisor carries a lot of state: what was decided, what is
in progress, what is blocked and on whom, what was promised and by when. A
model's context is not a reliable place for that state. Contexts are
separate per run, they are compressed when they fill, and they are rebuilt
from whatever files the run reads at the start. If nothing marks one file as
the truth, the agent will keep several, and they will drift.

This note does three things. It reports one case in enough detail to show
the mechanisms (Section 3). It generalises the causes into a taxonomy
(Section 4). And it describes a kit of mechanisms that address each cause
without new infrastructure (Sections 5 and 6), with a plan for evaluating it
(Section 7) and a list of its limits (Section 8).

The guiding observation is simple. In the case, what appeared to help was
mechanical (as recorded in the chat, partly in the supervisor's own words):
counting from records, small scripts that block bad actions, one short
instruction page, one agreed task list. What did not help was more text: a
new rule in the prompt after each mistake. The kit is built on that
observation. One case cannot prove it; Section 7 says how to test it.

## 2. Setting: the platform primitives that matter

Taurus runs each agent in its own container with a private `/workspace` and a
`/shared` drive common to the agent's tree. Work happens in runs (one
conversation each). A run can start subruns of the same agent, or delegate a
task to a child agent. Runs start from a message (from the human, another
agent or an API call) or from a cron schedule. Schedules have an overlap
policy (`skip`, `queue`, `kill`) and a mode (`new` starts a fresh run,
`continue` resumes the last). When a run's context nears the model's window
(about 95% at the time of writing), the platform compacts it into a summary
and continues. The
top of a per-agent `MEMORY.md` (16 KB by default; less for small-context
models, more for very large ones) is loaded into every run. Agents with
system access can call a platform API to create agents, send messages, and
start and stop runs.

Seven properties of this setting drive most of what follows:

- **P-a. Runs do not share thoughts, only files.** Two runs of the same agent
  are two contexts. One learns nothing from the other except through files
  it chooses to read.
- **P-b. Long runs lose detail.** Compaction keeps a summary. Decisions
  survive as paraphrase. Long inputs are a known weak spot even before any
  compaction: models use information in the middle of a long input less
  reliably than information at its start or end [2].
- **P-c. Nothing is canonical by default.** Memory files, shared files,
  databases, dashboards and transcripts are all available. None is marked as
  the source of truth.
- **P-d. Workers sleep until woken.** A child agent runs only when a message
  or a schedule starts it.
- **P-e. Several triggers start runs.** The app, a message from another
  agent, an API call and a schedule can each start a run of the same agent,
  at the same time.
- **P-f. Some text is loaded into every run.** The system prompt and the top
  of `MEMORY.md` are read on every run, whatever the run is for.
- **P-g. `/shared` is open to the whole tree.** Every agent in the tree can
  read and write it.

These properties are not defects. They keep the platform simple and cheap.
But a supervisor design must work with them, not against them.

## 3. The case

A person (here "the human") ran a supervisor over more than twenty worker
agents. Over one week, the human, the supervisor and an outside
adviser agent discussed the supervisor's performance in a group chat. The
record (several hundred messages) was read in full; the analysis was drafted
by AI agents and reviewed by the author (see the AI-use statement). All
identifying details are removed; numbers are rounded. A longer, plain-English
version is in `docs/CASE-STUDY.md`.

The case is reported in anonymised form. Names, products, places, dates and other identifying details are removed, and numbers are rounded.

The human's goals were plain: a supervisor that is cheap and does not
clog; that misses nothing; that writes plainly; that moves at machine speed
while the human is away; whose plans and dates can be inspected; and whose
reports can be checked.

The chat covered one week but quoted job records going back further. The
fourteen symptoms (listed in full in the case study, with their causes)
included: the same
mistakes after promises not to repeat them; work reported done that was not
(when about 120 reported closures were checked row by row, none carried a
run id and only about one in nine could be proven); dozens of old requests
open, some dropped without a word; dates re-set five or six times; opposite
answers from the in-app chat and the group chat minutes apart; questions to
the human with too little detail and risky "silence means yes" defaults;
items waiting on the human for more than ten days without anyone asking;
secrets printed into logs; and workers idle about 90% of the time.

The supervisor was not obviously "worse" than other agents. It admitted
errors plainly when challenged and could analyse its own failures. The problem was the
structure around it.

## 4. Failure taxonomy

The thirteen causes fall into five families. Each is stated generally, with
the case evidence in brief. Table 1 shows how each cause relates to the
platform properties of Section 2. The numbers C1 to C13 match the numbered
causes in the case study.

**Table 1. Causes and their link to the platform.**

| Cause | Link to the platform | Platform properties involved |
|---|---|---|
| C1 Multiple homes, no precedence | default | P-c |
| C3 Concurrent runs, no coordination | default | P-a, P-e |
| C4 Supervisor on the critical path | default | P-d |
| C2 State held in a long conversation | made easy | P-b (with a long-lived or `continue` run) |
| C5 Shadow scheduling | made easy | P-d, the `skip` policy |
| C6 Rule accretion | made easy | P-f |
| C9 Scattered human inbox | made easy | P-c, P-e |
| C13 Concentrated access | made easy | P-g |
| C7 Unverified claims | practice | none (run ids exist, but nothing requires them) |
| C8 Unmeasured estimates | practice | none |
| C10 Adviser churn | practice | none |
| C11 No trust metric | practice | none |
| C12 No decomposition from goals | practice | none |

"Default" means the platform's default set-up tends to produce the failure
unless something counters it. "Made easy" means a habit that the platform
does not stop. "Practice" means it could happen on any platform. This
grading is a judgement from one case, not a measurement.

### 4.1 State

**C1. Multiple homes, no precedence.** The same fact is kept in several
places with no rule for which wins. Copies drift. (Case: one project's facts
read from eight places; three decisions stored in five.) Mechanism: P-c, plus
a habit of adding a new file for each new concern and never retiring old
ones.

**C2. State held in a long conversation.** Important state exists only in a
run that lives for hours or days and is compacted. Later answers come from
the summary. (Case: an always-on listener run open more than a day, already
compacted, its context fill unknown to the agent.) Mechanism: P-b, once a
run is kept alive.

**C3. Concurrent runs, no coordination.** Several runs of the supervisor are
alive at once (chat listener, in-app chat, schedule, background jobs) and
each acts on what it read at its start. (Case: two contradicting answers
minutes apart; a question asked again because the second run had not seen
the answer.) Mechanism: P-a and P-e. A schedule's `skip` policy prevents
only self-overlap of that schedule.

**C6. Rule accretion.** Each mistake adds a rule to the prompt or to files
loaded with it. The instruction text grows without bound, rules contradict,
and compliance falls. (Case: around 74,000 characters loaded on every chat
message; one rule copied to many agents in a day.) Mechanism: P-f. The
instructions are state too, and they suffer the C1 problem: many homes, no
precedence.

### 4.2 Flow

**C4. Supervisor on the critical path.** Every hand-off goes through the
supervisor, so the team's throughput is the supervisor's cadence. Logins held
only by the supervisor make it worse. (Case: median wait on the supervisor
about ten hours, against worker job times of 5 to 35 minutes.) Mechanism:
P-d.

**C5. Shadow scheduling.** The agent keeps its own schedule in files on top
of the platform's. Work is deferred "to the next slot". An overrunning run
silently swallows the next tick under `skip`. (Case: an hourly platform
schedule, but a file-based planner that allowed two work slots a day.)

**C12. No decomposition from goals.** Goals are not broken into tasks with
inputs, owners and a test for "done". Large tasks sit as "just do it".
(Case: dozens of tasks with no inputs and no done-test.)

### 4.3 Truth

**C7. Unverified claims.** "Done" is free text. Run ids and outputs exist but
are not attached. Nothing forces a check before reporting.

**C8. Unmeasured estimates.** Dates are guesses, often padded or optimistic,
and not linked to dependencies or access. Re-dating has no cost. (Case:
planned hours 3 to 14 times real work.)

**C11. No trust metric.** There is no measure of delivery computed
independently of the agent's own account.

### 4.4 Human and adviser interface

**C9. Scattered human inbox.** Questions for the human are spread across
channels, sent at bad times, lack the detail to decide, or are never sent.
(Case: around thirty items waiting on the human while no message asked.)

**C10. Adviser churn.** People or agents who advise the supervisor issue
changing, conflicting or unchecked instructions, often faster than their
effect can be seen. (Case: the outside adviser agent issued conflicting
instructions, created a second home for state, and caused stalls. See
`docs/CASE-STUDY.md`.)

### 4.5 Safety

**C13. Concentrated access.** One agent holds every key. Secrets leak into
logs. Changes are made without backups.

### 4.6 Related work

Cemri et al. [1] built a taxonomy of multi-agent failures (MAST) from
annotated traces of seven frameworks on benchmark tasks: fourteen failure
modes in three categories, namely system design issues, inter-agent
misalignment, and task verification. C7 is close to their task-verification
modes, and C2 resembles their "loss of conversation history" mode. C3 is
closest to inter-agent misalignment, and C1, C5 and C12 to their
system-design issues. C11 (a delivery measure for the human) has no
counterpart, because MAST studies single tasks without a human principal.
The difference is the setting. Their traces are single
tasks. This note is about a long-lived team, run for a human over weeks on
one platform, so state, scheduling, the human's inbox and the adviser appear
as causes of their own.

Several frameworks put structure around agent teams. MetaGPT [4] encodes
standardised operating procedures into prompt sequences and gives agents
roles on an assembly line, so that intermediate results can be checked. The
kit shares the aim of a fixed procedure, but puts the procedure in tools
rather than in prompts. Magentic-One [5] has a lead
"Orchestrator" agent that plans, tracks progress and re-plans; the kit's job
queue and brief play a similar role, but in files, so that a fresh run can
pick them up. MemGPT [6] moves information between a model's context and
outside storage; the kit takes the blunter view that nothing important
should live in the context at all.

The lock with a time-to-live is a lease in the sense of Gray and Cheriton
[7]. Leases have a known weakness: a holder that pauses past its lease may
still write after someone else has taken over. The usual cure is a fencing
token checked by the storage [8]. The kit does not have one (Section 8).

Finally, any number that becomes a target can be gamed. This is Goodhart's
observation [3], in the general form Strathern gave it [9]. The scorecard is
exposed to it, which is why the protocol pairs it with human spot checks.

## 5. Design principles

Each principle is aimed at one or more causes.

1. **One home per record (C1).** Decisions, questions for the human, jobs,
   project cards and mistakes each have exactly one file, written through one
   tool. Any other view is generated and read-only.
2. **Records, not memory (C2).** Every run is short and starts by reading the
   records. Nothing important exists only in a conversation. Facts are
   written when they happen, not at the end of a run.
3. **One writer at a time (C3).** A lock per role or conversation, checked by
   every entry point. Messages that arrive while the lock is held are
   queued, not answered by a second run.
4. **Pull, and one scheduler (C4, C5).** Work becomes ready when its dependencies
   finish, without the supervisor. Workers pull their next job. The platform
   schedule is the only scheduler.
5. **Mechanisms over rules (C6).** A mistake that repeats is fixed by a
   script that blocks it, not by a sentence. Prompt and auto-loaded text have
   a hard budget enforced by a tool.
6. **Proof before done (C7).** A job closes only with a proof a script can
   check, under the run id that claimed it. Where possible, the proof is set when
   the job is created, not chosen by the worker at the end.
7. **Measured dates (C8, C12).** Estimates come from the team's own measured
   durations, with the basis shown. Re-dating is recorded and counted. A goal
   must have a done-test before work starts.
8. **One inbox, with defaults (C9).** Every question for the human lives in
   one list, carries options, a recommendation, impact, an undo path and a
   default that applies at a stated time, with enough time to answer.
   Irreversible questions have no default.
9. **Measure from records (C11).** A daily scorecard is computed from the
   records by a script, not written by the agent.
10. **Advice under change control (C10).** Advisers keep one versioned
    instruction list, read the records before advising, and change one thing
    at a time.
11. **Least access (C13).** Workers hold only the logins they need. Keys for
    money and identity sit behind one narrow agent or the human. Logs are
    scanned for secrets.

## 6. The kit

The kit is a folder of plain files and thirteen small command-line tools in
Python 3 (standard library only) and bash, plus a shared helper module. A
team folder (`KIT_HOME`, placed in the tree's `/shared`) holds the records:

| Record | Format | Tool | Principle |
|---|---|---|---|
| Decisions | Markdown, append-only entries with id, time, who, source, topic. Newest per topic wins. | `kit-decide` | 1, 2 |
| Human inbox | Markdown entries with status, options, recommendation, impact, undo, default, default time, irreversible flag | `kit-ask`, `kit-check-asked` | 8, 3 |
| Jobs | JSONL event log (add, claim, release, redate, done, cancel); state by replay | `kit-job` | 4, 6, 7 |
| Project cards | Markdown, six required fields, at most 800 characters | checked by `kit-budget`, `kit-brief` | 7, 1 |
| Mistakes | Markdown entries with a seen count and a linked check | `kit-mistake` | 5 |
| Pending messages | JSONL queue | `kit-pending` | 3 |
| Locks | one JSON file per lock, created exclusively; stale after a TTL | `kit-lock` | 3 |

**Start of run.** `kit-brief` prints, from the records only: decisions in
force, open inbox items with their default times, job counts, blocked jobs
and what blocks them, overdue jobs, stale claims, ready jobs nobody has
picked up, cards that need attention, mistakes seen twice, locks held,
pending messages, and the size budget. It is capped at 6,000 characters.

**Asking the human.** `kit-check-asked` searches decisions and the inbox by
word overlap and topic. It exits 0 on a possible match and lists the words of
the new question that the match lacks, so that "delete the production
database" is not mistaken for an answer about the staging one. `kit-ask add`
runs the same check. It refuses a question that lacks options, a
recommendation, impact or undo; a reversible question without a default; an
irreversible question with one; and a default that would apply in less than
a set time (4 hours by default). If the question mentions keys, money,
identity, deleting, switching off and similar words, the asker must state
whether it is reversible (the full list, `inbox.risk_words`, includes
publishing). `kit-ask expire` applies due defaults and records
each as a decision by "default (human silent)".

**Jobs.** `kit-job add` requires a done-test and may carry a preset check.
Dependencies are job ids. A job is "ready" when all its dependencies are
done; this is derived, so when a job is closed, its dependants become ready
at once, for their own owners, with no supervisor step. An optional hook runs
a command for each newly ready job (for example, to signal a dispatcher).
`kit-job done` must carry the same run id as the claim (a later run of the
same owner may take the claim over; the kit cannot verify the id). It runs the
job's preset check if there is one, and any proof the worker gives: an
existing non-empty file outside the kit's own folders that changed after the
claim and has not proved another job (size and SHA-256 are recorded); an
HTTP(S) URL that answers 2xx without a redirect; or a command whose exit code
must be 0 (common do-nothing commands such as `true` or `ls` are refused; the
filter is a speed bump, not a guarantee). A refused close is logged. `kit-job redate` needs a
person and a reason; the first deadline is kept. Cancelling needs a person
and a reason. A worker's whole loop is `kit-job poll --claim`, do the job,
`kit-job done`. A claim older than a set age can be taken over.

**Estimates.** `kit-eta` takes every finished job's work time (claim to done)
and wait time (ready to claim), groups them by owner and type, and estimates
an open job as the latest estimated finish of its dependencies plus the 80th
percentile wait and work time. With too few samples it falls back to the
owner's history, then the team's, and says so; with none it gives no date.

**Budget.** `kit-budget` counts the characters of the prompt file and the
auto-loaded files, checks each project card's size and fields, and measures
the brief. It exits non-zero if anything is over. The supervisor prompt
template is about 2,900 characters against a 4,000 cap.

**Mistakes.** `kit-mistake` keeps a seen count and who found it first. At two
or more with no linked check, the brief and the scorecard flag it. Linking
requires that the check file exists.

**Scorecard.** `kit-scorecard` computes, over a window: jobs done; the share
closed through the proof gate; the share proved by a preset check; refused
closes; deadlines kept against the first deadline; re-dates; open jobs past
deadline; jobs cancelled after their deadline; median wait and work; the oldest ready job nobody has claimed;
owners idle while they have ready work; inbox size and oldest age; re-asks
blocked; repeated mistakes without a check; mistakes found first by the
human; records written with the test clock; and the budget. `--gate`
compares these with thresholds in a JSON file and prints GO or NO-GO. A
misspelt, mistyped or empty thresholds file is an error, the gate needs
`min_jobs_done` of at least 1, and a check with no data fails.

**Secrets.** `kit-secrets-scan` is a regular-expression tripwire for private
key blocks, common token formats, bearer tokens, 64-hex keys and
`password=`-style lines (including JSON and prefixed names such as
`DB_PASSWORD`), credentials in URLs and a few common service token formats,
printing hits redacted.

**Operation on Taurus.** The supervisor runs on a cron schedule with
`overlap = skip` and `mode = new`, so every tick has a fresh context.
Incoming chat uses a "doorbell": a watcher queues the message and starts a
fresh run; the run takes the lock or, if the lock is held, ends; the lock
holder drains the queue at its start and just before it releases the lock,
and `kit-lock release` warns if more messages arrived after that. The lock's
TTL is set above the longest normal run, and a long run renews it. Workers
either poll on their own schedule or are woken by a small dispatcher agent
with system access. `docs/SETUP.md` has the steps.

**Trust model.** Every agent in a tree can write to `/shared`, so every agent
can change the records, the config and the tools themselves. The kit catches
mistakes and makes shortcuts visible. It is not a security boundary between
agents of one tree. An agent that holds money or identity keys should not run
commands from a folder that other agents can edit. Preset `cmd:` checks are
written by whoever adds the job and run with the rights of the worker who
closes it.

## 7. How to evaluate it

The kit has not been evaluated on a live team. This section is the protocol
I propose, so that results, when they exist, can be compared.

**Metrics** (all computed by `kit-scorecard` from records):

- Preset-check share: jobs closed by a check set when the job was created,
  over all closes. (The plain proof share is 100% by construction whenever
  all closes go through `kit-job done`. It shows the gate was used, not that
  the work is good.)
- Deadline hit rate against the first deadline, and re-dates per job.
- Median wait from ready to claimed, and the oldest ready job not yet
  claimed (the supervisor-bottleneck measures).
- Idle owners with ready work.
- Human inbox: oldest open item; re-asks blocked.
- Repeated mistakes without a script check.
- Prompt plus auto-loaded characters per run.
- Problems found first by the human rather than by the supervisor (from the
  `found-by` field in the mistake log).

**Protocol.**

1. Baseline: one week of the team as it is. Count the same metrics by hand
   from the team's existing records and run history, with the definitions
   above. (The kit cannot run in a "record only" mode: its gates are part of
   it.)
2. Agree thresholds in `config/go-no-go.json` before the trial.
3. Trial: one to two weeks with the kit. Freeze the prompt and the rules (see
   `docs/ADVISOR-RULES.md`); log problems, do not patch mid-trial.
4. Each day, a human checks a random sample of closed jobs (for example five)
   against their done-tests and records the result. This is the quality
   measure; the scorecard alone is not.
5. Report the scorecard series, the spot-check results and the gate result,
   including failures.

**Threats to validity.** The team learns over time regardless of the kit;
the work mix changes week to week; a hand count at baseline is not the same
instrument as the scorecard; the proof check can be satisfied by a trivial
file (a proof shows that something exists, not that it is good); and any
metric that becomes a target can be gamed [3, 9].

## 8. Limitations

- **Untested in production.** v0.2 passes all 276 of its own end-to-end checks and a
  scripted demo with three workers and six jobs. No real team has run on it.
- **One case.** The taxonomy comes from one team on one platform in one week.
  Other teams will show causes not seen here, and the grading in Table 1 is
  a judgement.
- **Proof is existence, not quality.** A file can exist and be wrong. A URL
  can answer 200 with an error page. A worker can write a file just to pass.
  Preset checks and human spot checks reduce this; they do not remove it.
- **Proof commands run code.** A `cmd:` proof or preset check runs a shell
  command in `KIT_HOME` with the rights of whoever closes the job. For this
  reason `cmd:` proofs are off by default and must be switched on in
  `config/kit.json`.
- **Not a security boundary.** See the trust model in Section 6. Anyone in
  the tree can edit the records and the tools.
- **The re-ask guard is crude.** Word overlap misses paraphrases and can
  match unrelated questions that share words. It is a guard, not a judge;
  the agent must read what it finds.
- **Locks rely on the file system and on cooperation.** A run that skips
  `kit-lock` is not stopped. A run that outlives its TTL loses the lock but
  is not stopped either, and there is no fencing token. Exclusive file
  creation on a shared volume is assumed to be atomic.
- **Polling costs.** On Taurus, each scheduled worker run is at least one
  model call even when there is nothing to do.
- **Run ids.** An agent can read its run id from the Inspect tool, but the
  kit records whatever id it is given. It cannot prove that the named run did
  the work.
- **Test clock.** `KIT_NOW` sets the time the tools record. It works only
  with `KIT_TEST_MODE=1`, every record written with it is marked, and the
  scorecard counts them. An agent that sets both can still fake times.
- **Who said it.** `kit-ask answer --by` and `--reversible` record what the
  caller says. The kit cannot tell whether the human really answered.
- **Messages are untrusted input.** Text queued by `kit-pending` comes from
  outside and may contain instructions. The supervisor must treat it as data.
- **Platform checks.** Three platform details the kit relies on were checked
  on one live account (see `docs/SETUP.md`). Shared-folder locking was only
  tested with all agents on one machine.
- **Scale.** JSONL replay and Markdown parsing are fine for hundreds or a few
  thousand records. Very large teams may need a real database.
- **Secrets scanning is a tripwire.** Regular expressions miss many secrets.
  The real control is least access.

## 9. Availability

The kit is released under Apache-2.0 (code) and CC-BY-4.0 (documentation and
templates). Version 0.2.0.

- Code: https://github.com/openkalki-org/taurus-supervisor-kit
- Software archive: https://doi.org/10.5281/zenodo.25629673
- This note: https://doi.org/10.5281/zenodo.25629675

## Disclosure and AI-use statement

**AI use.** This note, the case analysis and the kit's code were drafted with
AI agents on the Taurus platform, working from the chat record. A second set
of AI agents reviewed and revised version 0.1 into 0.2 (code fixes, new
tests, this text). The author reviewed the text and is responsible for it.
The tests were written and run by the agents; their results are reported as
produced. No results beyond those tests are claimed.

**Funding and interests.** No external funding. The author advises the
company that operates the Taurus platform.

## References

[1] M. Cemri, M. Z. Pan, S. Yang, et al. *Why Do Multi-Agent LLM Systems
Fail?* In: Advances in Neural Information Processing Systems 38 (NeurIPS
2025), Datasets and Benchmarks Track. arXiv:2503.13657.

[2] N. F. Liu, K. Lin, J. Hewitt, A. Paranjape, M. Bevilacqua, F. Petroni,
P. Liang. *Lost in the Middle: How Language Models Use Long Contexts.*
Transactions of the Association for Computational Linguistics 12:157–173,
2024. doi:10.1162/tacl_a_00638.

[3] C. A. E. Goodhart. *Problems of Monetary Management: The U.K.
Experience.* In: Papers in Monetary Economics, vol. I. Sydney: Reserve Bank
of Australia, 1975.

[4] S. Hong, M. Zhuge, J. Chen, et al. *MetaGPT: Meta Programming for A
Multi-Agent Collaborative Framework.* In: International Conference on
Learning Representations (ICLR), 2024. arXiv:2308.00352.

[5] A. Fourney et al. *Magentic-One: A Generalist Multi-Agent System for
Solving Complex Tasks.* arXiv:2411.04468, 2024.

[6] C. Packer, S. Wooders, K. Lin, V. Fang, S. G. Patil, I. Stoica,
J. E. Gonzalez. *MemGPT: Towards LLMs as Operating Systems.*
arXiv:2310.08560, 2023.

[7] C. G. Gray, D. R. Cheriton. *Leases: An Efficient Fault-Tolerant
Mechanism for Distributed File Cache Consistency.* In: Proceedings of the
12th ACM Symposium on Operating Systems Principles (SOSP), 1989, 202–210.
doi:10.1145/74850.74870.

[8] M. Kleppmann. *How to do distributed locking.* Blog post, 8 February
2016. <https://martin.kleppmann.com/2016/02/08/how-to-do-distributed-locking.html>

[9] M. Strathern. *'Improving ratings': audit in the British University
system.* European Review 5(3):305–321, 1997.
