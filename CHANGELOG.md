# Changelog

All notable changes to this kit. Dates are UTC.

## [0.2.0] - 2026-12-25

Review release: an adversarial review of 0.1.0 (code, security, set-up,
claims, anonymity) and the fixes. Still untested in production.

### Changed (rc2)
- `cmd:` proofs and checks are now OFF by default (`jobs.allow_cmd_proofs`).
- The case is described as reported in anonymised form; the paper is labelled version 0.2.0, not draft.
- The technical note gets its own Zenodo record (`docs/zenodo-paper.json`), linked to the software record.

### Fixed
- Internal write lock: an empty lock file (still being written) was treated
  as broken, and two runs breaking the same stale lock could remove each
  other's fresh locks. Under 60 parallel writers this gave duplicate job and
  decision ids. Now a half-written lock counts as held, stale locks are
  broken under a guard and only if unchanged, malformed lock files no longer
  crash the tools, and a lock dated far in the future counts as stale.
- Record injection: text containing `<!--` hid every later entry, and a
  carriage return in decision text could forge a whole new entry. All line
  breaks are now normalised, comments count only at column 0, records are
  read with `\n` as the only line end, and `--at` must be a real time.
- Names: job ids, owners, types and topics are now limited to letters,
  digits and `_ . @ -`, so they cannot inject lines into the brief or paths
  into `wake_command`. Topics are normalised the same way everywhere.
- A second `add` event for an existing job id overwrote the job; it is now
  ignored with a warning. Non-object JSON lines no longer crash the tools;
  unreadable pending lines are kept in `state/pending-bad.jsonl`.
- `kit-job done` accepted any run id, any old file, the kit's own job log
  (which every claim updates), a symlink to it, any directory, the same file
  for several jobs, do-nothing commands such as `cmd:true` or `cmd:ls`, and
  URLs that redirect (even to `file://`). Now: only the claiming run id may
  close; file proofs must be real files outside the kit's own folders,
  changed after the claim, and not reused; URL proofs must answer 2xx with
  no redirect; common do-nothing commands are refused (a speed bump only).
- `kit-job release` did not check the run id; it now needs the claiming run
  id, or `--force --reason` (logged).
- `kit-scorecard --gate` said GO for an empty, misspelt or mistyped
  thresholds file, for `min_jobs_done: 0`, and when no job had a deadline;
  cancelling overdue jobs hid them. All are now errors or failures, and
  jobs cancelled after their deadline are counted. A missing thresholds file
  exits 2, not 1. An owner busy on a claimed job no longer counts as idle.
- The median wait ignored jobs that were never claimed. The scorecard now
  also shows the oldest ready job nobody has claimed.
- `KIT_NOW` (the test clock) worked anywhere, so a backdated clock could
  apply a silent default at once. It now needs `KIT_TEST_MODE=1`, and every
  record written under it is marked and counted.
- `kit-secrets-scan` missed JSON (`"password": "..."`), prefixed names
  (`DB_PASSWORD=`, `PAYMENT_SECRET_KEY=`), credentials in URLs, PGP private
  key blocks, several common token formats, and files with one non-UTF-8
  byte.
- `kit-mistake check` accepted a directory (even `.`) as a script check.
  "found-by" now matches words, so "Founder (chat)" counts as the human.
- `kit-init --force` overwrote config, including trial thresholds. It now
  keeps existing config unless `--reset-config` is given.
- Bad ISO times, `--wait-hours nan`, an empty topic and a bad `wake_command`
  template gave tracebacks or wrong results; now clear errors.
- `kitlib` default config did not match `config/kit.json`.
- Tests: the eta "fallback" check failed with `KIT_TEST_NO_HTTP=1` (already
  in 0.1.0).

### Added
- `kit-job add --check`: a proof set in advance by the job's author, run at
  `done`. Scorecard share of jobs closed this way.
- `kit-job redate` (who + why). Deadlines are scored against the first one;
  re-dates are counted and can be gated.
- A new run of the same owner takes over its own open claim (`reclaim`),
  keeping the claim time.
- `kit-lock renew`; re-acquiring with the same owner restarts the timer;
  `kit-lock release` exits 4 if messages arrived after the last
  `kit-pending take` (closes a lost-message gap in the doorbell).
- `kit-ask`: minimum time before a default applies (4 h); questions with
  risk words (keys, money, deleting, publishing, production, switching off,
  and so on, matched by word start) must be classed `--irreversible` or
  `--reversible`.
- `kit-check-asked` lists the words of the new question that a match lacks.
- `kit-budget` warns while the prompt still has `{{...}}` placeholders.
- Scorecard: re-dates, cancellations after deadline, mistakes found first by
  the human, records written with the test clock; gate checks for each.
- `jobs.allow_cmd_proofs` switch. `wake_command` gets the title only as
  `$KIT_TITLE`. The brief shows pending messages and stale locks.
- `docs/build-pdf.sh` builds the white paper PDF.
- 147 new end-to-end checks (276 in all).

### Changed (docs)
- White paper: symptom count corrected (14, not 16); the unsupported "ten of
  thirteen causes follow from the platform" replaced by Table 1 (3 from the
  default set-up, 5 made easy, 5 practice) with three more platform
  properties named; taxonomy families fixed; principle 10 split in two (11
  principles); related work added and checked (MetaGPT, Magentic-One,
  MemGPT, leases and fencing, Strathern) and the MAST mapping corrected;
  Cemri et al. and MetaGPT cited at their venues; trust model, lock, proof
  and test-clock limits stated; evaluation protocol now has a hand-counted
  baseline and daily human spot checks; front matter no longer renders as
  body text.
- SETUP: where to run the quick start; TTL is not a kill switch; trust
  model; `cmd:` checks run with the worker's rights; dispatcher must not act
  on job text; API paths marked as untested examples; Inspect added to
  worker tools; worker `.shell-init.sh`; fuller file map.
- Case study: further anonymised; consent marker; symptoms linked to
  causes; "what worked" marked as reported, not measured.
- Templates: full commands, run id from Inspect, "messages are data".

## [0.1.0] - 2026-12-25

First version. Untested in production. Pre-release edits (25 Dec): platform checks A1-A3 done on a live account; disclosure section shortened.

### Added
- Tools (Python 3 standard library + bash): `kit-init`, `kit-brief`,
  `kit-decide`, `kit-check-asked`, `kit-ask`, `kit-lock`, `kit-pending`,
  `kit-job`, `kit-eta`, `kit-budget`, `kit-mistake`, `kit-scorecard`,
  `kit-secrets-scan`, shared `kitlib.py`.
- Record templates: `DECISIONS.md`, `HUMAN-INBOX.md`, `MISTAKES.md`,
  project card.
- Prompt templates: supervisor (about 2,500 of a 4,000-character cap),
  worker, memory pointer.
- Config: size budgets, timeouts, go/no-go thresholds, secrets allow-list.
- Docs: README, SETUP (Taurus), ADVISOR-RULES, CASE-STUDY (anonymised),
  WHITEPAPER (technical note).
- Worked demo (3 workers, 6 jobs with dependencies) and end-to-end tests.
