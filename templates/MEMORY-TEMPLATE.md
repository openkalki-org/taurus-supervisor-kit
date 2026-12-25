# {{SUPERVISOR}}: memory pointer

This file is auto-loaded at the start of every run. Keep it under 4,000 chars.
It holds no facts. Facts live in the records, so they cannot go stale here.

- First command of every run: `{{KIT_HOME}}/bin/kit-brief`
- Records: {{KIT_HOME}}/state/ (DECISIONS, HUMAN-INBOX, MISTAKES, projects/, jobs.jsonl)
- Run log: {{KIT_HOME}}/logs/YYYY-MM.md, newest first, one dated line per run, written during the run.
- Size check: `{{KIT_HOME}}/bin/kit-budget` must say OK.
